unit LetsAssistCaptureWorker;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Classes,
  LetsAssistCaptureActivity,
  LetsAssistCaptureIntf,
  SysUtils;

type
  TCaptureWorkerState = (
    cwsCreated,
    cwsStarting,
    cwsRunning,
    cwsRecovering,
    cwsStopping,
    cwsStopped,
    cwsFailed
  );

  TCaptureWorkerStatistics = record
    Activity: TCaptureActivityStatistics;
    State: TCaptureWorkerState;
    BackendName: string;
    BackendChanges: QWord;
    CaptureCalls: QWord;
    LastCompletedIterationTick: QWord;
    LastCaptureCallMilliseconds: QWord;
    MaximumCaptureCallMilliseconds: QWord;
    TotalCaptureCallMilliseconds: QWord;
    FramesCaptured: QWord;
    GpuSurfaceFramesCaptured: QWord;
    FramesUnavailable: QWord;
    CaptureErrors: QWord;
    RecoveryAttempts: QWord;
    PacingChanges: QWord;
    CurrentFrameIntervalMilliseconds: Cardinal;
    StartRequestedTimestampMilliseconds: QWord;
    StartedTimestampMilliseconds: QWord;
    StartupGateUsed: Boolean;
    StartupWaitMilliseconds: QWord;
    StartupWaitTimedOut: Boolean;
    StartupDetails: string;
    LastFrameTimestampMilliseconds: QWord;
    LastError: string;
  end;

  ICaptureFrameSink = interface
    ['{0953A1AE-33BE-48C6-B692-99F4F1720D9E}']
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
  end;

  ICaptureFrameSinkLifecycle = interface
    ['{18DAE502-F003-4743-A637-01BD2673C7B4}']
    procedure CaptureStarted;
    procedure CaptureStopping;
  end;

  { Optional admission feedback. False means the frame was not consumed and
    may be retried; True acknowledges admission, not delivery to the peer. }
  ICaptureFrameSinkAdmission = interface
    ['{119367ED-1C68-48E2-94BF-B5BE52627646}']
    function TryConsumeFrame(const AFrame: TCaptureFrame): Boolean;
  end;

  { Both callbacks run on the capture thread. ReleaseCaptureFrames must only
    discard storage, without draining the encoder or sending network data;
    it also runs during an abrupt stop or after a sink failure. }
  ICaptureFrameSinkMaintenance = interface
    ['{24188119-454A-48C3-9363-0B354946A5F9}']
    procedure CaptureUnavailable;
    procedure ReleaseCaptureFrames;
  end;

  ICapturePacingPolicy = interface
    ['{E84EEA3F-5860-4BF0-B432-E5765213C512}']
    function RecommendedFrameIntervalMilliseconds: Cardinal;
  end;

  ECaptureWorker = class(Exception);
  ECaptureFrameSink = class(ECaptureWorker);

  TCaptureWorker = class(TThread)
  private
    FBackend: IScreenCapture;
    FFrameIntervalMilliseconds: Cardinal;
    FFrameSink: ICaptureFrameSink;
    FStartupGate: ICaptureStartupGate;
    FHasStarted: Boolean;
    FLock: TRTLCriticalSection;
    FLockInitialized: Boolean;
    FMaxRecoveryAttempts: Cardinal;
    FNotifySinkOnStop: Boolean;
    FStatistics: TCaptureWorkerStatistics;
    FWakeEvent: PRTLEvent;
    FFrameNotified: LongInt;
    procedure CaptureOneFrame;
    procedure DelayUntil(ADeadlineMilliseconds: QWord);
    procedure IncrementCaptureError(const AMessage: string);
    procedure IncrementFrameCaptured(ATimestampMilliseconds: QWord);
    procedure IncrementFrameUnavailable;
    procedure RecordCaptureCall(ADurationMilliseconds: QWord);
    function RecommendedFrameIntervalMilliseconds: Cardinal;
    procedure RecoverBackend;
    procedure SetBackendName(const AName: string; ACountChange: Boolean);
    procedure SetState(AState: TCaptureWorkerState);
  protected
    procedure Execute; override;
  public
    constructor Create(const ABackend: IScreenCapture;
      const AFrameSink: ICaptureFrameSink; ATargetFramesPerSecond: Cardinal = 15;
      AMaxRecoveryAttempts: Cardinal = 3; const AStartupGate: ICaptureStartupGate = nil);
    destructor Destroy; override;
    procedure RequestStop;
    procedure WakeCapture;
    procedure StartCapture;
    procedure StopAndWait(ANotifySinkOnStop: Boolean = True);
    function Statistics: TCaptureWorkerStatistics;
  end;

function CaptureWorkerStateName(AState: TCaptureWorkerState): string;
function CaptureStartupTimedOut(const Stats: TCaptureWorkerStatistics;
  NowTick: QWord; TimeoutMilliseconds: QWord = 10000): Boolean;

