program ScreenCaptureTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  Classes,
  D3D11DxgiMinimal,
  LetsAssistCaptureIntf,
  LetsAssistCaptureActivity,
  LetsAssistLog,
  SysUtils,
  Windows,
  WindowsDesktopDuplicationCapture,
  WindowsGdiScreenCapture,
  WindowsScreenCaptureFactory;

type
  { Keeps what it is told, so a test can ask whether the fallback said why. }
  TRecordingLogger = class(TInterfacedObject, ILogger)
  public
    Lines: TStringList;
    constructor Create;
    destructor Destroy; override;
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    function Mentions(const AFragment: string): Boolean;
  end;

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

  TScriptedScreenCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FCaptureCount: Cardinal;
    FFailFirstCapture: Boolean;
    FName: string;
    FStartCount: Cardinal;
  public
    constructor Create(const AName: string; AFailFirstCapture: Boolean);
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
    property CaptureCount: Cardinal read FCaptureCount;
    property StartCount: Cardinal read FStartCount;
  end;

constructor TScriptedScreenCapture.Create(const AName: string;
  AFailFirstCapture: Boolean);
begin
  inherited Create;
  FName := AName;
  FFailFirstCapture := AFailFirstCapture;
end;

function TScriptedScreenCapture.BackendName: string;
begin
  Result := FName;
end;

procedure TScriptedScreenCapture.Start;
begin
  Inc(FStartCount);
  FActive := True;
end;

procedure TScriptedScreenCapture.Stop;
begin
  FActive := False;
end;

function TScriptedScreenCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  AFrame := Default(TCaptureFrame);
  if not FActive then
    raise Exception.Create(FName + ' is not active');
  Inc(FCaptureCount);
  if FFailFirstCapture and (FCaptureCount = 1) then
    raise Exception.Create(FName + ' intentional transient failure');
  AFrame.Width := 4;
  AFrame.Height := 2;
  AFrame.Stride := 16;
  AFrame.PixelFormat := cpfBgra32;
  AFrame.TimestampMilliseconds := GetTickCount64;
  SetLength(AFrame.Pixels, 32);
  Result := True;
end;

function TScriptedScreenCapture.IsActive: Boolean;
begin
  Result := FActive;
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

constructor TRecordingLogger.Create;
begin
  inherited Create;
  Lines := TStringList.Create;
end;

destructor TRecordingLogger.Destroy;
begin
  Lines.Free;
  inherited Destroy;
end;

procedure TRecordingLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
  Lines.Add(AMessage);
end;

function TRecordingLogger.Mentions(const AFragment: string): Boolean;
var
  Line: string;
begin
  Result := False;
  for Line in Lines do
    if Pos(AFragment, Line) > 0 then
      Exit(True);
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

procedure ValidateFrame(var AFrame: TCaptureFrame; const ABackend: string);
begin
  Check(AFrame.Width > 0, ABackend + ' captured width is zero');
  Check(AFrame.Height > 0, ABackend + ' captured height is zero');
  Check(AFrame.Stride = AFrame.Width * 4,
    ABackend + ' BGRA frame stride is invalid');
  Check(AFrame.PixelFormat = cpfBgra32,
    ABackend + ' captured pixel format is invalid');
  Check(CaptureFrameHasStorage(AFrame),
    ABackend + ' captured no frame storage');
  MaterializeCaptureFrame(AFrame);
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
    if Pos('Desktop Duplication', ActiveBackendName) > 0 then
    begin
      Check(FirstFrame.Activity.Kind = cakDesktop,
        'Real DXGI capture did not preserve diagnostic metadata');
      Check(FirstFrame.Activity.MetadataValid,
        'Real DXGI metadata call failed: 0x' +
        IntToHex(Cardinal(FirstFrame.Activity.MetadataStatus), 8));
      WriteLn(Format('Real DXGI metadata: dirty/move %d/%d, bytes %d, call %d us',
        [FirstFrame.Activity.DirtyRects, FirstFrame.Activity.MoveRects,
        FirstFrame.Activity.MetadataBytes, FirstFrame.Activity.MetadataMicroseconds]));
    end;
    if CaptureWithRetries(ACapture, SecondFrame) then
    begin
      ValidateFrame(SecondFrame, ACapture.BackendName);
      Check((SecondFrame.Width = FirstFrame.Width) and
        (SecondFrame.Height = FirstFrame.Height),
        ACapture.BackendName + ' dimensions changed unexpectedly');
      Check(SecondFrame.TimestampMilliseconds >=
        FirstFrame.TimestampMilliseconds,
        ACapture.BackendName + ' timestamp moved backwards');
    end
    else
      Check(Pos('Desktop Duplication', ACapture.BackendName) > 0,
        ACapture.BackendName + ' did not capture the second frame');
    ACapture.Stop;
    Check(not ACapture.IsActive, ACapture.BackendName + ' did not stop');
    WriteLn(Format('%s: OK (%dx%d, %d bytes)', [ActiveBackendName,
      FirstFrame.Width, FirstFrame.Height, Length(FirstFrame.Pixels)]));
    ClearCaptureFrame(SecondFrame);
    Check((Length(SecondFrame.Pixels) = 0) and
      not Assigned(SecondFrame.Surface),
      'Cleared frame retained pixel or GPU storage');
  finally
    ACapture.Stop;
    ClearCaptureFrame(SecondFrame);
    ClearCaptureFrame(FirstFrame);
  end;
