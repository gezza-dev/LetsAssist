unit MacPublicDial;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, SyncObjs, LetsAssistCrypto, LetsAssistRendezvousClient,
  LetsAssistRendezvousRouter, LetsAssistPublicRendezvous, LetsAssistAdmission,
  LetsAssistNetworkCredential;
type
  TMacPublicDialState=(pdsConnecting,pdsAwaitingPassword,pdsAuthenticating,
    pdsGranted,pdsFailed,pdsCancelled);
  { One assistant attempt. Owns all mutable admission state on a worker thread.
    Crypto and signer must outlive the worker. Polling/commands never perform I/O. }
  TMacPublicDial=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FID,FName,FRelays,FDetail,FRoute,FPeerName,FPassword:string;
    FBinding:string;
    FState:TMacPublicDialState;
    FPrimaryFactory,FBackupFactory:TPublicTransportFactory;
    FProbeTimeout,FAnswerTimeout:Cardinal;
    FRouter:TRendezvousRouter;
    FAdmission:TAdmissionExchange;
    FKey:TBytes;
    FCredential:TNetworkCredential;
    FHasCredential,FCredentialQueued,FRendezvousReady:Boolean;
    FInbox:array of UTF8String;
    procedure SetState(Value:TMacPublicDialState;const Detail:string);
    procedure HandleEnvelope(const E:TRendezvousEvent);
    procedure DrainCommands;
  protected
    procedure Execute;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const ID,LocalName:string;PrimaryFactory:TPublicTransportFactory=nil;
      BackupFactory:TPublicTransportFactory=nil;const Relays:string='';
      ProbeTimeout:Cardinal=8000;AnswerTimeout:Cardinal=45000);
    destructor Destroy;override;
    function RendezvousReady:Boolean;
    procedure Cancel;
    function Snapshot(out Detail,Route,PeerName:string):TMacPublicDialState;
    function SupplyPassword(const Password:string):Boolean;
    function SendCredential(const Credential:TNetworkCredential):Boolean;
    function TakePayload(out Payload:UTF8String):Boolean;
  end;
implementation
uses LetsAssistRendezvousPresence, LetsAssistRendezvousIntf, LetsAssistPublicRendezvousCodec, MacHttpTransport;
function NativeTransport:IRendezvousTransport;
begin
  Result:=TMacHttpTransport.Create(ExpandFileName(ExtractFilePath(ParamStr(0))+
    '../Frameworks/libletsassist_http.dylib'),False,16384);
end;
procedure ClearSecret(var S:string);
begin
  UniqueString(S);if Length(S)>0 then FillChar(S[1],Length(S),0);S:='';
end;
constructor TMacPublicDial.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const ID,LocalName:string;PrimaryFactory:TPublicTransportFactory;
  BackupFactory:TPublicTransportFactory;const Relays:string;ProbeTimeout,AnswerTimeout:Cardinal);
var C:Char;
begin
  inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
  try
    FWake:=TEvent.Create(nil,False,False,'');
    if (Crypto=nil) or (Signer=nil) or (Length(ID)<>12) or (AnswerTimeout=0) then
      raise Exception.Create('Invalid public dial configuration');
    for C in ID do if not(C in ['0'..'9']) then raise Exception.Create('Invalid peer ID');
    FCrypto:=Crypto;FSigner:=Signer;FID:=ID;FName:=LocalName;FRelays:=Relays;
    FPrimaryFactory:=PrimaryFactory;FBackupFactory:=BackupFactory;
    if not Assigned(FPrimaryFactory) then FPrimaryFactory:=@NativeTransport;
    if not Assigned(FBackupFactory) then FBackupFactory:=@NativeTransport;
    FProbeTimeout:=ProbeTimeout;FAnswerTimeout:=AnswerTimeout;
    FState:=pdsConnecting;FDetail:='Looking for the remote computer';
    Start;
  except Terminate;Start;raise;end;
end;
destructor TMacPublicDial.Destroy;
begin
  Cancel;WaitFor;FWake.Free;ClearSecret(FPassword);
  ClearSecret(FCredential.SetupKey);DoneCriticalSection(FLock);inherited Destroy;
