unit LetsAssistInternetSession;
{$mode objfpc}{$H+}
interface
uses LetsAssistOverlayPathLog,Classes,SysUtils,SyncObjs,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,LetsAssistHttpIntf,LetsAssistPublicDial,LetsAssistPublicRendezvous,
  LetsAssistInternetBootstrap,LetsAssistNetworkCredential,
  LetsAssistNetBirdTasks,LetsAssistOverlayNetwork,LetsAssistOverlaySession;
type
  TInternetConfig=LetsAssistInternetBootstrap.TInternetConfig;
  TInternetState=(misLookingUp,misPassword,misAuthenticating,misPreparing,
    misPreparingProxy,misReady,misStopping,misStopped,misFailed);
  TInternetSession=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FPathLog:TOverlayPathLog;
    FLogLines:string;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FLibrary,FName,FID,FLocalID,FDetail,FPassword,FPath,FNotice,FRelays,FRoute:string;
    FPathTaken:TDateTime;
    FCleanupFailure:string;
    FState:TInternetState;
    FPort:Word;
    FDialHost:string;
    FUsesOverlay:Boolean;
    FPublic:TPublicDialSession;
    FTransport:IRendezvousTransport;
    FSessionActive:Boolean;
    FOverlaySession:TOverlaySession;
    FConfig:TInternetConfig;
    FPrimary,FBackup:TPublicTransportFactory;
    FNetworkClass:TOverlayNetworkClass;
    FBootstrap:TInternetBootstrap;
    procedure QueueLog(const Detail:string);
    procedure BeforeOverlayStop;
    function SendCredential(const Credential:TNetworkCredential):Boolean;
    function JoinNetwork(const Key,Management:string;Persistent:Boolean):Boolean;
    procedure WithdrawOverlayKeys;
    procedure SetState(State:TInternetState;const Detail:string);
  protected
    procedure LoadConfiguration(out Config:TInternetConfig);virtual;abstract;
    function CreateHTTP(Cleanup:Boolean):IRendezvousTransport;virtual;abstract;
    function PrepareState(Persistent:Boolean;out ConfigPath:string):string;virtual;abstract;
    procedure CleanupState;virtual;abstract;
    procedure Execute;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const LibraryPath,ID,LocalID,LocalName,Relays:string;
      Primary,Backup:TPublicTransportFactory;NetworkClass:TOverlayNetworkClass=nil);
    destructor Destroy;override;
    function RendezvousReady:Boolean;
    function TakeNotice:string;
    function TakeLog:string;
    function TakeCleanupFailure:string;
    procedure Cancel(const Failure:string='');
    function SupplyPassword(const Password:string):Boolean;
    procedure MarkSessionActive;
    procedure MonitorStatus(out NetBird,Rendezvous:string);
    function Snapshot(out Detail,Path:string;out Port:Word):TInternetState;
    function ConnectionTarget(out Host:string;out Port:Word;out UsesOverlay:Boolean):Boolean;
  end;
implementation
uses LetsAssistSessionTelemetry,LetsAssistProxy,LetsAssistOverlayEndpoint;
constructor TInternetSession.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const LibraryPath,ID,LocalID,LocalName,Relays:string;Primary,Backup:TPublicTransportFactory;NetworkClass:TOverlayNetworkClass);
begin
  inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
  FCrypto:=Crypto;FSigner:=Signer;FLibrary:=LibraryPath;FID:=ID;FLocalID:=LocalID;FName:=LocalName;FRelays:=Relays;
  FPrimary:=Primary;FBackup:=Backup;FNetworkClass:=NetworkClass;
  try FWake:=TEvent.Create(nil,False,False,'');FDetail:='Looking up ID over the Internet';Start;
  except Terminate;Start;raise;end;
end;
destructor TInternetSession.Destroy;
begin Cancel;WaitFor;FWake.Free;SecureClearString(FPassword);DoneCriticalSection(FLock);inherited Destroy;end;
function TInternetSession.RendezvousReady:Boolean;
begin
  EnterCriticalSection(FLock);
  try Result:=Assigned(FPublic) and FPublic.RendezvousReady and not Terminated;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TInternetSession.QueueLog(const Detail:string);
begin
  EnterCriticalSection(FLock);
  try if Length(FLogLines)<65536 then FLogLines:=FLogLines+Detail+LineEnding;
  finally LeaveCriticalSection(FLock);end;
