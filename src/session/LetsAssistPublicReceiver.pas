unit LetsAssistPublicReceiver;
{$mode objfpc}{$H+}
interface
uses LetsAssistOverlayPathLog,Classes,SysUtils,SyncObjs,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistPublicRendezvous,LetsAssistRendezvousRouter,LetsAssistAdmissionSession,
  LetsAssistAuthenticationThrottle,LetsAssistOverlaySession,LetsAssistReceiverRendezvous;
type
  TPublicReceiverState=(prsListening,prsPassword,prsCredential,prsJoining,
    prsWaiting,prsActive,prsRefused,prsStopped,prsFailed);
  { Receiver orchestration uses the same router, admission, credential and
    overlay coordinators as Windows. Only transports and runtime paths are
    injected. No UI access and no account token on the assisted machine. }
  TPublicReceiverSession=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FPathLog:TOverlayPathLog;
    FLogLines,FPath,FRoute:string;
    FPathTaken:TDateTime;
    FIdentityLost:Boolean;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FThrottle:TAuthenticationThrottle; // borrowed across attempts
    FPrimary,FBackup:TPublicTransportFactory;
    FRouter:TRendezvousRouter;
    FAdmission:TAdmissionSession;
    FCycle:TReceiverRendezvous;
    FOverlay:TOverlaySession;
    FID,FLocalAddress,FName,FPassword,FRelays,FLibrary,FStatePath,FDetail:string;
    FState:TPublicReceiverState;
    FPort:Word;
    FBusy,FUnderway,FReachable:Boolean;
    FProbeTimeout,FIdleTimeout:Cardinal;
    procedure QueueLog(const Detail:string);
    procedure BeforeOverlayStop;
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
    function TakeLog:string;
    procedure MonitorStatus(out NetBird,Rendezvous:string);
    property IdentityLost:Boolean read FIdentityLost;
  end;
implementation
uses LetsAssistRendezvousFactory,LetsAssistRendezvousPresence,LetsAssistAdmission,
  LetsAssistNetworkCredential,LetsAssistPublicRendezvousCodec,LetsAssistOverlayNetwork,LetsAssistSessionTelemetry;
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
    FCycle:=TReceiverRendezvous.Create(FAdmission,FThrottle,FIdleTimeout);
    FOverlay:=TOverlaySession.Create(nil,@BeforeOverlayStop,NetworkClass);
    FPathLog:=TOverlayPathLog.Create(@QueueLog);
    FState:=prsListening;Start;
  except Terminate;Start;raise;end;
end;
destructor TPublicReceiverSession.Destroy;
begin
  Cancel;WaitFor;FOverlay.Free;FPathLog.Free;FCycle.Free;FAdmission.Free;FWake.Free;
  Forget(FPassword);DoneCriticalSection(FLock);inherited Destroy;
end;
procedure TPublicReceiverSession.QueueLog(const Detail:string);
begin
  EnterCriticalSection(FLock);
  try if Length(FLogLines)<65536 then FLogLines:=FLogLines+Detail+LineEnding;
  finally LeaveCriticalSection(FLock);end;
end;
function TPublicReceiverSession.TakeLog:string;
begin EnterCriticalSection(FLock);try Result:=FLogLines;FLogLines:='';finally LeaveCriticalSection(FLock);end;end;
procedure TPublicReceiverSession.BeforeOverlayStop;
begin if Assigned(FPathLog) then FPathLog.Finish(FOverlay.Network);end;
procedure TPublicReceiverSession.MonitorStatus(out NetBird,Rendezvous:string);
begin
  EnterCriticalSection(FLock);
  try
    Rendezvous:=VideoQualityRendezvousLabel(FRoute);NetBird:='Not used';
    if FPath<>'' then begin
      NetBird:='Unknown';
      if (FPathTaken<>0) and ((Now-FPathTaken)*86400<=10) then NetBird:=FPath;
    end;
  finally LeaveCriticalSection(FLock);end;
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
  { The command lock serializes an incoming attempt with idle suspension. }
  if Terminated or FUnderway then Exit;
  case E.Kind of
    rekSessionRequest:
      if FCycle.Open(FCrypto,UTF8String(FName),E.Binding,FPassword,
        GetTickCount64,Reply)=rrOpened then begin
        FBusy:=FCycle.Busy;FRouter.SendEnvelope(Reply);
        SetState(prsPassword,'Receiver admission opened');
      end;
    rekEnvelope:
      begin
        if IsAdmissionEnvelope(E.Payload) then begin
          if not FCycle.Accept(E.Payload,E.Binding,GetTickCount64,Step,Reply) then Exit;
          if Reply<>'' then FRouter.SendEnvelope(Reply);
          case Step of
            adsGranted:begin
              if FCycle.LocalOffer(FCrypto,FLocalAddress,FPort,Reply) then FRouter.SendEnvelope(Reply);
              FAdmission.ReleaseExchange;
              SetState(prsCredential,'Receiver password verified; awaiting sealed network credential');
            end;
            adsRefused,adsFailed:begin
              FAdmission.ReleaseExchange;
              SetState(prsRefused,'Receiver admission refused');
            end;
          end;
        end else begin
          Credential:=Default(TNetworkCredential);
          try
            if not FCycle.TakeCredential(FCrypto,FID,E.Payload,E.Binding,
              GetTickCount64,Credential) then Exit;
            if not FOverlay.BeginJoin(FLibrary,'LetsAssist-'+FID,Credential.SetupKey,
              Credential.ManagementUrl,'',FStatePath) then
              raise Exception.Create('Receiver private network could not start');
            SetState(prsJoining,'Receiver joining the private network');
          finally Forget(Credential.SetupKey);end;
        end;
      end;
    rekError:if Pos('not this identity',string(E.Payload))>0 then begin
      FIdentityLost:=True;Terminate;
    end;
    rekPeerGone,rekClosed:
      if FCycle.PeerGone then begin
        FBusy:=FCycle.Busy;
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
    Underway,Reachable:Boolean;Paths:string;Taken:TDateTime;
