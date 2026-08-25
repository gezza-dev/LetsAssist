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
  AFallback: IScreenCapture): IScreenCapture;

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
    FConsecutiveUnavailable: Cardinal;
    FDesktopDuplication: IScreenCapture;
    FGdiFallback: IScreenCapture;
    FUsingFallback: Boolean;
    procedure StartFallback;
  public
    constructor Create(const APreferred, AFallback: IScreenCapture);
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

const
  DESKTOP_DUPLICATION_UNAVAILABLE_LIMIT = 3;

constructor TWindowsScreenCaptureWithFallback.Create(const APreferred,
  AFallback: IScreenCapture);
begin
  inherited Create;
  if not Assigned(APreferred) or not Assigned(AFallback) then
    raise EArgumentNilException.Create('Capture backends are required');
  FDesktopDuplication := APreferred;
  FGdiFallback := AFallback;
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
    FConsecutiveUnavailable := 0;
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
  FConsecutiveUnavailable := 0;
end;

procedure TWindowsScreenCaptureWithFallback.Stop;
begin
  if Assigned(FActive) then
    FActive.Stop;
  FActive := nil;
  FUsingFallback := False;
  FConsecutiveUnavailable := 0;
end;

function TWindowsScreenCaptureWithFallback.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not Assigned(FActive) then
    raise Exception.Create('Windows screen capture is not active');
  try
    Result := FActive.CaptureFrame(AFrame);
    if Result then
      FConsecutiveUnavailable := 0
    else if not FUsingFallback then
    begin
      Inc(FConsecutiveUnavailable);
      if FConsecutiveUnavailable >=
        DESKTOP_DUPLICATION_UNAVAILABLE_LIMIT then
      begin
        FDesktopDuplication.Stop;
        StartFallback;
        Result := FActive.CaptureFrame(AFrame);
      end;
    end;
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
  AFallback: IScreenCapture): IScreenCapture;
begin
  Result := TWindowsScreenCaptureWithFallback.Create(APreferred, AFallback);
end;

end.