end;
function TInternetSession.TakeLog:string;
begin EnterCriticalSection(FLock);try Result:=FLogLines;FLogLines:='';finally LeaveCriticalSection(FLock);end;end;
procedure TInternetSession.BeforeOverlayStop;
begin if Assigned(FPathLog) then FPathLog.Finish(FOverlaySession.Network);end;
function TInternetSession.TakeNotice:string;
begin
  EnterCriticalSection(FLock);
  try Result:=FNotice;FNotice:='';finally LeaveCriticalSection(FLock);end;
end;
function TInternetSession.TakeCleanupFailure:string;
begin
  EnterCriticalSection(FLock);
  try Result:=FCleanupFailure;FCleanupFailure:='';finally LeaveCriticalSection(FLock);end;
end;
procedure TInternetSession.Cancel(const Failure:string);
begin
  EnterCriticalSection(FLock);
  try
    { Retain a failed initial transport handshake through asynchronous cleanup.
      User cancellation and the end of an established session keep their flow. }
    if not Terminated and not FSessionActive and (FState<>misFailed) and (Failure<>'') then begin
      FState:=misFailed;FDetail:=Failure;
    end;
    Terminate;
    if Assigned(FPublic) then FPublic.Cancel;
    if Assigned(FTransport) then FTransport.Cancel;
    if not Finished and (FState<>misFailed) then begin FState:=misStopping;FDetail:='Closing the private network...';end;
    if Assigned(FWake) then FWake.SetEvent;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TInternetSession.SetState(State:TInternetState;const Detail:string);
begin
  EnterCriticalSection(FLock);
  try
    if Terminated and not (State in [misStopping,misStopped,misFailed]) then Exit;
    { Teardown must not replace the initiating failure (e.g. QUIC timeout)
      with a secondary key-withdrawal error. Still retain the latter for logs. }
    if FState=misFailed then begin
      if (State=misFailed) and (Detail<>'') and (Detail<>FDetail) then
        FCleanupFailure:=Trim(FCleanupFailure+' '+Detail);
      Exit;
    end;
    FState:=State;FDetail:=Detail;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TInternetSession.MonitorStatus(out NetBird,Rendezvous:string);
begin
  EnterCriticalSection(FLock);
  try
    Rendezvous:=VideoQualityRendezvousLabel(FRoute);
    if (FState=misReady) and not FUsesOverlay then NetBird:='Not used' else NetBird:='Unknown';
    if FUsesOverlay and (FPathTaken<>0) and ((Now-FPathTaken)*86400<=10) then NetBird:=FPath;
  finally LeaveCriticalSection(FLock);end;
end;
function TInternetSession.Snapshot(out Detail,Path:string;out Port:Word):TInternetState;
begin EnterCriticalSection(FLock);try Result:=FState;Detail:=FDetail;Path:=FPath;Port:=FPort;finally LeaveCriticalSection(FLock);end;end;
function TInternetSession.ConnectionTarget(out Host:string;out Port:Word;out UsesOverlay:Boolean):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=(FState=misReady) and not Terminated;
    Host:='';Port:=0;UsesOverlay:=False;
    if Result then begin Host:=FDialHost;Port:=FPort;UsesOverlay:=FUsesOverlay;end;
  finally LeaveCriticalSection(FLock);end;
end;
function TInternetSession.SupplyPassword(const Password:string):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=not Terminated and (FState=misPassword) and (FPassword='') and (Password<>'');
    if Result then begin FPassword:=Password;FState:=misAuthenticating;FDetail:='Checking the remote password';FWake.SetEvent;end;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TInternetSession.MarkSessionActive;
begin EnterCriticalSection(FLock);try FSessionActive:=True;finally LeaveCriticalSection(FLock);end;end;
procedure TInternetSession.WithdrawOverlayKeys;
var CleanupTransport:IRendezvousTransport;CleanupHTTP:IHttpClient;Detail:string;
begin
  { Cancel may have interrupted the admission HTTP transport. Cleanup uses
    an independent native client; its ordering belongs to the shared owner. }
  CleanupTransport:=CreateHTTP(True);
  Supports(CleanupTransport,IHttpClient,CleanupHTTP);
  if not DisposeOfSessionKeys(CleanupHTTP,FConfig.ManagementURL,FConfig.Secret,
    FOverlaySession.Keys,Detail) then
    raise Exception.Create('Session closed; temporary key cleanup failed. Keys have a limited lifetime.');