end;
function TMacPublicDial.RendezvousReady:Boolean;
begin EnterCriticalSection(FLock);try Result:=FRendezvousReady and not (FState in [pdsFailed,pdsCancelled]) and not Terminated and not Finished;finally LeaveCriticalSection(FLock);end;end;
procedure TMacPublicDial.Cancel;
begin Terminate;if Assigned(FWake) then FWake.SetEvent;end;
procedure TMacPublicDial.SetState(Value:TMacPublicDialState;const Detail:string);
begin
  EnterCriticalSection(FLock);
  try FState:=Value;FDetail:=Detail;finally LeaveCriticalSection(FLock);end;
end;
function TMacPublicDial.Snapshot(out Detail,Route,PeerName:string):TMacPublicDialState;
begin
  EnterCriticalSection(FLock);
  try Result:=FState;Detail:=FDetail;Route:=FRoute;PeerName:=FPeerName;
  finally LeaveCriticalSection(FLock);end;
end;
function TMacPublicDial.SupplyPassword(const Password:string):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=not Terminated and (FState=pdsAwaitingPassword) and (Password<>'') and
      (Length(Password)<=128) and (FPassword='');
    if Result then begin FPassword:=Password;FState:=pdsAuthenticating;FDetail:='Checking password';FWake.SetEvent;end;
  finally LeaveCriticalSection(FLock);end;
end;
function TMacPublicDial.SendCredential(const Credential:TNetworkCredential):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=not Terminated and (FState=pdsGranted) and not FCredentialQueued and
      (Credential.SetupKey<>'') and (Length(Credential.SetupKey)<=4096) and
      (Length(Credential.ManagementUrl)<=2048);
    if Result then begin FCredential:=Credential;FHasCredential:=True;FCredentialQueued:=True;FWake.SetEvent;end;
  finally LeaveCriticalSection(FLock);end;
end;
function TMacPublicDial.TakePayload(out Payload:UTF8String):Boolean;
var I:Integer;
begin
  Payload:='';EnterCriticalSection(FLock);
  try
    Result:=not Terminated and (FState=pdsGranted) and (Length(FInbox)>0);
    if Result then begin Payload:=FInbox[0];for I:=1 to High(FInbox) do FInbox[I-1]:=FInbox[I];SetLength(FInbox,Length(FInbox)-1);end;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TMacPublicDial.DrainCommands;
var Password:string;Credential:TNetworkCredential;HasCredential:Boolean;Reply:UTF8String;
begin
  EnterCriticalSection(FLock);
  try Password:=FPassword;FPassword:='';Credential:=FCredential;
    HasCredential:=FHasCredential;FHasCredential:=False;FCredential:=Default(TNetworkCredential);
  finally LeaveCriticalSection(FLock);end;
  try
    if Password<>'' then begin
      if not FAdmission.SupplyPassword(Password,Reply) then
        SetState(pdsAwaitingPassword,'Invalid password format')
      else FRouter.SendEnvelope(Reply);
    end;
    if HasCredential then begin
      if FAdmission.Step<>adsGranted then raise Exception.Create('Admission is not complete');
      FRouter.SendEnvelope(SealNetworkCredential(FCrypto,FKey,FID,Credential));
    end;
  finally ClearSecret(Password);ClearSecret(Credential.SetupKey);end;
