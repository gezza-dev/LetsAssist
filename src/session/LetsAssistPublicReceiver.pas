unit LetsAssistPublicReceiver;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,SyncObjs,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistPublicRendezvous,LetsAssistRendezvousRouter,LetsAssistAdmissionSession,
  LetsAssistAuthenticationThrottle,LetsAssistOverlaySession;
type
  TPublicReceiverState=(prsListening,prsPassword,prsCredential,prsJoining,
    prsWaiting,prsActive,prsRefused,prsStopped,prsFailed);
  { Receiver orchestration uses the same router, admission, credential and
    overlay coordinators as Windows. Only transports and runtime paths are
    injected. No UI access and no account token on the assisted machine. }
  TPublicReceiverSession=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FThrottle:TAuthenticationThrottle; // borrowed across attempts
    FPrimary,FBackup:TPublicTransportFactory;
    FRouter:TRendezvousRouter;
    FAdmission:TAdmissionSession;
    FOverlay:TOverlaySession;
    FID,FLocalAddress,FName,FPassword,FRelays,FLibrary,FStatePath,FBinding,FDetail:string;
    FState:TPublicReceiverState;
    FPort:Word;
    FBusy,FUnderway,FReachable,FAuthenticationStarted:Boolean;
    FDeadline:QWord;
    FProbeTimeout,FIdleTimeout:Cardinal;
    procedure SetState(Value:TPublicReceiverState;const Detail:string);
    procedure HandleEvent(const E:TRendezvousEvent);
  protected
    procedure PrepareState;virtual;
    procedure CleanupState;virtual;
    procedure Execute;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      Throttle:TAuthenticationThrottle;const ID,LocalAddress,LocalName,Password,Relays,
      LibraryPath,StatePath:string;ListenPort:Word;
      Primary,Backup:TPublicTransportFactory;
      NetworkClass:TOverlayNetworkClass=nil;ProbeTimeout:Cardinal=8000;
      IdleTimeout:Cardinal=OVERLAY_IDLE_TIMEOUT_MS);
    destructor Destroy;override;
    procedure Cancel;
    function TryCancelIdle:Boolean;
    procedure MarkSessionUnderway;
    function Busy:Boolean;
    function RendezvousReady:Boolean;
    function Snapshot(out Detail:string):TPublicReceiverState;
  end;
implementation
uses LetsAssistRendezvousFactory,LetsAssistRendezvousPresence,LetsAssistAdmission,
  LetsAssistNetworkCredential,LetsAssistPublicRendezvousCodec,LetsAssistOverlayNetwork;
procedure Forget(var S:string);
begin UniqueString(S);if S<>'' then FillChar(S[1],Length(S),0);S:='';end;
constructor TPublicReceiverSession.Create(Crypto:TOpaqueCryptoLibrary;
  Signer:IRendezvousSigner;Throttle:TAuthenticationThrottle;const ID,LocalAddress,LocalName,
  Password,Relays,LibraryPath,StatePath:string;ListenPort:Word;
  Primary,Backup:TPublicTransportFactory;NetworkClass:TOverlayNetworkClass;
  ProbeTimeout,IdleTimeout:Cardinal);
begin
  inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
  try
    FWake:=TEvent.Create(nil,False,False,'');
    if (Crypto=nil) or (Signer=nil) or (Throttle=nil) or (Password='') or
      (ListenPort=0) or not Assigned(Primary) or not Assigned(Backup) then
      raise Exception.Create('Invalid public receiver configuration');
    FCrypto:=Crypto;FSigner:=Signer;FThrottle:=Throttle;FID:=ID;FLocalAddress:=LocalAddress;FName:=LocalName;
    FPassword:=Password;FRelays:=Relays;FLibrary:=LibraryPath;FStatePath:=StatePath;
    FPort:=ListenPort;FPrimary:=Primary;FBackup:=Backup;FProbeTimeout:=ProbeTimeout;
    FIdleTimeout:=IdleTimeout;
    FAdmission:=TAdmissionSession.Create;
    FOverlay:=TOverlaySession.Create(nil,nil,NetworkClass);
    FState:=prsListening;Start;
  except Terminate;Start;raise;end;