implementation

function CaptureStartupTimedOut(const Stats: TCaptureWorkerStatistics;
  NowTick, TimeoutMilliseconds: QWord): Boolean;
begin
  Result := (Stats.FramesCaptured = 0) and
    (Stats.StartRequestedTimestampMilliseconds > 0) and
    (NowTick >= Stats.StartRequestedTimestampMilliseconds) and
    (NowTick - Stats.StartRequestedTimestampMilliseconds >= TimeoutMilliseconds);
end;

procedure CaptureFrameReady(Context: Pointer); cdecl;
begin
  TCaptureWorker(Context).WakeCapture;
end;

procedure TCaptureWorker.WakeCapture;
begin
  InterlockedExchange(FFrameNotified, 1);
  RTLEventSetEvent(FWakeEvent);
end;

function CaptureWorkerStateName(AState: TCaptureWorkerState): string;
begin
  case AState of
    cwsCreated: Result := 'created';
    cwsStarting: Result := 'starting';
    cwsRunning: Result := 'running';
    cwsRecovering: Result := 'recovering';
    cwsStopping: Result := 'stopping';
    cwsStopped: Result := 'stopped';
    cwsFailed: Result := 'failed';
  else
    Result := 'unknown';
  end;
end;

constructor TCaptureWorker.Create(const ABackend: IScreenCapture;
  const AFrameSink: ICaptureFrameSink; ATargetFramesPerSecond: Cardinal;
  AMaxRecoveryAttempts: Cardinal; const AStartupGate: ICaptureStartupGate);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  InitCriticalSection(FLock);
  FLockInitialized := True;
  FWakeEvent := RTLEventCreate;
  if not Assigned(ABackend) then
    raise EArgumentNilException.Create('Capture backend is required');
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Capture frame sink is required');
  if (ATargetFramesPerSecond < 1) or (ATargetFramesPerSecond > 60) then
    raise EArgumentOutOfRangeException.Create(
      'Target frame rate must be between 1 and 60 FPS');
  FBackend := ABackend;
  FFrameSink := AFrameSink;
  FStartupGate := AStartupGate;
  FFrameIntervalMilliseconds :=
    (1000 + ATargetFramesPerSecond - 1) div ATargetFramesPerSecond;
  FMaxRecoveryAttempts := AMaxRecoveryAttempts;
  FNotifySinkOnStop := True;
  FStatistics := Default(TCaptureWorkerStatistics);
  FStatistics.State := cwsCreated;
  FStatistics.BackendName := ABackend.BackendName;
  FStatistics.CurrentFrameIntervalMilliseconds :=
    FFrameIntervalMilliseconds;
end;

destructor TCaptureWorker.Destroy;
begin
  StopAndWait;
  FFrameSink := nil;
  FBackend := nil;
  if Assigned(FWakeEvent) then
    RTLEventDestroy(FWakeEvent);
  if FLockInitialized then
    DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TCaptureWorker.SetState(AState: TCaptureWorkerState);
begin
  EnterCriticalSection(FLock);
  try
    FStatistics.State := AState;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCaptureWorker.SetBackendName(const AName: string;
  ACountChange: Boolean);
begin
  EnterCriticalSection(FLock);
  try
    if FStatistics.BackendName <> AName then
    begin
      if ACountChange and (FStatistics.BackendName <> '') then
        Inc(FStatistics.BackendChanges);
      FStatistics.BackendName := AName;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCaptureWorker.RecordCaptureCall(ADurationMilliseconds: QWord);
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.CaptureCalls);
    Inc(FStatistics.TotalCaptureCallMilliseconds, ADurationMilliseconds);
    FStatistics.LastCaptureCallMilliseconds := ADurationMilliseconds;
    if ADurationMilliseconds > FStatistics.MaximumCaptureCallMilliseconds then
      FStatistics.MaximumCaptureCallMilliseconds := ADurationMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCaptureWorker.IncrementFrameCaptured(
  ATimestampMilliseconds: QWord);
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.FramesCaptured);
    FStatistics.LastFrameTimestampMilliseconds := ATimestampMilliseconds;
    FStatistics.LastError := '';
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCaptureWorker.IncrementFrameUnavailable;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.FramesUnavailable);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCaptureWorker.IncrementCaptureError(const AMessage: string);
begin
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.CaptureErrors);
    FStatistics.LastError := AMessage;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TCaptureWorker.RecommendedFrameIntervalMilliseconds: Cardinal;
var
  Interval: Cardinal;
  Policy: ICapturePacingPolicy;
