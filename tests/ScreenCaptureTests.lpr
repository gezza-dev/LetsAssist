program ScreenCaptureTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  D3D11DxgiMinimal,
  LetsAssistCaptureIntf,
  SysUtils,
  WindowsDesktopDuplicationCapture,
  WindowsGdiScreenCapture,
  WindowsScreenCaptureFactory;

type
  TFailingScreenCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFailOnStart: Boolean;
  public
    constructor Create(AFailOnStart: Boolean);
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  TUnavailableScreenCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
  public
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

function TUnavailableScreenCapture.BackendName: string;
begin
  Result := 'Intentional unavailable test backend';
end;

procedure TUnavailableScreenCapture.Start;
begin
  FActive := True;
end;

procedure TUnavailableScreenCapture.Stop;
begin
  FActive := False;
end;

function TUnavailableScreenCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  AFrame := Default(TCaptureFrame);
  Result := False;
end;

function TUnavailableScreenCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

constructor TFailingScreenCapture.Create(AFailOnStart: Boolean);
begin
  inherited Create;
  FFailOnStart := AFailOnStart;
end;

function TFailingScreenCapture.BackendName: string;
begin
  Result := 'Intentional test failure';
end;

procedure TFailingScreenCapture.Start;
begin
  if FFailOnStart then
    raise Exception.Create('Intentional preferred backend start failure');
  FActive := True;
end;

procedure TFailingScreenCapture.Stop;
begin
  FActive := False;
end;

function TFailingScreenCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  AFrame := Default(TCaptureFrame);
  Result := False;
  raise Exception.Create('Intentional preferred backend capture failure');
end;

function TFailingScreenCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure ValidateFrame(const AFrame: TCaptureFrame; const ABackend: string);
begin
  Check(AFrame.Width > 0, ABackend + ' captured width is zero');
  Check(AFrame.Height > 0, ABackend + ' captured height is zero');
  Check(AFrame.Stride = AFrame.Width * 4,
    ABackend + ' BGRA frame stride is invalid');
  Check(AFrame.PixelFormat = cpfBgra32,
    ABackend + ' captured pixel format is invalid');
  Check(QWord(Length(AFrame.Pixels)) = CaptureFrameByteCount(AFrame),
    ABackend + ' captured byte count is invalid');
  Check(AFrame.TimestampMilliseconds > 0,
    ABackend + ' captured timestamp is invalid');
end;

function CaptureWithRetries(const ACapture: IScreenCapture;
  out AFrame: TCaptureFrame): Boolean;
var
  Attempt: Integer;
begin
  AFrame := Default(TCaptureFrame);
  for Attempt := 1 to 3 do
  begin
    if ACapture.CaptureFrame(AFrame) then
      Exit(True);
    Sleep(50);
  end;
  Result := False;
end;

procedure TestCaptureBackend(const ACapture: IScreenCapture);
var
  ActiveBackendName: string;
  FirstFrame: TCaptureFrame;
  SecondFrame: TCaptureFrame;
begin
  FirstFrame := Default(TCaptureFrame);
  SecondFrame := Default(TCaptureFrame);
  try
    Check(not ACapture.IsActive,
      ACapture.BackendName + ' unexpectedly starts active');
    ACapture.Start;
    Check(ACapture.IsActive, ACapture.BackendName + ' did not start');
    Check(CaptureWithRetries(ACapture, FirstFrame),
      ACapture.BackendName + ' did not capture the first frame');
    ActiveBackendName := ACapture.BackendName;
    ValidateFrame(FirstFrame, ACapture.BackendName);
    Check(CaptureWithRetries(ACapture, SecondFrame),
      ACapture.BackendName + ' did not capture the second frame');
    ValidateFrame(SecondFrame, ACapture.BackendName);
    Check((SecondFrame.Width = FirstFrame.Width) and
      (SecondFrame.Height = FirstFrame.Height),
      ACapture.BackendName + ' dimensions changed unexpectedly');
    Check(SecondFrame.TimestampMilliseconds >=
      FirstFrame.TimestampMilliseconds,
      ACapture.BackendName + ' timestamp moved backwards');
    ACapture.Stop;
    Check(not ACapture.IsActive, ACapture.BackendName + ' did not stop');
    WriteLn(Format('%s: OK (%dx%d, %d bytes)', [ActiveBackendName,
      FirstFrame.Width, FirstFrame.Height, Length(FirstFrame.Pixels)]));
    ClearCaptureFrame(SecondFrame);
    Check(Length(SecondFrame.Pixels) = 0,
      'Cleared frame retained its pixel buffer');
  finally
    ACapture.Stop;
    ClearCaptureFrame(SecondFrame);
    ClearCaptureFrame(FirstFrame);
  end;
end;

procedure TestPascalAbi;
begin
  Check(SizeOf(TD3D11Texture2DDesc) = 44,
    'Pascal D3D11_TEXTURE2D_DESC size mismatch');
  Check(SizeOf(TD3D11MappedSubresource) = 16,
    'Pascal D3D11_MAPPED_SUBRESOURCE size mismatch');
  Check(SizeOf(TDXGIOutDuplFrameInfo) = 48,
    'Pascal DXGI_OUTDUPL_FRAME_INFO size mismatch');
  Check(SizeOf(TDXGIOutputDesc) = 96,
    'Pascal DXGI_OUTPUT_DESC size mismatch');
  WriteLn('LetsAssist D3D11/DXGI Pascal ABI sizes: OK');
end;

procedure TestCaptureRegion;
var
  Region: TCaptureRegion;
  Rejected: Boolean;
begin
  Region := CreateCaptureRegion(-1920, 0, 1920, 1080);
  Check((Region.Left = -1920) and (Region.Width = 1920),
    'Negative-coordinate capture region failed');
  Rejected := False;
  try
    CreateCaptureRegion(0, 0, 0, 1080);
  except
    on E: EArgumentOutOfRangeException do Rejected := True;
  end;
  Check(Rejected, 'Zero-width capture region was accepted');
end;

begin
  try
    TestPascalAbi;
    TestCaptureRegion;
    TestCaptureBackend(TWindowsDesktopDuplicationCapture.Create);
    TestCaptureBackend(TWindowsGdiScreenCapture.Create);
    TestCaptureBackend(CreateWindowsScreenCapture);
    TestCaptureBackend(CreateWindowsScreenCaptureWithFallback(
      TFailingScreenCapture.Create(True), TWindowsGdiScreenCapture.Create));
    TestCaptureBackend(CreateWindowsScreenCaptureWithFallback(
      TFailingScreenCapture.Create(False), TWindowsGdiScreenCapture.Create));
    TestCaptureBackend(CreateWindowsScreenCaptureWithFallback(
      TUnavailableScreenCapture.Create, TWindowsGdiScreenCapture.Create));
    WriteLn('LetsAssist Windows screen capture tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
