unit LetsAssistRendezvousRouter;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistRendezvousPresence;
type
 TRoutedEvent=record Event:TRendezvousEvent;Epoch:QWord;end;
 TRoutedPayload=record Payload:UTF8String;Route:Integer;Epoch:QWord;end;
 // Two independent listeners are needed when the peers use different proxy
 // modes. An admission exchange is pinned to one listener, never broadcast.
 TRendezvousRouter=class(TThread)
 private
  FLock:TRTLCriticalSection;
  FPrimary,FBackup:TRendezvousPresence;
  FBackupTransport:IRendezvousTransport;
  FSigner:IRendezvousSigner;
  FBase,FID,FCaps,FFailure,FDescription:string;
  FDeliveredBinding:string;
  FRole:TRendezvousRole;
  FState:TRendezvousPresenceState;
  FEvents:array of TRoutedEvent;
  FOutbound:array of TRoutedPayload;
  FEpoch,FDeliveredEpoch:QWord;
  FSelected:Integer;
  FPending:array[1..2] of Boolean;
  FPendingEvent:array[1..2] of TRendezvousEvent;
  FLocked,FPrimaryEnabled,FFellBack:Boolean;
  FStarted:QWord;
  FSelectedAt:QWord;
  FAuthenticationStarted:Boolean;
  FProbeTimeout:Cardinal;
  FNotifyPeerOnCancel:LongInt;
  procedure StartBackup;
  procedure ReceiveFrom(P:TRendezvousPresence;Route:Integer);
  procedure AcceptPending;
  procedure Publish(const E:TRendezvousEvent);
  procedure Snapshot;
  procedure FallBack(const Reason:string);
 protected
  procedure Execute;override;
 public
  constructor Create(const Base,ID:string;Role:TRendezvousRole;const Caps:string;
   Primary,Backup:IRendezvousTransport;Signer:IRendezvousSigner;ProbeTimeout:Cardinal=8000);
  destructor Destroy;override;
  procedure Cancel;
  { Before password submission, retire the selected route gracefully so its
    signed, attempt-bound bye reaches the receiver. Never waits on the UI. }
  procedure CancelPendingAdmission;
  procedure SendEnvelope(const Payload:UTF8String);
  function NextEvent(out E:TRendezvousEvent):Boolean;
  function State(out Failure:string):TRendezvousPresenceState;
  function RouteDescription:string;
  function NeedsListenerRefresh:Boolean;
  function AdmissionBinding:string;
 end;
implementation
constructor TRendezvousRouter.Create(const Base,ID:string;Role:TRendezvousRole;const Caps:string;
 Primary,Backup:IRendezvousTransport;Signer:IRendezvousSigner;ProbeTimeout:Cardinal);
begin
 inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
 FBase:=Base;FID:=ID;FCaps:=Caps;FRole:=Role;FSigner:=Signer;
 FPrimaryEnabled:=Assigned(Primary);FBackupTransport:=Backup;FProbeTimeout:=ProbeTimeout;
 FState:=rpsConnecting;FStarted:=GetTickCount64;
 if FPrimaryEnabled then FPrimary:=TRendezvousPresence.Create(Base,ID,Role,Caps,Primary,Signer);
 if not FPrimaryEnabled or (Role=rrReceiver) then StartBackup;
 if not FPrimaryEnabled then FSelected:=2;
 Start;
end;
destructor TRendezvousRouter.Destroy;
begin inherited Destroy;DoneCriticalSection(FLock);end;
procedure TRendezvousRouter.StartBackup;
begin
 if Assigned(FBackup) then Exit;
 FBackup:=TRendezvousPresence.Create(FBase,FID,FRole,FCaps,FBackupTransport,FSigner);
 FBackupTransport:=nil;
end;
procedure TRendezvousRouter.Cancel;
begin Terminate;end;
procedure TRendezvousRouter.CancelPendingAdmission;
begin InterlockedExchange(FNotifyPeerOnCancel,1);Terminate;end;
procedure TRendezvousRouter.Publish(const E:TRendezvousEvent);
begin
 EnterCriticalSection(FLock);
 try SetLength(FEvents,Length(FEvents)+1);FEvents[High(FEvents)].Event:=E;FEvents[High(FEvents)].Epoch:=FEpoch;
 finally LeaveCriticalSection(FLock);end;
end;
function TRendezvousRouter.NextEvent(out E:TRendezvousEvent):Boolean;
var I:Integer;
begin
 EnterCriticalSection(FLock);
 try
  E:=Default(TRendezvousEvent);Result:=Length(FEvents)>0;if not Result then Exit;
  E:=FEvents[0].Event;FDeliveredEpoch:=FEvents[0].Epoch;FDeliveredBinding:=E.Binding;for I:=1 to High(FEvents) do FEvents[I-1]:=FEvents[I];SetLength(FEvents,Length(FEvents)-1);
 finally LeaveCriticalSection(FLock);end;