begin
  Interval := FFrameIntervalMilliseconds;
  if Supports(FFrameSink, ICapturePacingPolicy, Policy) then
  begin
    Interval := Policy.RecommendedFrameIntervalMilliseconds;
    if (Interval < 16) or (Interval > 10000) then
      raise ECaptureFrameSink.Create(
        'Capture pacing policy returned an invalid interval');
  end;
  EnterCriticalSection(FLock);
  try
    if FStatistics.CurrentFrameIntervalMilliseconds <> Interval then
    begin
      FStatistics.CurrentFrameIntervalMilliseconds := Interval;
      Inc(FStatistics.PacingChanges);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := Interval;
end;

procedure TCaptureWorker.DelayUntil(ADeadlineMilliseconds: QWord);
var
  CurrentTime: QWord;
  Remaining: QWord;
begin
  if Terminated then
    Exit;
  CurrentTime := GetTickCount64;
  if CurrentTime >= ADeadlineMilliseconds then
    Exit;
  Remaining := ADeadlineMilliseconds - CurrentTime;
  if Remaining > QWord(High(LongInt)) then
    Remaining := QWord(High(LongInt));
  RTLEventWaitFor(FWakeEvent, LongInt(Remaining));
  RTLEventResetEvent(FWakeEvent);
end;

procedure TCaptureWorker.CaptureOneFrame;
var
  Captured: Boolean;
  CaptureStarted: QWord;
  Frame: TCaptureFrame;
  Maintenance: ICaptureFrameSinkMaintenance;
begin
  Frame := Default(TCaptureFrame);
  try
    CaptureStarted := GetTickCount64;
    try
      Captured := FBackend.CaptureFrame(Frame);
      EnterCriticalSection(FLock);
      try
        AccumulateCaptureActivity(FStatistics.Activity, Frame.Activity);
      finally
        LeaveCriticalSection(FLock);
      end;
    finally
      RecordCaptureCall(GetTickCount64 - CaptureStarted);
      SetBackendName(FBackend.BackendName, True);
    end;
    try
      if Captured then
        FFrameSink.ConsumeFrame(Frame)
      else
      begin
        IncrementFrameUnavailable;
        if Supports(FFrameSink, ICaptureFrameSinkMaintenance, Maintenance) then
          Maintenance.CaptureUnavailable;
        Exit;
      end;
    except
      on E: Exception do
        raise ECaptureFrameSink.CreateFmt('Frame sink failed: %s',
          [E.Message]);
    end;
    if Assigned(Frame.Surface) then
    begin
      EnterCriticalSection(FLock);
      try
        Inc(FStatistics.GpuSurfaceFramesCaptured);
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
    IncrementFrameCaptured(Frame.TimestampMilliseconds);
  finally
    ClearCaptureFrame(Frame);
  end;
end;

procedure TCaptureWorker.RecoverBackend;
begin
  SetState(cwsRecovering);
  try
    FBackend.Stop;
  except
    { Recovery continues with a clean Start attempt. }
  end;
  DelayUntil(GetTickCount64 + 100);
  if Terminated then
    Exit;
  FBackend.Start;
  SetBackendName(FBackend.BackendName, True);
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.RecoveryAttempts);
  finally
    LeaveCriticalSection(FLock);
  end;
  SetState(cwsRunning);
end;

procedure TCaptureWorker.Execute;
var
  ConsecutiveErrors: Cardinal;
  Deadline: QWord;
  FrameIntervalMilliseconds: Cardinal;
  IterationStarted: QWord;
  Lifecycle: ICaptureFrameSinkLifecycle;
  NotifySinkOnStop: Boolean;
  Maintenance: ICaptureFrameSinkMaintenance;
  StartupTick: QWord;
  StartupReady: Boolean;
  StartupDiagnostics: ICaptureStartupDiagnostics;
  Notification: ICaptureFrameNotification;
  EventDriven: Boolean;