begin
  try
    try
      if Terminated then Exit;
      PrepareState;
      if GetEnvironmentVariable('LETSASSIST_RENDEZVOUS_NOSTR_DISABLED')='1' then
        QueueLog('Diagnostic override: Nostr disabled for this process; using ntfy');
      FRouter:=CreatePublicRendezvous(FCrypto,FSigner,'public://rendezvous',FID,
        rrReceiver,FPrimary,FBackup,FRelays,nil,FProbeTimeout,GetEnvironmentVariable('LETSASSIST_RENDEZVOUS_NOSTR_DISABLED')='1');
      while not Terminated do begin
        EnterCriticalSection(FLock);
        try
          Underway:=FUnderway;
          for I:=1 to 32 do begin
            if not FRouter.NextEvent(E) then Break;
            HandleEvent(E);
          end;
          FRoute:=FRouter.RouteDescription;
          FReachable:=FRouter.State(Why)=rpsAttached;
          Reachable:=FReachable;
        finally LeaveCriticalSection(FLock);end;
        if Underway then begin
          FCycle.MarkUnderway;FPathLog.Sample(FOverlay.Network);
          SetState(prsActive,'Receiver transport session underway');
        end else begin
          if FOverlay.Poll=ovsFailed then
            raise Exception.Create('Receiver private network join failed: '+FOverlay.Network.Failure);
          if (FState=prsJoining) and (FOverlay.Network.State=ovsJoined) then begin
            if not FCycle.OfferOverlay(FCrypto,FOverlay,FRouter.AdmissionBinding,
              FPort,GetTickCount64,Payload) then
              raise Exception.Create('Receiver private-network relay could not start');
            FRouter.SendEnvelope(Payload);
            SetState(prsWaiting,'Receiver private-network relay ready; waiting for QUIC');
          end;
          if FCycle.Expired(GetTickCount64) then begin
            if FState<>prsRefused then SetState(prsFailed,'No support technician connected before the deadline');
            Break;
          end;
          if Reachable and (FState=prsListening) then
            SetState(prsListening,'Receiver public rendezvous reachable ('+FRouter.RouteDescription+')');
        end;
        if Assigned(FOverlay.Network) then begin
          Paths:=FOverlay.Network.PeerPaths(Taken);
          EnterCriticalSection(FLock);
          try FPath:=OverlayPeerConnectionLabel(Paths,'');FPathTaken:=Taken;
          finally LeaveCriticalSection(FLock);end;
        end;
        FWake.WaitFor(20);
      end;
    except on Ex:Exception do SetState(prsFailed,Ex.Message);end;
  finally
    try
      if Assigned(FRouter) then begin FRouter.Cancel;FRouter.WaitFor;FreeAndNil(FRouter);end;
    except on Ex:Exception do begin QueueLog(Ex.Message);SetState(prsFailed,Ex.Message);end;end;
    if Assigned(FOverlay) then begin
      FOverlay.Stop(StopFailure);
      if StopFailure<>'' then SetState(prsFailed,StopFailure);
    end;
    if Assigned(FCycle) then FCycle.Reset;
    try CleanupState;except on Ex:Exception do begin QueueLog(Ex.Message);SetState(prsFailed,Ex.Message);end;end;
    Forget(FPassword);
    EnterCriticalSection(FLock);
    try FReachable:=False;if FState<>prsFailed then FState:=prsStopped;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
