unit WindowsScreenCaptureFactory;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf;

function CreateWindowsScreenCapture: IScreenCapture;
function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture): IScreenCapture;

implementation

uses
  SysUtils,
  WindowsDesktopDuplicationCapture,
  WindowsGdiScreenCapture;

type
  TWindowsScreenCaptureWithFallback = class(TInterfacedObject,
    IScreenCapture)
  private
    FActive: IScreenCapture;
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
end;

procedure TWindowsScreenCaptureWithFallback.Stop;
begin
  if Assigned(FActive) then
    FActive.Stop;
  FActive := nil;
  FUsingFallback := False;
end;

function TWindowsScreenCaptureWithFallback.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not Assigned(FActive) then
    raise Exception.Create('Windows screen capture is not active');
  try
    Result := FActive.CaptureFrame(AFrame);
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
  Result := CreateWindowsScreenCaptureWithFallback(
    TWindowsDesktopDuplicationCapture.Create,
    TWindowsGdiScreenCapture.Create);
end;

function CreateWindowsScreenCaptureWithFallback(const APreferred,
  AFallback: IScreenCapture): IScreenCapture;
begin
  Result := TWindowsScreenCaptureWithFallback.Create(APreferred, AFallback);
end;

end.