end;
function TInternetSession.SendCredential(const Credential:TNetworkCredential):Boolean;
begin Result:=not Terminated and Assigned(FPublic) and FPublic.SendCredential(Credential);end;
function TInternetSession.JoinNetwork(const Key,Management:string;Persistent:Boolean):Boolean;
var StatePath,ConfigPath:string;
begin
  Result:=False;if Terminated then Exit;
  StatePath:=PrepareState(Persistent,ConfigPath);
  Result:=FOverlaySession.BeginJoin(FLibrary,'LetsAssist-'+FLocalID,Key,Management,ConfigPath,StatePath);
end;
procedure TInternetSession.Execute;
var HTTP:IHttpClient;MintState:TNetBirdTaskState;
    PublicState:TPublicDialState;Detail,Route,Peer,Password:string;
    Failure,Notice,StopFailure:string;
    Host,Phase,Path:string;Port:Word;LocalPort:Integer;
    Payload:UTF8String;Prepared,Ready,Active:Boolean;Taken:TDateTime;
    PathAction:TAssistantPathAction;Description:string;Preparation:TInternetPreparation;
  procedure CheckContinue;
  begin if Terminated then raise Exception.Create('Connection cancelled');end;
  procedure Require(Value:Boolean);
  begin CheckContinue;if not Value then raise Exception.Create(Phase);end;
  procedure ReadyToConnect(const DialHost:string;DialPort:Word;Overlay:Boolean);
  begin
    CheckContinue;
    EnterCriticalSection(FLock);
    try FDialHost:=DialHost;FPort:=DialPort;FUsesOverlay:=Overlay;
    finally LeaveCriticalSection(FLock);end;
    FOverlaySession.DialStarted;Ready:=True;
    if Overlay then SetState(misReady,'Connecting through the private network')
    else SetState(misReady,'Connecting over the local network instead');
  end;
  procedure Fallback(const Reason:string);
  var LocalHost:string;TargetPort:Word;
  begin
    case FOverlaySession.SelectFallback(ProxyConfigured,LocalHost,TargetPort) of
      fdProxyBlocked:raise Exception.Create('Proxy connection failed: '+Reason);
      fdReady:ReadyToConnect(LocalHost,TargetPort,False);
      fdUnavailable:if (FOverlaySession.DeadlineTick<>0) and
        (GetTickCount64>=FOverlaySession.DeadlineTick) then raise Exception.Create(Reason);
    end;
  end;
  procedure DetachPublic;
  var P:TPublicDialSession;
  begin
    EnterCriticalSection(FLock);try P:=FPublic;FPublic:=nil;finally LeaveCriticalSection(FLock);end;
    P.Free;
  end;
