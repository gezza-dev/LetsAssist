program CaptureWorkerTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Classes,
  LetsAssistCaptureIntf,
  LetsAssistCaptureActivity,
  LetsAssistCaptureWorker,
  SysUtils{$IFDEF MSWINDOWS},
  WindowsScreenCaptureFactory{$ENDIF};

type
  TTestStartupGate = class(TInterfacedObject, ICaptureStartupGate)
    Opened: LongInt;
    function Ready: Boolean;
  end;

  TSyntheticCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFailFirstCapture: Boolean;
    FHasFailed: Boolean;
    FEmitted: Boolean;
  public
    CaptureDelayMilliseconds: Cardinal;
    SingleDiagnosticFrame: Boolean;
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

function TTestStartupGate.Ready: Boolean;
begin Result := InterlockedCompareExchange(Opened,0,0)<>0;end;

function TSyntheticCapture.BackendName: string;
begin
  Result := 'Synthetic BGRA capture';
end;

procedure TSyntheticCapture.Start;
begin
  FActive := True;
  FEmitted := False;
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
  if SingleDiagnosticFrame and FEmitted then
  begin
    AFrame.Activity.Kind := cakTimeout;
    Exit(False);
  end;
  if CaptureDelayMilliseconds > 0 then
    Sleep(CaptureDelayMilliseconds);
  if FFailFirstCapture and not FHasFailed then
  begin
    FHasFailed := True;
    raise Exception.Create('Intentional transient capture failure');
  end;
  AFrame.Width := 4;
  if SingleDiagnosticFrame then
  begin
    AFrame.Activity.Kind := cakDesktop;
    AFrame.Activity.MetadataValid := True;
    AFrame.Activity.Width := 4;
    AFrame.Activity.Height := 2;
    AddCaptureActivityRect(AFrame.Activity, 0, 0, 4, 2, False);
    FEmitted := True;
  end;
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
      not CaptureFrameHasStorage(AFrame) then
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

{$IFDEF MSWINDOWS}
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

{$ENDIF}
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
    Check(Statistics.CaptureCalls >= Statistics.FramesCaptured,
      'Capture worker did not count capture calls');
    Check(Statistics.TotalCaptureCallMilliseconds >=
      Statistics.MaximumCaptureCallMilliseconds,
      'Capture worker total duration is below its maximum duration');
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

procedure RunCaptureTimingTest;
var
  BackendObject: TSyntheticCapture;
  Backend: IScreenCapture;
  Sink: TCountingFrameSink;
  SinkInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  { The worker measures call duration with GetTickCount64, whose granularity is
    about 15.6 ms whenever no process has raised the system timer resolution —
    the normal state of an otherwise idle machine, and of a Remote Desktop
    session. The synthetic delay therefore has to clear that granularity by a
    wide margin, or a 25 ms sleep legitimately measures 15 ms and the assertion
    below fails for reasons that have nothing to do with the worker. }
  BackendObject := TSyntheticCapture.Create;
  BackendObject.CaptureDelayMilliseconds := 60;
  Backend := BackendObject;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Worker := TCaptureWorker.Create(Backend, SinkInterface, 20, 3);
  try
    Worker.StartCapture;
    Sleep(400);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.CaptureCalls >= 3,
      'Capture timing test recorded too few calls');
    Check(Statistics.LastCaptureCallMilliseconds >= 20,
      'Capture timing test did not record the last call duration');
    Check(Statistics.MaximumCaptureCallMilliseconds >= 20,
      'Capture timing test did not record the maximum call duration');
    Check(Statistics.TotalCaptureCallMilliseconds >=
      Statistics.CaptureCalls * 20,
      'Capture timing test total duration is too small');
    Check(Statistics.BackendChanges = 0,
      'Stable capture backend reported a spurious change');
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

procedure TestDiagnosticTimeoutPropagation;
var
  Source: TSyntheticCapture;
  Backend: IScreenCapture;
  Sink: TCountingFrameSink;
  SinkIntf: ICaptureFrameSink;
  Worker: TCaptureWorker;
  Statistics: TCaptureWorkerStatistics;
  Deadline: QWord;
  Run: Integer;
