program CaptureWorkerTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  Classes,
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  SysUtils,
  WindowsScreenCaptureFactory;

type
  TSyntheticCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFailFirstCapture: Boolean;
    FHasFailed: Boolean;
  public
    constructor Create(AFailFirstCapture: Boolean = False);
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  TCountingFrameSink = class(TInterfacedObject, ICaptureFrameSink,
    ICaptureFrameSinkLifecycle)
  private
    FAcceptAnyDimensions: Boolean;
    FCount: QWord;
    FLock: TRTLCriticalSection;
    FStartedCount: Cardinal;
    FStoppingCount: Cardinal;
  public
    constructor Create(AAcceptAnyDimensions: Boolean = False);
    destructor Destroy; override;
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    function Count: QWord;
    function StartedCount: Cardinal;
    function StoppingCount: Cardinal;
  end;

  TFixedPacingFrameSink = class(TCountingFrameSink, ICapturePacingPolicy)
  public
    IntervalMilliseconds: Cardinal;
    function RecommendedFrameIntervalMilliseconds: Cardinal;
  end;

constructor TSyntheticCapture.Create(AFailFirstCapture: Boolean);
begin
  inherited Create;
  FFailFirstCapture := AFailFirstCapture;
end;

function TSyntheticCapture.BackendName: string;
begin
  Result := 'Synthetic BGRA capture';
end;

procedure TSyntheticCapture.Start;
begin
  FActive := True;
end;

procedure TSyntheticCapture.Stop;
begin
  FActive := False;
end;

function TSyntheticCapture.CaptureFrame(out AFrame: TCaptureFrame): Boolean;
var
  PixelIndex: Integer;
begin
  AFrame := Default(TCaptureFrame);
  if not FActive then
    raise Exception.Create('Synthetic capture is not active');
  if FFailFirstCapture and not FHasFailed then
  begin
    FHasFailed := True;
    raise Exception.Create('Intentional transient capture failure');
  end;
  AFrame.Width := 4;
  AFrame.Height := 2;
  AFrame.Stride := 16;
  AFrame.PixelFormat := cpfBgra32;
  AFrame.TimestampMilliseconds := GetTickCount64;
  SetLength(AFrame.Pixels, AFrame.Stride * AFrame.Height);
  for PixelIndex := 0 to High(AFrame.Pixels) do
    AFrame.Pixels[PixelIndex] := Byte(PixelIndex);
  Result := True;
end;

function TSyntheticCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

constructor TCountingFrameSink.Create(AAcceptAnyDimensions: Boolean);
begin
  inherited Create;
  FAcceptAnyDimensions := AAcceptAnyDimensions;
  InitCriticalSection(FLock);
end;

destructor TCountingFrameSink.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TCountingFrameSink.ConsumeFrame(const AFrame: TCaptureFrame);
begin
  if FAcceptAnyDimensions then
  begin
    if (AFrame.Width = 0) or (AFrame.Height = 0) or
      (QWord(Length(AFrame.Pixels)) <> CaptureFrameByteCount(AFrame)) then
      raise Exception.Create('Frame sink received an invalid real frame');
  end
  else if (AFrame.Width <> 4) or (AFrame.Height <> 2) or
    (Length(AFrame.Pixels) <> 32) then
    raise Exception.Create('Frame sink received an invalid frame');
  EnterCriticalSection(FLock);
  try
    Inc(FCount);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCountingFrameSink.CaptureStarted;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStartedCount);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCountingFrameSink.CaptureStopping;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStoppingCount);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure Check(ACondition: Boolean; const AMessage: string); forward;

procedure RunWindowsWorkerTest;
var
  Backend: IScreenCapture;
  Sink: TCountingFrameSink;
  SinkInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Backend := CreateWindowsScreenCapture;
  Sink := TCountingFrameSink.Create(True);
  SinkInterface := Sink;
  Worker := TCaptureWorker.Create(Backend, SinkInterface, 10, 3);
  try
    Worker.StartCapture;
    WriteLn('Windows worker capture active');
    Sleep(500);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Windows capture worker did not reach stopped state');
    Check(Statistics.CaptureErrors = 0,
      'Windows capture worker recorded an unexpected failure');
    Check(Sink.Count > 0,
      'Windows capture worker did not deliver a real frame');
    WriteLn(Format('%s worker: OK (%d frames)',
      [Statistics.BackendName, Sink.Count]));
  finally
    Worker.Free;
    SinkInterface := nil;
    Backend := nil;
  end;
end;