begin
  ConsecutiveErrors := 0;
  EventDriven := False;
  try
    SetState(cwsStarting);
    if Supports(FBackend, ICaptureFrameNotification, Notification) then
      EventDriven := Notification.SetFrameNotification(@CaptureFrameReady, Self);
    if Assigned(FStartupGate) then
    begin
      StartupTick := GetTickCount64;
      StartupReady := False;
      while not Terminated do
      begin
        StartupReady := FStartupGate.Ready;
        if StartupReady or (GetTickCount64 - StartupTick >= 1000) then Break;
        DelayUntil(GetTickCount64 + 10);
      end;
      EnterCriticalSection(FLock);
      try
        FStatistics.StartupGateUsed := True;
        FStatistics.StartupWaitMilliseconds := GetTickCount64 - StartupTick;
        FStatistics.StartupWaitTimedOut := not StartupReady and not Terminated;
        if Supports(FStartupGate,ICaptureStartupDiagnostics,StartupDiagnostics) then
          FStatistics.StartupDetails := StartupDiagnostics.Description;
      finally LeaveCriticalSection(FLock);end;
      FStartupGate := nil;
    end;
    if not Terminated then
    begin
      FBackend.Start;
      SetBackendName(FBackend.BackendName, False);
      if Supports(FFrameSink, ICaptureFrameSinkLifecycle, Lifecycle) then
        Lifecycle.CaptureStarted;
      EnterCriticalSection(FLock);
      try
        FStatistics.StartedTimestampMilliseconds := GetTickCount64;
      finally
        LeaveCriticalSection(FLock);
      end;
      SetState(cwsRunning);
    end;
    while not Terminated do
    begin
      InterlockedExchange(FFrameNotified, 0);
      RTLEventResetEvent(FWakeEvent);
      IterationStarted := GetTickCount64;
      try
        CaptureOneFrame;
        EnterCriticalSection(FLock);
        try
          FStatistics.LastCompletedIterationTick := GetTickCount64;
        finally
          LeaveCriticalSection(FLock);
        end;
        ConsecutiveErrors := 0;
      except
        on E: ECaptureFrameSink do
          raise;
        on E: Exception do
        begin
          if Terminated then
            Break;
          Inc(ConsecutiveErrors);
          IncrementCaptureError(E.Message);
          if ConsecutiveErrors > FMaxRecoveryAttempts then
            raise ECaptureWorker.CreateFmt(
              'Capture backend failed after %d recovery attempts: %s',
              [FMaxRecoveryAttempts, E.Message]);
          RecoverBackend;
        end;
      end;
      FrameIntervalMilliseconds := RecommendedFrameIntervalMilliseconds;
      Deadline := IterationStarted + FrameIntervalMilliseconds;
      if EventDriven then
      begin
        { A capture callback never bypasses the policy's minimum interval.
          Keep the signal across that interval, including coalesced callbacks. }
        while not Terminated and (GetTickCount64 < Deadline) do
          DelayUntil(Deadline);
        if not Terminated and (InterlockedCompareExchange(FFrameNotified, 0, 0) = 0) then
          { Bound idle maintenance: retained-surface refresh and liveness are
            serviced even when ScreenCaptureKit emits no new Complete frame. }
          DelayUntil(GetTickCount64 + 100);
      end
      else
        DelayUntil(Deadline);
    end;
    SetState(cwsStopping);
  except
    on E: Exception do
    begin
      IncrementCaptureError(E.Message);
      SetState(cwsFailed);
    end;
  end;
  if Assigned(Notification) then
    try
      Notification.SetFrameNotification(nil, nil);
    except
      on E: Exception do IncrementCaptureError('Capture notification removal: ' + E.Message);
    end;
  EnterCriticalSection(FLock);
  try
    NotifySinkOnStop := FNotifySinkOnStop;
  finally
    LeaveCriticalSection(FLock);
  end;
  if NotifySinkOnStop and
    Supports(FFrameSink, ICaptureFrameSinkLifecycle, Lifecycle) then
  begin
    try
      Lifecycle.CaptureStopping;
    except
      on E: Exception do
      begin
        IncrementCaptureError('Frame sink shutdown failed: ' + E.Message);
        SetState(cwsFailed);
      end;
    end;
  end;
  if Supports(FFrameSink, ICaptureFrameSinkMaintenance, Maintenance) then
  begin
    try
      Maintenance.ReleaseCaptureFrames;
    except
      on E: Exception do
      begin
        IncrementCaptureError('Frame sink cleanup failed: ' + E.Message);
        SetState(cwsFailed);
      end;
    end;
  end;
  try
    FBackend.Stop;
  except
    on E: Exception do
      IncrementCaptureError(E.Message);
  end;
  if Statistics.State <> cwsFailed then
    SetState(cwsStopped);
end;

procedure TCaptureWorker.StartCapture;
begin
  if Statistics.State <> cwsCreated then
    raise ECaptureWorker.Create('Capture worker can only be started once');
  EnterCriticalSection(FLock);
  try
    { Every restarted worker gets its own first-frame deadline, including
      time spent waiting for paint readiness or starting the backend. }
    FStatistics.StartRequestedTimestampMilliseconds := GetTickCount64;
  finally
    LeaveCriticalSection(FLock);
  end;
  FHasStarted := True;
  Start;
end;

procedure TCaptureWorker.RequestStop;
begin
  Terminate;
  if Assigned(FWakeEvent) then
    RTLEventSetEvent(FWakeEvent);
end;

procedure TCaptureWorker.StopAndWait(ANotifySinkOnStop: Boolean);
begin
  EnterCriticalSection(FLock);
  try
    FNotifySinkOnStop := ANotifySinkOnStop;
  finally
    LeaveCriticalSection(FLock);
  end;
  RequestStop;
  if not FHasStarted then
    Exit;
  if Finished then
    Exit;
  if ThreadID <> TThreadID(0) then
    WaitFor;
end;

function TCaptureWorker.Statistics: TCaptureWorkerStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