end;
procedure TMacPublicDial.HandleEnvelope(const E:TRendezvousEvent);
var Reply,Plain:UTF8String;Step:TAdmissionStep;
begin
  if E.Binding='' then raise Exception.Create('Missing authenticated rendezvous binding');
  if FBinding='' then FBinding:=E.Binding
  else if FBinding<>E.Binding then raise Exception.Create('Rendezvous route changed during authentication');
  if IsAdmissionEnvelope(E.Payload) then begin
    if FAdmission.Step=adsGranted then Exit;
    FAdmission.BindTransport(FBinding);Step:=FAdmission.Accept(E.Payload,Reply);
    if Reply<>'' then FRouter.SendEnvelope(Reply);
    case Step of
      adsAwaitingPassword:begin
        EnterCriticalSection(FLock);try FPeerName:=string(FAdmission.PeerName);finally LeaveCriticalSection(FLock);end;
        SetState(pdsAwaitingPassword,'Enter the remote password');
      end;
      adsGranted:begin FKey:=FAdmission.SessionKey;SetState(pdsGranted,'Password verified');end;
      adsFailed,adsRefused:raise Exception.Create('Password authentication failed');
    end;
  end else if Copy(E.Payload,1,7)='sealed ' then begin
    if FAdmission.Step<>adsGranted then Exit;
    // Malformed/authentication-failed payloads do not become usable endpoints.
    try Plain:=OpenPublicPayload(FCrypto,FKey,E.Payload);except Exit;end;
    if (Copy(Plain,1,8)<>'address ') and (Copy(Plain,1,8)<>'overlay ') then Exit;
    EnterCriticalSection(FLock);
    try
      if Length(FInbox)>=8 then raise Exception.Create('Too many rendezvous endpoints');
      SetLength(FInbox,Length(FInbox)+1);FInbox[High(FInbox)]:=Plain;
    finally LeaveCriticalSection(FLock);end;
  end;
  // Plaintext endpoints and unsolicited credentials are never accepted.
end;
procedure TMacPublicDial.Execute;
var Primary,Backup:IRendezvousTransport;E:TRendezvousEvent;Deadline,AuthDeadline:QWord;
    State:TMacPublicDialState;Detail,Route,Peer:string;I:Integer;
begin
  try
    try
      if Terminated then Exit;
      FAdmission:=TAdmissionExchange.Create(FCrypto,adAssistant,UTF8String(FName));
      Primary:=TPublicRendezvousTransport.Create(FCrypto,FSigner,pbNostr,rrAssistant,FID,FPrimaryFactory,nil,FRelays);
      Backup:=TPublicRendezvousTransport.Create(FCrypto,FSigner,pbNtfy,rrAssistant,FID,FBackupFactory);
      FRouter:=TRendezvousRouter.Create('public://rendezvous',FID,rrAssistant,'',Primary,Backup,FSigner,FProbeTimeout);
      Deadline:=GetTickCount64+FAnswerTimeout;AuthDeadline:=0;
      while not Terminated do begin
        DrainCommands;
        for I:=1 to 32 do begin
          if not FRouter.NextEvent(E) then Break;
          case E.Kind of
            rekEnvelope:HandleEnvelope(E);
            rekPeerGone,rekClosed:raise Exception.Create('Remote peer disconnected');
            rekError:raise Exception.Create('Rendezvous refused the connection');
          end;
        end;
        EnterCriticalSection(FLock);try FRoute:=FRouter.RouteDescription;FRendezvousReady:=FRouter.State(Detail)=rpsAttached;finally LeaveCriticalSection(FLock);end;
        State:=Snapshot(Detail,Route,Peer);
        if (State=pdsConnecting) and (GetTickCount64>=Deadline) then raise Exception.Create('No computer answered for this ID');
        if State=pdsAuthenticating then begin
          if AuthDeadline=0 then AuthDeadline:=GetTickCount64+30000;
          if GetTickCount64>=AuthDeadline then raise Exception.Create('Password authentication timed out');
        end else AuthDeadline:=0;
        FWake.WaitFor(10);
      end;
    except on Ex:Exception do SetState(pdsFailed,Ex.Message);end;
  finally
    if Assigned(FRouter) then begin FRouter.Cancel;FRouter.WaitFor;FreeAndNil(FRouter);end;
    FreeAndNil(FAdmission);SecureClearBytes(FKey);
    EnterCriticalSection(FLock);
    try
      FRendezvousReady:=False;
      ClearSecret(FPassword);ClearSecret(FCredential.SetupKey);SetLength(FInbox,0);
      if Terminated then begin FState:=pdsCancelled;FDetail:='Connection cancelled';end;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