end;
procedure TRendezvousRouter.SendEnvelope(const Payload:UTF8String);
begin
 EnterCriticalSection(FLock);
 try
  if not FLocked or (FDeliveredEpoch<>FEpoch) then Exit;
  SetLength(FOutbound,Length(FOutbound)+1);
  FOutbound[High(FOutbound)].Payload:=Payload;FOutbound[High(FOutbound)].Route:=FSelected;FOutbound[High(FOutbound)].Epoch:=FEpoch;
 finally LeaveCriticalSection(FLock);end;
end;
function TRendezvousRouter.State(out Failure:string):TRendezvousPresenceState;
begin EnterCriticalSection(FLock);try Result:=FState;Failure:=FFailure;finally LeaveCriticalSection(FLock);end;end;
function TRendezvousRouter.RouteDescription:string;
begin EnterCriticalSection(FLock);try Result:=FDescription;finally LeaveCriticalSection(FLock);end;end;
function TRendezvousRouter.AdmissionBinding:string;
begin EnterCriticalSection(FLock);try Result:=FDeliveredBinding;finally LeaveCriticalSection(FLock);end;end;
function TRendezvousRouter.NeedsListenerRefresh:Boolean;
begin EnterCriticalSection(FLock);try Result:=FPrimaryEnabled and FFellBack;finally LeaveCriticalSection(FLock);end;end;
procedure TRendezvousRouter.FallBack(const Reason:string);
begin
 EnterCriticalSection(FLock);try FFellBack:=True;finally LeaveCriticalSection(FLock);end;
 if Assigned(FPrimary) then FPrimary.Cancel;
 StartBackup;
 EnterCriticalSection(FLock);
 try FSelected:=2;FLocked:=False;FAuthenticationStarted:=False;Inc(FEpoch);
  FDescription:='ntfy fallback: '+Reason;
 finally LeaveCriticalSection(FLock);end;
end;
procedure TRendezvousRouter.ReceiveFrom(P:TRendezvousPresence;Route:Integer);
var E:TRendezvousEvent;Accept:Boolean;
begin
 if not Assigned(P) then Exit;
 if (Route=1) and FFellBack then Exit;
 while P.NextEvent(E) do begin
  Accept:=False;
  EnterCriticalSection(FLock);
  try
   if (FRole=rrReceiver) and (E.Kind=rekSessionRequest) and FLocked and (FSelected<>Route) then begin
    if not FAuthenticationStarted and (GetTickCount64-FSelectedAt>=6000) then begin
     FLocked:=False;FSelected:=0;Inc(FEpoch);
    end else begin FPending[Route]:=True;FPendingEvent[Route]:=E;end;
   end;
   if E.Kind=rekPeerGone then FPending[Route]:=False;
   if not FLocked and
      (((FRole=rrReceiver) and (E.Kind=rekSessionRequest)) or
       ((FRole=rrAssistant) and (E.Kind in [rekPeerReady,rekEnvelope]))) then begin
    FSelected:=Route;FLocked:=True;FAuthenticationStarted:=False;FSelectedAt:=GetTickCount64;Inc(FEpoch);
    if Route=1 then FDescription:='Nostr selected'
    else FDescription:='ntfy selected';
   end;
   Accept:=(FSelected=Route) and (E.Kind<>rekRegistered);
   if Accept and (E.Kind=rekEnvelope) and
      (((FRole=rrAssistant) and (Pos('admit-',string(E.Payload))=1)) or
       (Pos('admit-request ',string(E.Payload))=1) or
       (Pos('admit-response ',string(E.Payload))=1)) then FAuthenticationStarted:=True;
   // Preserve the standard identity-ownership recovery while idle, including
   // when Nostr is healthy but the backup standby needs a registered identity.
   if not FLocked and (Route=2) and (E.Kind=rekError) and
      (Pos('not this identity',string(E.Payload))>0) then Accept:=True;
   if Accept and (FRole=rrReceiver) and (E.Kind=rekPeerGone) then begin
    FLocked:=False;FAuthenticationStarted:=False;FSelected:=0;Inc(FEpoch);
   end;
  finally LeaveCriticalSection(FLock);end;
  if Accept then Publish(E);
 end;