end;
destructor TPublicReceiverSession.Destroy;
begin
  Cancel;WaitFor;FOverlay.Free;FAdmission.Free;FWake.Free;
  Forget(FPassword);DoneCriticalSection(FLock);inherited Destroy;
end;
procedure TPublicReceiverSession.Cancel;
begin
  EnterCriticalSection(FLock);
  try Terminate;if Assigned(FWake) then FWake.SetEvent;
  finally LeaveCriticalSection(FLock);end;
end;
function TPublicReceiverSession.TryCancelIdle:Boolean;
begin
  EnterCriticalSection(FLock);
  try Result:=not FBusy and not FUnderway;
    if Result then begin Terminate;FWake.SetEvent;end;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TPublicReceiverSession.MarkSessionUnderway;
begin
  EnterCriticalSection(FLock);
  try FUnderway:=True;FBusy:=True;FWake.SetEvent;
  finally LeaveCriticalSection(FLock);end;
end;
function TPublicReceiverSession.Busy:Boolean;
begin
  EnterCriticalSection(FLock);
  try Result:=FBusy or FUnderway or Terminated;
  finally LeaveCriticalSection(FLock);end;
end;
function TPublicReceiverSession.RendezvousReady:Boolean;
begin
  EnterCriticalSection(FLock);
  try Result:=FReachable and not Terminated and not Finished;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TPublicReceiverSession.SetState(Value:TPublicReceiverState;const Detail:string);
begin
  EnterCriticalSection(FLock);
  try FState:=Value;FDetail:=Detail;
  finally LeaveCriticalSection(FLock);end;
end;
function TPublicReceiverSession.Snapshot(out Detail:string):TPublicReceiverState;
begin
  EnterCriticalSection(FLock);
  try Result:=FState;Detail:=FDetail;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TPublicReceiverSession.HandleEvent(const E:TRendezvousEvent);
var Reply:UTF8String;Step:TAdmissionStep;Credential:TNetworkCredential;
begin
  { Called under the command lock. Starting admission and suspending an idle
    receiver for an outgoing connection/settings change are mutually exclusive. }
  if Terminated or FUnderway then Exit;
  case E.Kind of
    rekSessionRequest:
      begin
        if FBusy and ((FState<>prsPassword) or FAuthenticationStarted or
          (E.Binding=FBinding)) then Exit;
        { Router may switch from an unanswered Nostr offer to ntfy. Until an
          authentication request arrives, start a fresh exchange on that route. }
        FAuthenticationStarted:=False;
        if not FThrottle.CanAttempt(GetTickCount64) then Exit;
        FBinding:=E.Binding;
        if FBinding='' then Exit;
        if not FAdmission.OpenReceiver(FCrypto,UTF8String(FName),FBinding,FPassword,Reply) then Exit;
        FBusy:=True;FDeadline:=0;
        FRouter.SendEnvelope(Reply);
        SetState(prsPassword,'Receiver admission opened');
      end;
    rekEnvelope:
      begin
        if not FBusy or (E.Binding<>FBinding) then Exit;
        if IsAdmissionEnvelope(E.Payload) and Assigned(FAdmission.Exchange) then begin
          FAuthenticationStarted:=True;
          Step:=FAdmission.Accept(E.Payload,E.Binding,Reply);
          if Reply<>'' then FRouter.SendEnvelope(Reply);
          case Step of
            adsGranted:begin
              FThrottle.RecordSuccess;FAdmission.ReleaseExchange;
              { Windows holds this authenticated LAN offer while provisioning
                NetBird. It is also the signal that starts its overlay wait. }
              if FLocalAddress<>'' then FRouter.SendEnvelope(SealPublicPayload(
                FCrypto,FAdmission.SessionKey,UTF8String('address '+FLocalAddress+
                ' '+IntToStr(FPort))));
              FDeadline:=GetTickCount64+FIdleTimeout;
              SetState(prsCredential,'Receiver password verified; awaiting sealed network credential');
            end;
            adsRefused,adsFailed:begin
              FThrottle.RecordFailure(GetTickCount64);FAdmission.Reset;
              { Give the router time to send its final refusal before retirement. }
              FDeadline:=GetTickCount64+1000;
              SetState(prsRefused,'Receiver admission refused');
            end;
          end;
        end else if IsNetworkCredentialEnvelope(E.Payload) and
          (FState=prsCredential) and (Length(FAdmission.SessionKey)>0) then begin
          Credential:=Default(TNetworkCredential);
          try
            try Credential:=OpenNetworkCredential(FCrypto,FAdmission.SessionKey,FID,E.Payload);
            except on ENetworkCredential do Exit;end;
            if not FOverlay.BeginJoin(FLibrary,'LetsAssist-'+FID,Credential.SetupKey,
              Credential.ManagementUrl,'',FStatePath) then
              raise Exception.Create('Receiver private network could not start');
            FDeadline:=GetTickCount64+FIdleTimeout;
            SetState(prsJoining,'Receiver joining the private network');
          finally Forget(Credential.SetupKey);end;
        end;
      end;
    rekPeerGone,rekClosed:
      { Once credentials were received, QUIC may already be in flight. The
        assistant detaches public signalling after authentication on QUIC. }
      if FState in [prsPassword,prsCredential,prsRefused] then begin
        FAdmission.Reset;FBusy:=False;FDeadline:=0;FBinding:='';
        SetState(prsListening,'Receiver waiting for a support technician');
      end;
  end;
