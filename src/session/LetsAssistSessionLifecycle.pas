unit LetsAssistSessionLifecycle;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistSession;
type
  TSessionLifecycleAction = (slaState, slaClipboard, slaFiles, slaWallpaper,
    slaQuality, slaFlushLogs, slaStopDesktop, slaFinishConnection,
    slaFinishDiagnostics, slaEndLog, slaSweepLogs, slaRestore,
    slaPassword, slaStartDiagnostics, slaStartDesktop, slaClosePrompt);
  TSessionTransition = record
    Previous, State: TSessionState;
    Detail: string;
    LeftReady: Boolean;
  end;
  TSessionLifecycleActionEvent = procedure(Action:TSessionLifecycleAction;
    const Transition:TSessionTransition) of object;
  TSessionLifecycleFailureEvent = procedure(const Detail:string) of object;
  { Owner-thread application lifecycle extracted from MainForm. Backends retain
    resource construction/destruction; ordering, stale-event handling, exactly-once
    startup/finalization and fault isolation are identical for queued and pumped UI. }
  TSessionLifecycle = class
  private
    FState:TSessionState;
    FFinalized:Boolean;
    FLastFailure:string;
    FGeneration:QWord;
    FAction:TSessionLifecycleActionEvent;
    FReport,FStartFailure:TSessionLifecycleFailureEvent;
    function Run(Action:TSessionLifecycleAction;const T:TSessionTransition):Boolean;
  public
    constructor Create(Action:TSessionLifecycleActionEvent;
      Report,StartFailure:TSessionLifecycleFailureEvent);
    procedure Apply(State,CurrentState:TSessionState;const Detail:string);
    property State:TSessionState read FState;
  end;
implementation
constructor TSessionLifecycle.Create(Action:TSessionLifecycleActionEvent;
  Report,StartFailure:TSessionLifecycleFailureEvent);
begin inherited Create;FAction:=Action;FReport:=Report;FStartFailure:=StartFailure;FState:=ssIdle;end;
function TSessionLifecycle.Run(Action:TSessionLifecycleAction;const T:TSessionTransition):Boolean;
begin
  Result:=False;
  try
    if Assigned(FAction) then FAction(Action,T);
    Result:=True;
  except on E:Exception do begin
    FLastFailure:=E.Message;
    if Assigned(FReport) then
      try FReport('Session lifecycle step '+IntToStr(Ord(Action))+': '+E.ClassName+': '+E.Message);except end;
  end;end;
end;
procedure TSessionLifecycle.Apply(State,CurrentState:TSessionState;const Detail:string);
var T:TSessionTransition;Generation:QWord;Action:TSessionLifecycleAction;
  function Step(A:TSessionLifecycleAction):Boolean;
  begin Result:=Run(A,T) and (Generation=FGeneration);end;
begin
  { StopListening reports Idle before Connect. The delayed event must not tear
    down the new attempt, clear its role/password or close its diagnostics. }
  if (State=ssIdle) and not SessionIdleIsFinal(State,CurrentState) then Exit;
  if (State=ssReady) and (CurrentState<>ssReady) then Exit;
  T.Previous:=FState;T.State:=State;T.Detail:=Detail;
  T.LeftReady:=(FState=ssReady) and (State<>ssReady);
  FState:=State;Inc(FGeneration);Generation:=FGeneration;
  if State in [ssConnecting,ssNegotiating,ssReady] then FFinalized:=False;
  Step(slaState);if Generation<>FGeneration then Exit;
  Step(slaClipboard);if Generation<>FGeneration then Exit;
  if State<>ssReady then
    for Action:=slaFiles to slaQuality do begin
      Step(Action);if Generation<>FGeneration then Exit;
    end;
  if T.LeftReady and (State=ssDisconnecting) then Step(slaFlushLogs);
  if Generation<>FGeneration then Exit;
  if T.LeftReady or (State in [ssIdle,ssFailed,ssDisconnecting]) then Step(slaStopDesktop);
  if Generation<>FGeneration then Exit;
  { A receiver transport can resume listening directly after disconnect.
    Initial/duplicate listening events must not finalize a session. }
  if ((State in [ssIdle,ssFailed]) or
      ((State=ssListening) and not (T.Previous in [ssIdle,ssListening]))) and
      not FFinalized then begin
    FFinalized:=True; // callbacks can reenter; never finalize the same session twice
    for Action:=slaFinishConnection to slaRestore do begin
      Step(Action);if Generation<>FGeneration then Exit;
    end;
  end;
  if (State=ssAwaitingPassword) and (T.Previous<>State) then begin
    if not Step(slaPassword) then
      if (Generation=FGeneration) and Assigned(FStartFailure) then FStartFailure(FLastFailure);
    if Generation<>FGeneration then Exit;
  end;
  if State in [ssIdle,ssFailed,ssReady] then Step(slaClosePrompt);
  if Generation<>FGeneration then Exit;
  if (State=ssReady) and (T.Previous<>State) then begin
    if not Step(slaStartDiagnostics) or not Step(slaStartDesktop) then
      if (Generation=FGeneration) and Assigned(FStartFailure) then
        FStartFailure(FLastFailure);
  end;
end;
end.