begin
  Source := TSyntheticCapture.Create;
  Source.SingleDiagnosticFrame := True;
  {$IFDEF MSWINDOWS}
  Backend := CreateWindowsScreenCaptureWithFallback(Source, TSyntheticCapture.Create);
  {$ELSE}
  Backend := Source;
  {$ENDIF}
  for Run := 1 to 2 do
  begin
    Sink := TCountingFrameSink.Create;
    SinkIntf := Sink;
    Worker := TCaptureWorker.Create(Backend, SinkIntf, 30);
    try
      Worker.StartCapture;
      Deadline := GetTickCount64 + 2000;
      while (Worker.Statistics.CaptureCalls < 4) and (GetTickCount64 < Deadline) do Sleep(5);
      Worker.StopAndWait;
      Statistics := Worker.Statistics;
      Check((Statistics.CaptureCalls >= 4) and (Sink.Count = 1) and
        (Statistics.Activity.DesktopFrames = 1) and
        (Statistics.Activity.Timeouts = Statistics.CaptureCalls - 1) and
        (Statistics.Activity.FullDirtyFrames = 1) and
        (Statistics.Activity.Unavailable = 0),
        'Worker/fallback wrapper lost timeout metadata or reused previous-session counters');
      WriteLn('Capture activity survives empty polls and worker restart: OK');
    finally
      Worker.Free;
      SinkIntf := nil;
    end;
  end;
  Backend := nil;
end;

procedure TestStartupGate;
var Gate:TTestStartupGate; GateIntf:ICaptureStartupGate;
  Backend:IScreenCapture; Sink:TCountingFrameSink; SinkIntf:ICaptureFrameSink;
  Worker:TCaptureWorker; Deadline,Started:QWord; Mode:Integer;
  Stats:TCaptureWorkerStatistics;
begin
  for Mode:=0 to 2 do
  begin
    Gate:=TTestStartupGate.Create;GateIntf:=Gate;
    Backend:=TSyntheticCapture.Create;Sink:=TCountingFrameSink.Create;SinkIntf:=Sink;
    Worker:=TCaptureWorker.Create(Backend,SinkIntf,30,3,GateIntf);
    try
      Worker.StartCapture;Sleep(50);
      Check((Sink.Count=0) and (Worker.Statistics.StartedTimestampMilliseconds=0),
        'Capture started before paint readiness');
      Stats:=Worker.Statistics;
      Check((Stats.StartRequestedTimestampMilliseconds>0) and
        not CaptureStartupTimedOut(Stats,Stats.StartRequestedTimestampMilliseconds+9999) and
        CaptureStartupTimedOut(Stats,Stats.StartRequestedTimestampMilliseconds+10000),
        'Worker must get a fresh, bounded startup deadline even before backend readiness');
      if Mode=0 then InterlockedExchange(Gate.Opened,1);
      if Mode=1 then
      begin
        Started:=GetTickCount64;Worker.StopAndWait;
        Check((GetTickCount64-Started<500) and (Sink.Count=0),
          'Startup wait was not cancellable before the first frame');
      end
      else
      begin
        Deadline:=GetTickCount64+2000;
        while (Sink.Count=0) and (GetTickCount64<Deadline) do Sleep(5);
        Worker.StopAndWait;
        Check(Sink.Count>0,'Startup gate prevented bounded capture');
      end;
      Stats:=Worker.Statistics;
      if Mode<>1 then
        Check(not CaptureStartupTimedOut(Stats,Stats.StartRequestedTimestampMilliseconds+60000),
          'A worker that captured frames must not trigger the startup watchdog');
      Check(Stats.StartupGateUsed,'Startup wait was not measured');
      Check(Stats.StartupWaitTimedOut=(Mode=2),'Startup timeout result incorrect');
      if Mode=2 then Check((Stats.StartupWaitMilliseconds>=1000) and
        (Stats.StartupWaitMilliseconds<1500),'Startup timeout exceeded its bound');
    finally Worker.Free;end;
  end;
  WriteLn('PASS capture startup: no frames before paint readiness, cancellation, bounded timeout.');
end;

procedure TestCaptureStartupDeadline;
var Stats:TCaptureWorkerStatistics;
begin
  Stats:=Default(TCaptureWorkerStatistics);
  Check(not CaptureStartupTimedOut(Stats,60000),'Unstarted worker timed out');
  { The session has run for a minute, but its replacement capture just started. }
  Stats.StartRequestedTimestampMilliseconds:=60000;
  Check(not CaptureStartupTimedOut(Stats,60111),
    'Resolution restart inherited the old session deadline');
  Check(not CaptureStartupTimedOut(Stats,59999),'Earlier clock caused unsigned timeout');
  Check(CaptureStartupTimedOut(Stats,70000),'Missing first frame no longer times out');
  Stats.FramesCaptured:=1;
  Check(not CaptureStartupTimedOut(Stats,70000),'First frame did not clear startup watchdog');
  WriteLn('PASS per-worker first-frame deadline after resolution restart.');
end;

begin
  try
    TestCaptureStartupDeadline;
    TestStartupGate;
    TestDiagnosticTimeoutPropagation;
    TestInvalidFrameRate;
    RunWorkerTest(False);
    RunWorkerTest(True);
    RunCaptureTimingTest;
    RunNonGracefulWorkerStopTest;
    RunPacingPolicyTest;
    {$IFDEF MSWINDOWS}RunWindowsWorkerTest;{$ENDIF}
    WriteLn('LetsAssist capture worker tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