end;
procedure TRendezvousRouter.AcceptPending;
var Route:Integer;E:TRendezvousEvent;
begin
 if (FRole<>rrReceiver) or FLocked then Exit;
 Route:=0;if FPending[1] and not FFellBack then Route:=1 else if FPending[2] then Route:=2;
 if Route=0 then Exit;
 EnterCriticalSection(FLock);
 try
  FPending[Route]:=False;E:=FPendingEvent[Route];FSelected:=Route;FLocked:=True;FAuthenticationStarted:=False;FSelectedAt:=GetTickCount64;Inc(FEpoch);
  if Route=1 then FDescription:='Nostr selected' else FDescription:='ntfy selected';
 finally LeaveCriticalSection(FLock);end;
 Publish(E);
end;
procedure TRendezvousRouter.Snapshot;
var S,NS:TRendezvousPresenceState;Why,NWhy,Desc:string;
begin
 S:=rpsWaiting;Why:='Rendezvous unavailable';Desc:='ntfy';
 if Assigned(FBackup) then begin NS:=FBackup.State(NWhy);S:=NS;Why:=NWhy;end;
 if Assigned(FPrimary) and not FFellBack then begin
  if (FSelected<>2) then begin
   S:=FPrimary.State(Why);Desc:='Nostr';
   if (FRole=rrReceiver) and not FLocked and (S<>rpsAttached) and Assigned(FBackup) and (NS=rpsAttached) then begin
    S:=NS;Why:=NWhy;Desc:='ntfy available; Nostr pending';
   end;
  end;
 end;
 EnterCriticalSection(FLock);
 try FState:=S;FFailure:=Why;if not FLocked and not FFellBack then FDescription:=Desc;
 finally LeaveCriticalSection(FLock);end;
end;
procedure TRendezvousRouter.Execute;
var Why:string;S:TRendezvousPresenceState;Payload:TRoutedPayload;I:Integer;P:TRendezvousPresence;
    CloseDeadline:QWord;
begin
 try
  try
   while not Terminated do begin
    ReceiveFrom(FPrimary,1);ReceiveFrom(FBackup,2);
    AcceptPending;
    if (FRole=rrAssistant) and FPrimaryEnabled and not FFellBack and
       not FAuthenticationStarted and Assigned(FPrimary) then begin
     S:=FPrimary.State(Why);
     if S=rpsWaiting then FallBack(Why)
     else if (FRole=rrAssistant) and (GetTickCount64-FStarted>=FProbeTimeout) then
      FallBack('Nostr peer did not answer within the discovery deadline');
    end;
    if FFellBack and Assigned(FPrimary) and FPrimary.Finished then begin
     FPrimary.WaitFor;FreeAndNil(FPrimary);
    end;
    repeat
     Payload:=Default(TRoutedPayload);
     EnterCriticalSection(FLock);
     try
      if Length(FOutbound)>0 then begin
       Payload:=FOutbound[0];for I:=1 to High(FOutbound) do FOutbound[I-1]:=FOutbound[I];SetLength(FOutbound,Length(FOutbound)-1);
      end;
     finally LeaveCriticalSection(FLock);end;
     if Payload.Payload='' then Break;
     if (Payload.Epoch<>FEpoch) or not FLocked or (Payload.Route<>FSelected) then Continue;
     P:=nil;if Payload.Route=1 then P:=FPrimary else if Payload.Route=2 then P:=FBackup;
     if Assigned(P) then P.SendEnvelope(Payload.Payload);
    until False;
    Snapshot;Sleep(20);
   end;
  except on E:Exception do begin
   EnterCriticalSection(FLock);try FState:=rpsWaiting;FFailure:=E.Message;finally LeaveCriticalSection(FLock);end;
  end;end;
 finally
  { Cancel aborts the public channel workers immediately, before Close can
    publish bye. Only a cancelled password prompt gets a bounded graceful
    retirement. Other shutdown paths retain their immediate cancellation. }
  P:=nil;
  if (FRole=rrAssistant) and (InterlockedCompareExchange(FNotifyPeerOnCancel,0,0)<>0) then begin
   if FSelected=1 then P:=FPrimary else if FSelected=2 then P:=FBackup;
  end;
  if Assigned(P) then begin
   P.Terminate;
   if Assigned(FPrimary) and (FPrimary<>P) then FPrimary.Cancel;
   if Assigned(FBackup) and (FBackup<>P) then FBackup.Cancel;
   CloseDeadline:=GetTickCount64+2500;
   while not P.Finished and (GetTickCount64<CloseDeadline) do Sleep(20);
  end;
  if Assigned(FPrimary) then FPrimary.Cancel;
  if Assigned(FBackup) then FBackup.Cancel;
  if Assigned(FPrimary) then begin FPrimary.WaitFor;FreeAndNil(FPrimary);end;
  if Assigned(FBackup) then begin FBackup.WaitFor;FreeAndNil(FBackup);end;
 end;
end;
end.