end;
procedure TPublicReceiverSession.PrepareState;
begin end;
procedure TPublicReceiverSession.CleanupState;
begin end;
procedure TPublicReceiverSession.Execute;
var E:TRendezvousEvent;Why,StopFailure:string;Payload:UTF8String;I:Integer;
    Underway,Reachable:Boolean;
begin
  try
    try
      if Terminated then Exit;
      PrepareState;
      FRouter:=CreatePublicRendezvous(FCrypto,FSigner,'public://rendezvous',FID,
        rrReceiver,FPrimary,FBackup,FRelays,nil,FProbeTimeout);
      while not Terminated do begin
        EnterCriticalSection(FLock);
        try
          Underway:=FUnderway;
          for I:=1 to 32 do begin
            if not FRouter.NextEvent(E) then Break;
            HandleEvent(E);
          end;
          FReachable:=FRouter.State(Why)=rpsAttached;
          Reachable:=FReachable;
        finally LeaveCriticalSection(FLock);end;
        if Underway then begin
          FDeadline:=0;
          SetState(prsActive,'Receiver transport session underway');
        end else begin
          if FOverlay.Poll=ovsFailed then
            raise Exception.Create('Receiver private network join failed: '+FOverlay.Network.Failure);
          if (FState=prsJoining) and (FOverlay.Network.State=ovsJoined) then begin
            if FRouter.AdmissionBinding<>FBinding then
              raise Exception.Create('Receiver rendezvous attempt changed before the overlay offer');
            if not FOverlay.PrepareReceiver(FPort,Payload) then
              raise Exception.Create('Receiver private-network relay could not start');
            FRouter.SendEnvelope(SealPublicPayload(FCrypto,FAdmission.SessionKey,Payload));
            FDeadline:=GetTickCount64+FIdleTimeout;
            SetState(prsWaiting,'Receiver private-network relay ready; waiting for QUIC');
          end;
          if OverlayHasBeenIdleTooLong(FDeadline,GetTickCount64,False) then begin
            if FState<>prsRefused then SetState(prsFailed,'No support technician connected before the deadline');
            Break;
          end;
          if Reachable and (FState=prsListening) then
            SetState(prsListening,'Receiver public rendezvous reachable ('+FRouter.RouteDescription+')');
        end;
        FWake.WaitFor(20);
      end;
    except on Ex:Exception do SetState(prsFailed,Ex.Message);end;
  finally
    if Assigned(FRouter) then begin FRouter.Cancel;FRouter.WaitFor;FreeAndNil(FRouter);end;
    if Assigned(FOverlay) then begin
      FOverlay.Stop(StopFailure);
      if StopFailure<>'' then SetState(prsFailed,StopFailure);
    end;
    if Assigned(FAdmission) then FAdmission.Reset;
    CleanupState;
    Forget(FPassword);
    EnterCriticalSection(FLock);
    try FReachable:=False;if FState<>prsFailed then FState:=prsStopped;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