end;

procedure TestPascalAbi;
begin
  Check(SizeOf(TDXGIOutDuplMoveRect) = 24,
    'Pascal DXGI_OUTDUPL_MOVE_RECT size mismatch');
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

procedure TestWindowsDisplaySessionKind;
var
  SessionKind: string;
begin
  SessionKind := WindowsDisplaySessionKindName;
  Check((SessionKind = 'RDP') or (SessionKind = 'console'),
    'Windows display session kind is not classified');
  WriteLn('Windows display session classification: ', SessionKind);
end;

procedure TestUnavailablePreferredDoesNotTriggerFallback;
var
  Capture: IScreenCapture;
  Fallback: TScriptedScreenCapture;
  Frame: TCaptureFrame;
  Index: Integer;
  Preferred: TUnavailableScreenCapture;
begin
  Preferred := TUnavailableScreenCapture.Create;
  Fallback := TScriptedScreenCapture.Create('Synthetic GDI fallback', False);
  Capture := CreateWindowsScreenCaptureWithFallback(Preferred, Fallback, 10);
  Frame := Default(TCaptureFrame);
  try
    Capture.Start;
    for Index := 1 to 6 do
      Check(not Capture.CaptureFrame(Frame),
        'Unavailable preferred backend unexpectedly produced a frame');
    Check(Capture.BackendName = Preferred.BackendName,
      'Normal preferred-backend timeouts triggered fallback');
    Check(Fallback.StartCount = 0,
      'Fallback started after normal preferred-backend timeouts');
  finally
    Capture.Stop;
    Capture := nil;
  end;
end;

procedure TestPreferredBackendRecovery;
var
  Capture: IScreenCapture;
  Fallback: TScriptedScreenCapture;
  Frame: TCaptureFrame;
  Preferred: TScriptedScreenCapture;
begin
  Preferred := TScriptedScreenCapture.Create('Synthetic GPU preferred', True);
  Fallback := TScriptedScreenCapture.Create('Synthetic GDI fallback', False);
  Capture := CreateWindowsScreenCaptureWithFallback(Preferred, Fallback, 10);
  Frame := Default(TCaptureFrame);
  try
    Capture.Start;
    Check(Capture.CaptureFrame(Frame),
      'Fallback did not produce a frame after preferred failure');
    Check(Capture.BackendName = Fallback.BackendName,
      'Preferred failure did not activate fallback');
    ClearCaptureFrame(Frame);
    Sleep(20);
    Check(Capture.CaptureFrame(Frame),
      'Restored preferred backend did not produce a frame');
    Check(Capture.BackendName = Preferred.BackendName,
      'Fallback did not restore the preferred backend');
    Check((Preferred.StartCount = 2) and (Fallback.StartCount = 1),
      'Preferred-backend recovery start counts are invalid');
  finally
    Capture.Stop;
    ClearCaptureFrame(Frame);
    Capture := nil;
  end;
end;

{ A fallback that does not say why is how a black picture reaches somebody
  asking for help with nothing anywhere explaining it.

  Desktop Duplication matches its output by exact rectangle, so a screen that
  has been unplugged or moved makes it refuse; GDI then reads that rectangle
  out of a desktop which no longer contains it and returns black frames. The
  session reports no fault of any kind. The reason used to be caught and
  dropped on the floor - this is the test that it is not. }
procedure TestFallbackSaysWhy;
var
  Capture: IScreenCapture;
  Fallback: TScriptedScreenCapture;
  Frame: TCaptureFrame;
  Logger: TRecordingLogger;
  Recorder: ILogger;
begin
  Logger := TRecordingLogger.Create;
  Recorder := Logger;
  Fallback := TScriptedScreenCapture.Create('Synthetic GDI fallback', False);
  Capture := CreateWindowsScreenCaptureWithFallback(
    TFailingScreenCapture.Create(True), Fallback, 0, Recorder);
  Frame := Default(TCaptureFrame);
  try
    Capture.Start;
    Check(Capture.CaptureFrame(Frame),
      'The fallback produced no frame after the preferred backend refused');
    Check(Logger.Mentions('fell back to GDI'),
      'The fallback did not say that it had happened');
    { The reason itself, not merely that something happened. Without the
      message from underneath, the line would name a symptom and leave the
      cause where it was. }
    Check(Logger.Mentions('Intentional preferred backend start failure'),
      'The fallback did not carry the reason it was given');
    WriteLn('Fallback says why: OK');
  finally
    Capture.Stop;
    ClearCaptureFrame(Frame);
    Capture := nil;
    Recorder := nil;
  end;