begin
  FConfig:=Default(TInternetConfig);
  Prepared:=False;Ready:=False;Host:='';Phase:='Cannot prepare the Internet connection';
  try
    try
      FOverlaySession:=TOverlaySession.Create(@WithdrawOverlayKeys,@BeforeOverlayStop,FNetworkClass);
      FPathLog:=TOverlayPathLog.Create(@QueueLog);
      FBootstrap:=TInternetBootstrap.Create(FOverlaySession,@SendCredential,@JoinNetwork);
      CheckContinue;
      LoadConfiguration(FConfig);CheckContinue;
      EnterCriticalSection(FLock);
      try
        FPublic:=TPublicDialSession.Create(FCrypto,FSigner,FID,FName,FPrimary,FBackup,FRelays);

      finally LeaveCriticalSection(FLock);end;
      while not Terminated do begin
        EnterCriticalSection(FLock);try Password:=FPassword;FPassword:='';Active:=FSessionActive;finally LeaveCriticalSection(FLock);end;
        if Active then FPathLog.Sample(FOverlaySession.Network);
        if Active and Assigned(FPublic) then DetachPublic;
        if Assigned(FPublic) then begin
        if Password<>'' then begin
          try Require(FPublic.SupplyPassword(Password));finally SecureClearString(Password);end;
        end;
        PublicState:=FPublic.Snapshot(Detail,Route,Peer);
        EnterCriticalSection(FLock);try FRoute:=Route;finally LeaveCriticalSection(FLock);end;
        if PublicState=pdsFailed then raise Exception.Create(Detail);
        if PublicState=pdsCancelled then begin CheckContinue;raise Exception.Create('Rendezvous cancelled');end;
        case PublicState of
          pdsConnecting:SetState(misLookingUp,'Looking up ID over the Internet');
          pdsAwaitingPassword:SetState(misPassword,'Enter the password shown on the remote computer');
          pdsAuthenticating:SetState(misAuthenticating,'Checking the remote password');
          pdsGranted:if not Prepared then begin
            try
              if FConfig.Kind=icToken then begin
                EnterCriticalSection(FLock);
                try FTransport:=CreateHTTP(False);finally LeaveCriticalSection(FLock);end;
                if not Supports(FTransport,IHttpClient,HTTP) then
                  raise Exception.Create('Internet HTTP transport is unavailable');
              end;
              Preparation:=FBootstrap.BeginSelected(HTTP,FConfig,
                'LetsAssist '+FormatDateTime('yyyy-mm-dd hh:nn',Now),Failure);
            except on E:Exception do begin
              Preparation:=ipFailed;Failure:=E.Message;FOverlaySession.Expected:=False;
            end;end;
            if FConfig.Kind<>icToken then SecureClearString(FConfig.Secret);
            Prepared:=True;FOverlaySession.HoldAddress('',0,GetTickCount64);
            SetState(misPreparing,'Joining the private network');
            if Preparation=ipFailed then SetState(misPreparing,Failure);
          end;
        end;
        while FPublic.TakePayload(Payload) do begin
          if Ready then Continue;
          if ParseOverlayEndpoint(Payload,Peer,Port) then begin
            if (Host<>'') and (Host<>Peer) then raise Exception.Create('Remote overlay address changed unexpectedly');
            Host:=Peer;FOverlaySession.PeerAddress:=Peer;FOverlaySession.PeerPort:=Port;
          end;
          if ParseLocalEndpoint(Payload,Peer,Port) then
            FOverlaySession.OfferLocalAddress(Peer,Port,GetTickCount64);
        end;
        end;
        if Assigned(FOverlaySession.Mint) then begin
          MintState:=FBootstrap.Collect(Failure,Notice);
          if MintState=ntFailed then begin
            FOverlaySession.Expected:=False;
            if not Ready then SetState(misPreparing,Failure);
          end;
          if MintState=ntDone then begin
            EnterCriticalSection(FLock);try FNotice:=Notice;finally LeaveCriticalSection(FLock);end;
            Prepared:=True;
            SetState(misPreparing,'Joining the private network');
          end;
        end;
        if Prepared then begin
          FOverlaySession.Poll;
          if not Ready then begin
            PathAction:=FOverlaySession.PrepareAssistant(GetTickCount64,Now,
              ProxyConfigured,LocalPort,Description,Failure);
            case PathAction of
              apaProxyWait:SetState(misPreparingProxy,'Proxy peer preparation: '+Description);
              apaProxyFailed:raise Exception.Create(Failure);
              apaRelayFailed:Fallback('the relay would not start: '+Failure);
              apaUnavailable:Fallback('this machine has no private network to meet on');
              apaTimeout:Fallback('the private network did not come up in time');
              apaReady:ReadyToConnect('127.0.0.1',LocalPort,True);
            end;
          end;
          Path:='';Taken:=0;
          if Assigned(FOverlaySession.Network) then Path:=FOverlaySession.Network.PeerPaths(Taken);
          EnterCriticalSection(FLock);try FPath:=OverlayPeerConnectionLabel(Path,Host);FPathTaken:=Taken;finally LeaveCriticalSection(FLock);end;
        end;
        FWake.WaitFor(20);
      end;
    except on E:Exception do if not Terminated then SetState(misFailed,E.Message);end;
  finally
    // All potentially slow teardown stays on this worker, including after Cancel.
    try DetachPublic;except on E:Exception do SetState(misFailed,E.Message);end;

    if Assigned(FOverlaySession) then FOverlaySession.Stop(StopFailure);
    if StopFailure<>'' then SetState(misFailed,StopFailure);
    FreeAndNil(FBootstrap);FreeAndNil(FOverlaySession);FreeAndNil(FPathLog);
    SecureClearString(FConfig.Secret);
    SecureClearString(Password);
    try CleanupState;except on E:Exception do SetState(misFailed,E.Message);end;
    EnterCriticalSection(FLock);
    try SecureClearString(FPassword);FTransport:=nil;
      if FState<>misFailed then begin FState:=misStopped;FDetail:='Internet session stopped';end;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
