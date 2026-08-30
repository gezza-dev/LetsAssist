unit WindowsScreenCaptureFactory;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf;

function CreateWindowsScreenCapture: IScreenCapture;
function CreateWindowsScreenCaptureForRegion(
  const ARegion: TCaptureRegion): IScreenCapture;
function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture;
  APreferredRetryIntervalMilliseconds: Cardinal = 5000): IScreenCapture;
function WindowsDisplaySessionKindName: string;
{ True when this process draws into a Remote Desktop session rather than the
  physical console. Capture already branches on it; presentation now does too,
  and for the same underlying reason - the remote session is not a real
  display. }
function WindowsDisplaySessionIsRemote: Boolean;

implementation

uses
  SysUtils,
  Windows,
  WindowsDesktopDuplicationCapture,
  WindowsGdiScreenCapture;

type
  TWindowsScreenCaptureWithFallback = class(TInterfacedObject,
    IScreenCapture)
  private
    FActive: IScreenCapture;
    FDesktopDuplication: IScreenCapture;
    FGdiFallback: IScreenCapture;
    FNextPreferredRetryTick: QWord;
    FPreferredRetryIntervalMilliseconds: Cardinal;
    FUsingFallback: Boolean;
    procedure SchedulePreferredRetry;
    procedure StartFallback;
    function TryRestorePreferred: Boolean;
  public
    constructor Create(const APreferred, AFallback: IScreenCapture;
      APreferredRetryIntervalMilliseconds: Cardinal);
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

constructor TWindowsScreenCaptureWithFallback.Create(const APreferred,
  AFallback: IScreenCapture; APreferredRetryIntervalMilliseconds: Cardinal);
begin
  inherited Create;
  if not Assigned(APreferred) or not Assigned(AFallback) then
    raise EArgumentNilException.Create('Capture backends are required');
  FDesktopDuplication := APreferred;
  FGdiFallback := AFallback;
  FPreferredRetryIntervalMilliseconds := APreferredRetryIntervalMilliseconds;
end;

destructor TWindowsScreenCaptureWithFallback.Destroy;
begin
  Stop;
  FGdiFallback := nil;
  FDesktopDuplication := nil;
  inherited Destroy;
end;

function TWindowsScreenCaptureWithFallback.BackendName: string;
begin
  if Assigned(FActive) then
    Result := FActive.BackendName
  else
    Result := 'Windows Desktop Duplication with GDI fallback';
end;

procedure TWindowsScreenCaptureWithFallback.Start;
begin
  if Assigned(FActive) then
    Exit;
  try
    FDesktopDuplication.Start;
    FActive := FDesktopDuplication;
    FUsingFallback := False;
    FNextPreferredRetryTick := 0;
  except
    on E: Exception do
    begin
      FDesktopDuplication.Stop;
      StartFallback;
    end;
  end;
end;

procedure TWindowsScreenCaptureWithFallback.StartFallback;
begin
  FGdiFallback.Start;
  FActive := FGdiFallback;
  FUsingFallback := True;
  SchedulePreferredRetry;
end;

procedure TWindowsScreenCaptureWithFallback.SchedulePreferredRetry;
begin
  if FPreferredRetryIntervalMilliseconds = 0 then
    FNextPreferredRetryTick := 0
  else
    FNextPreferredRetryTick := GetTickCount64 +
      FPreferredRetryIntervalMilliseconds;
end;

function TWindowsScreenCaptureWithFallback.TryRestorePreferred: Boolean;
begin
  Result := False;
  if not FUsingFallback or (FNextPreferredRetryTick = 0) or
    (GetTickCount64 < FNextPreferredRetryTick) then
    Exit;
  try
    FDesktopDuplication.Stop;
    FDesktopDuplication.Start;
    try
      FGdiFallback.Stop;
    except
      { A working preferred backend must not be discarded because fallback
        cleanup failed. }
    end;
    FActive := FDesktopDuplication;
    FUsingFallback := False;
    FNextPreferredRetryTick := 0;
    Result := True;
  except
    on E: Exception do
    begin
      try
        FDesktopDuplication.Stop;
      except
        { The next timed retry starts from a clean best-effort state. }
      end;
      FActive := FGdiFallback;
      FUsingFallback := True;
      SchedulePreferredRetry;
    end;
  end;
end;

procedure TWindowsScreenCaptureWithFallback.Stop;
begin
  if Assigned(FActive) then
    FActive.Stop;
  FActive := nil;
  FUsingFallback := False;
  FNextPreferredRetryTick := 0;
end;

function TWindowsScreenCaptureWithFallback.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not Assigned(FActive) then
    raise Exception.Create('Windows screen capture is not active');
  if FUsingFallback then
    TryRestorePreferred;
  try
    Result := FActive.CaptureFrame(AFrame);
    { AcquireNextFrame timeouts and pointer-only updates are normal. They do
      not mean Desktop Duplication is broken and must never trigger GDI. }
  except
    on E: Exception do
    begin
      if FUsingFallback then
        raise;
      ClearCaptureFrame(AFrame);
      FDesktopDuplication.Stop;
      StartFallback;
      Result := FActive.CaptureFrame(AFrame);
    end;
  end;
end;

function TWindowsScreenCaptureWithFallback.IsActive: Boolean;
begin
  Result := Assigned(FActive) and FActive.IsActive;
end;

function CreateWindowsScreenCapture: IScreenCapture;
begin
  Result := CreateWindowsScreenCaptureForRegion(CreateCaptureRegion(0, 0,
    GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)));
end;

function CreateWindowsScreenCaptureForRegion(
  const ARegion: TCaptureRegion): IScreenCapture;
begin
  ValidateCaptureRegion(ARegion);
  if GetSystemMetrics(SM_REMOTESESSION) <> 0 then
    Result := TWindowsGdiScreenCapture.Create(ARegion)
  else
    Result := CreateWindowsScreenCaptureWithFallback(
      TWindowsDesktopDuplicationCapture.Create(ARegion),
      TWindowsGdiScreenCapture.Create(ARegion));
end;

function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture;
  APreferredRetryIntervalMilliseconds: Cardinal): IScreenCapture;
begin
  Result := TWindowsScreenCaptureWithFallback.Create(APreferred, AFallback,
    APreferredRetryIntervalMilliseconds);
end;

function WindowsDisplaySessionIsRemote: Boolean;
begin
  Result := GetSystemMetrics(SM_REMOTESESSION) <> 0;
end;

function WindowsDisplaySessionKindName: string;
begin
  if WindowsDisplaySessionIsRemote then
    Result := 'RDP'
  else
    Result := 'console';
end;

end.