end;

{ And a capture with no logger must still work. The logger is optional
  everywhere, and a diagnostic that becomes a dependency is a defect of its
  own. }
procedure TestFallbackWithoutALogger;
var
  Capture: IScreenCapture;
  Frame: TCaptureFrame;
begin
  Capture := CreateWindowsScreenCaptureWithFallback(
    TFailingScreenCapture.Create(True),
    TScriptedScreenCapture.Create('Synthetic GDI fallback', False), 0);
  Frame := Default(TCaptureFrame);
  try
    Capture.Start;
    Check(Capture.CaptureFrame(Frame),
      'A fallback without a logger did not produce a frame');
    WriteLn('Fallback without a logger: OK');
  finally
    Capture.Stop;
    ClearCaptureFrame(Frame);
    Capture := nil;
  end;
end;

{ A screen that is not there must not be captured as black.

  The second physical test of 0.3.170 unplugged a screen between one session
  and the next. Desktop Duplication refused, as it should; the wrapper fell
  back to GDI, as it always had; and GDI read the vanished rectangle out of
  the desktop and returned it. Two hundred and ninety-nine black frames
  reached somebody waiting to be helped, over thirty-one seconds, with no
  fault reported at either end. }
procedure TestVanishedScreenIsRefused;
var
  Attached: TCaptureRegion;
  Capture: IScreenCapture;
  Gone: TCaptureRegion;
  Logger: TRecordingLogger;
  LoggerInterface: ILogger;
  Reason: string;
  Refused: Boolean;
begin
  { What a real screen looks like, asked of the same process that will be
    asked about it - so that scaling cannot make the two disagree. }
  Attached := CreateCaptureRegion(0, 0, GetSystemMetrics(SM_CXSCREEN),
    GetSystemMetrics(SM_CYSCREEN));
  Check(RegionIsOnAnAttachedScreen(Attached),
    'The primary screen was not recognised as attached');

  { Far outside any desktop anyone has. This is what an unplugged screen's
    remembered rectangle becomes. }
  Gone := CreateCaptureRegion(100000, 100000, 1920, 1080);
  Check(not RegionIsOnAnAttachedScreen(Gone),
    'A rectangle on no screen was called attached');

  if WindowsDisplaySessionIsRemote then
  begin
    WriteLn('Vanished screen refused: skipped (Remote Desktop session)');
    Exit;
  end;

  { And end to end: a capture aimed at that rectangle must refuse to start
    rather than quietly produce an empty picture. }
  Refused := False;
  Logger := TRecordingLogger.Create;
  LoggerInterface := Logger;
  Capture := CreateWindowsScreenCaptureForRegion(Gone, LoggerInterface);
  try
    try
      Capture.Start;
    except
      on E: EScreenCaptureScreenGone do
      begin
        Refused := True;
        Reason := E.Message;
      end;
    end;
    Check(Refused,
      'A capture aimed at no screen started instead of refusing');
    Check(not Capture.IsActive,
      'A capture aimed at no screen reported itself active');

    { The whole reason travels in the exception, because it is reported once
      by whoever ends the session. Both halves of it: which rectangle went,
      and what was decided about it. }
    Check(Pos('1920x1080 at 100000,100000', Reason) > 0,
      'The refusal does not say which screen went');
    Check(Pos('rather than sending an empty picture', Reason) > 0,
      'The refusal does not say what was done about it');

    { And it is said once. This used to be logged here as well as raised, and
      the raise was reported again upstream, so one unplugged cable produced
      four identical ERROR lines - two of them from this object, because the
      worker's recovery attempt came straight back and asked again. Nothing
      is logged from here now. }
    Check(Logger.Lines.Count = 0, Format('A refused capture logged %d ' +
      'lines of its own, which are reported again by whoever ends the ' +
      'session', [Logger.Lines.Count]));
  finally
    Capture.Stop;
    Capture := nil;
    LoggerInterface := nil;
  end;
  WriteLn('Vanished screen refused: OK');
end;

begin
  try
    TestPascalAbi;
    TestCaptureRegion;
    TestWindowsDisplaySessionKind;
    TestUnavailablePreferredDoesNotTriggerFallback;
    TestPreferredBackendRecovery;
    TestFallbackSaysWhy;
    TestFallbackWithoutALogger;
    TestVanishedScreenIsRefused;
    TestCaptureBackend(TWindowsDesktopDuplicationCapture.Create);
    TestCaptureBackend(TWindowsGdiScreenCapture.Create);
    TestCaptureBackend(CreateWindowsScreenCapture);
    TestCaptureBackend(CreateWindowsScreenCaptureWithFallback(
      TFailingScreenCapture.Create(True), TWindowsGdiScreenCapture.Create));
    TestCaptureBackend(CreateWindowsScreenCaptureWithFallback(
      TFailingScreenCapture.Create(False), TWindowsGdiScreenCapture.Create));
    WriteLn('LetsAssist Windows screen capture tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