function TCountingFrameSink.Count: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := FCount;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TCountingFrameSink.StartedCount: Cardinal;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStartedCount;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TCountingFrameSink.StoppingCount: Cardinal;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStoppingCount;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TFixedPacingFrameSink.RecommendedFrameIntervalMilliseconds: Cardinal;
begin
  Result := IntervalMilliseconds;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure RunWorkerTest(AFailFirstCapture: Boolean);
var
  Backend: IScreenCapture;
  Elapsed: QWord;
  Sink: TCountingFrameSink;
  SinkInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  StopStarted: QWord;
  Worker: TCaptureWorker;
begin
  Backend := TSyntheticCapture.Create(AFailFirstCapture);
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Worker := TCaptureWorker.Create(Backend, SinkInterface, 20, 3);
  try
    Worker.StartCapture;
    Sleep(360);
    StopStarted := GetTickCount64;
    Worker.StopAndWait;
    Elapsed := GetTickCount64 - StopStarted;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Capture worker did not reach stopped state');
    Check(Elapsed < 200, 'Capture worker stop was not responsive');
    Check(Sink.Count >= 4, 'Capture worker produced too few frames');
    Check(Sink.Count <= 10, 'Capture worker did not enforce frame pacing');
    Check(Statistics.FramesCaptured = Sink.Count,
      'Capture worker frame statistics do not match the sink');
    Check((Sink.StartedCount = 1) and (Sink.StoppingCount = 1),
      'Graceful capture worker lifecycle notifications are incomplete');
    Check(Statistics.BackendName = 'Synthetic BGRA capture',
      'Capture worker did not report its active backend');
    if AFailFirstCapture then
    begin
      Check(Statistics.CaptureErrors >= 1,
        'Capture worker did not record the transient failure');
      Check(Statistics.RecoveryAttempts = 1,
        'Capture worker did not perform exactly one recovery');
    end
    else
    begin
      Check(Statistics.CaptureErrors = 0,
        'Capture worker recorded an unexpected failure');
      Check(Statistics.RecoveryAttempts = 0,
        'Capture worker performed an unexpected recovery');
    end;
  finally
    Worker.Free;
    SinkInterface := nil;
    Backend := nil;
  end;
end;

procedure RunNonGracefulWorkerStopTest;
var
  Backend: IScreenCapture;
  Sink: TCountingFrameSink;
  SinkInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Backend := TSyntheticCapture.Create;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Worker := TCaptureWorker.Create(Backend, SinkInterface, 20, 3);
  try
    Worker.StartCapture;
    Sleep(120);
    Worker.StopAndWait(False);
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Non-graceful capture worker stop did not reach stopped state');
    Check(Sink.StartedCount = 1,
      'Non-graceful capture worker did not notify sink startup');
    Check(Sink.StoppingCount = 0,
      'Non-graceful capture worker incorrectly notified sink shutdown');
  finally
    Worker.Free;
    SinkInterface := nil;
    Backend := nil;
  end;
end;

procedure RunPacingPolicyTest;
var
  Backend: IScreenCapture;
  Sink: TFixedPacingFrameSink;
  SinkInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Backend := TSyntheticCapture.Create;
  Sink := TFixedPacingFrameSink.Create;
  Sink.IntervalMilliseconds := 200;
  SinkInterface := Sink;
  Worker := TCaptureWorker.Create(Backend, SinkInterface, 20, 3);
  try
    Worker.StartCapture;
    Sleep(450);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check((Sink.Count >= 2) and (Sink.Count <= 4),
      'Capture worker did not honor the sink pacing policy');
    Check((Statistics.CurrentFrameIntervalMilliseconds = 200) and
      (Statistics.PacingChanges = 1),
      'Capture worker did not expose its pacing transition');
  finally
    Worker.Free;
    SinkInterface := nil;
    Backend := nil;
  end;
end;

procedure TestInvalidFrameRate;
var
  Backend: IScreenCapture;
  RaisedExpectedError: Boolean;
  Sink: ICaptureFrameSink;
  Worker: TCaptureWorker;
begin
  Backend := TSyntheticCapture.Create;
  Sink := TCountingFrameSink.Create;
  Worker := nil;
  RaisedExpectedError := False;
  try
    try
      Worker := TCaptureWorker.Create(Backend, Sink, 0);
    except
      on E: EArgumentOutOfRangeException do
        RaisedExpectedError := True;
    end;
    Check(RaisedExpectedError, 'Capture worker accepted a zero frame rate');
  finally
    Worker.Free;
    Sink := nil;
    Backend := nil;
  end;
end;

begin
  try
    TestInvalidFrameRate;
    RunWorkerTest(False);
    RunWorkerTest(True);
    RunNonGracefulWorkerStopTest;
    RunPacingPolicyTest;
    RunWindowsWorkerTest;
    WriteLn('LetsAssist capture worker tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
