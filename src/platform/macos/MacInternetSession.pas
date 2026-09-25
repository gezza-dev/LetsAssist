unit MacInternetSession;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,SyncObjs,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,LetsAssistHttpIntf,MacPublicDial,MacNetBirdSettings,
  LetsAssistNetBirdTasks,LetsAssistOverlayNetwork,LetsAssistOverlaySession;
type
  TMacInternetState=(misLookingUp,misPassword,misAuthenticating,misPreparing,
    misPreparingProxy,misReady,misStopping,misStopped,misFailed);
  TMacInternetSession=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FRuntime,FID,FLocalID,FDetail,FPassword,FPath,FNotice,FRelays:string;
    FState:TMacInternetState;
    FPort:Word;
    FPublic:TMacPublicDial;
    FTransport:IRendezvousTransport;
    FSessionActive:Boolean;
    FOverlaySession:TOverlaySession;
    FConfig:TMacNetBirdConfig;
    procedure WithdrawOverlayKeys;
    procedure SetState(State:TMacInternetState;const Detail:string);
    function CancellationRequested:Boolean;
  protected procedure Execute;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const Runtime,ID,LocalID:string;const Relays:string='');
    destructor Destroy;override;
    function RendezvousReady:Boolean;
    function TakeNotice:string;
    procedure Cancel(const Failure:string='');
    function SupplyPassword(const Password:string):Boolean;
    procedure MarkSessionActive;
    function Snapshot(out Detail,Path:string;out Port:Word):TMacInternetState;
  end;
function ParseMacOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
implementation
uses BaseUnix,LetsAssistProxy,MacHttpTransport,LetsAssistNetworkCredential;
function ParseMacOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
var Parts,Octets:TStringList;I,N:Integer;Address:Cardinal;C:Char;
begin
  Result:=False;Host:='';Port:=0;
  if Copy(Payload,1,8)<>'overlay ' then Exit;
  for C in Copy(string(Payload),9,MaxInt) do if not(C in ['0'..'9','.',' ']) then Exit;
  Parts:=TStringList.Create;Octets:=TStringList.Create;
  try
    Parts.Delimiter:=' ';Parts.StrictDelimiter:=True;Parts.DelimitedText:=string(Payload);
    if (Parts.Count<>3) or (Parts[2]<>'45820') then Exit;
    Octets.Delimiter:='.';Octets.StrictDelimiter:=True;Octets.DelimitedText:=Parts[1];
    if Octets.Count<>4 then Exit;
    Address:=0;
    for I:=0 to 3 do begin
      if (Octets[I]='') or (Length(Octets[I])>3) then Exit;
      for C in Octets[I] do if not(C in ['0'..'9']) then Exit;
      if not TryStrToInt(Octets[I],N) or (N<0) or (N>255) or (IntToStr(N)<>Octets[I]) then Exit;
      Address:=(Address shl 8) or Cardinal(N);
    end;
    // NetBird's default CGNAT range and private ranges for custom accounts.
    if not (((Address and $FFC00000)=$64400000) or ((Address and $FF000000)=$0A000000) or
      ((Address and $FFF00000)=$AC100000) or ((Address and $FFFF0000)=$C0A80000)) then Exit;
    Host:=Parts[1];Port:=45820;Result:=True;
  finally Parts.Free;Octets.Free;end;
end;
constructor TMacInternetSession.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const Runtime,ID,LocalID:string;const Relays:string);
begin
  inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
  FCrypto:=Crypto;FSigner:=Signer;FRuntime:=Runtime;FID:=ID;FLocalID:=LocalID;FRelays:=Relays;
  try FWake:=TEvent.Create(nil,False,False,'');FDetail:='Looking up ID over the Internet';Start;
  except Terminate;Start;raise;end;
end;
destructor TMacInternetSession.Destroy;
begin Cancel;WaitFor;FWake.Free;ClearMacSecret(FPassword);DoneCriticalSection(FLock);inherited Destroy;end;
function TMacInternetSession.RendezvousReady:Boolean;
begin
  EnterCriticalSection(FLock);
  try Result:=Assigned(FPublic) and FPublic.RendezvousReady and not Terminated;
  finally LeaveCriticalSection(FLock);end;
end;
function TMacInternetSession.CancellationRequested:Boolean;
begin Result:=Terminated;end;
function TMacInternetSession.TakeNotice:string;
begin
  EnterCriticalSection(FLock);
  try Result:=FNotice;FNotice:='';finally LeaveCriticalSection(FLock);end;
end;
procedure TMacInternetSession.Cancel(const Failure:string);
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
procedure TMacInternetSession.SetState(State:TMacInternetState;const Detail:string);
begin
  EnterCriticalSection(FLock);
  try
    if Terminated and not (State in [misStopping,misStopped,misFailed]) then Exit;
    FState:=State;FDetail:=Detail;
  finally LeaveCriticalSection(FLock);end;
end;
function TMacInternetSession.Snapshot(out Detail,Path:string;out Port:Word):TMacInternetState;
begin EnterCriticalSection(FLock);try Result:=FState;Detail:=FDetail;Path:=FPath;Port:=FPort;finally LeaveCriticalSection(FLock);end;end;
function TMacInternetSession.SupplyPassword(const Password:string):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=not Terminated and (FState=misPassword) and (FPassword='') and (Password<>'');
    if Result then begin FPassword:=Password;FState:=misAuthenticating;FDetail:='Checking the remote password';FWake.SetEvent;end;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TMacInternetSession.MarkSessionActive;
begin EnterCriticalSection(FLock);try FSessionActive:=True;finally LeaveCriticalSection(FLock);end;end;
procedure TMacInternetSession.WithdrawOverlayKeys;
var CleanupTransport:IRendezvousTransport;CleanupHTTP:IHttpClient;Detail:string;
begin
  { Cancel may have interrupted the admission HTTP transport. Cleanup uses
    an independent native client; its ordering belongs to the shared owner. }
  CleanupTransport:=TMacHttpTransport.Create(FRuntime+'libletsassist_http.dylib',False,1048576,5000);
  Supports(CleanupTransport,IHttpClient,CleanupHTTP);
  if not DisposeOfSessionKeys(CleanupHTTP,FConfig.ManagementURL,FConfig.Secret,
    FOverlaySession.Keys,Detail) then
    raise Exception.Create('Session closed; temporary key cleanup failed. Keys have a limited lifetime.');
end;
procedure TMacInternetSession.Execute;
var Store:TMacNetBirdSettings;HTTP:IHttpClient;
    Credential:TNetworkCredential;PublicState:TMacPublicDialState;Detail,Route,Peer,Password:string;
    Failure,Notice,StopFailure:string;
    Host,TempDirectory,Phase,Path:string;Port:Word;LocalPort:Integer;
    Payload:UTF8String;Prepared,Ready,Active,Cleaned,OwnsTempDirectory:Boolean;Taken:TDateTime;
    ProxyAction:TProxyPathAction;Description:string;
  procedure CheckContinue;
  begin if Terminated then raise Exception.Create('Connection cancelled');end;
  procedure Require(Value:Boolean);
  begin CheckContinue;if not Value then raise Exception.Create(Phase);end;
  procedure DetachPublic;
  var P:TMacPublicDial;
  begin
    EnterCriticalSection(FLock);try P:=FPublic;FPublic:=nil;finally LeaveCriticalSection(FLock);end;
    P.Free;
  end;
begin
  Store:=nil;FConfig:=Default(TMacNetBirdConfig);
  FOverlaySession:=TOverlaySession.Create(@WithdrawOverlayKeys);
  FOverlaySession.Keys:=Default(TSessionKeys);Credential:=Default(TNetworkCredential);
  Prepared:=False;Ready:=False;OwnsTempDirectory:=False;Host:='';TempDirectory:='';Phase:='Cannot prepare the Internet connection';
  try
    try
      CheckContinue;
      Store:=TMacNetBirdSettings.Create(FRuntime+'libletsassist_settings.dylib');
      if not Store.Load(FConfig) then raise Exception.Create('Save a personal access token in NetBird settings first.');
      if FConfig.Kind<>mcToken then raise Exception.Create('Internet sessions currently require a personal access token in NetBird settings.');
      FreeAndNil(Store);CheckContinue;
      EnterCriticalSection(FLock);
      try
        FPublic:=TMacPublicDial.Create(FCrypto,FSigner,FID,'LetsAssist Mac',nil,nil,FRelays);
        FTransport:=TMacHttpTransport.Create(FRuntime+'libletsassist_http.dylib',False,1048576,10000);
        Supports(FTransport,IHttpClient,HTTP);
      finally LeaveCriticalSection(FLock);end;
      while not Terminated do begin
        EnterCriticalSection(FLock);try Password:=FPassword;FPassword:='';Active:=FSessionActive;finally LeaveCriticalSection(FLock);end;
        if Active and Assigned(FPublic) then DetachPublic;
        if Assigned(FPublic) then begin
        if Password<>'' then begin
          try Require(FPublic.SupplyPassword(Password));finally ClearMacSecret(Password);end;
        end;
        PublicState:=FPublic.Snapshot(Detail,Route,Peer);
        if PublicState=pdsFailed then raise Exception.Create(Detail);
        if PublicState=pdsCancelled then begin CheckContinue;raise Exception.Create('Rendezvous cancelled');end;
        case PublicState of
          pdsConnecting:SetState(misLookingUp,'Looking up ID over the Internet');
          pdsAwaitingPassword:SetState(misPassword,'Enter the password shown on the remote computer');
          pdsAuthenticating:SetState(misAuthenticating,'Checking the remote password');
          pdsGranted:if not Prepared then begin
            SetState(misPreparing,'Creating temporary NetBird session keys');
            Cleaned:=MintSessionKeys(HTTP,FConfig.ManagementURL,FConfig.Secret,
              'LetsAssist '+FormatDateTime('yyyy-mm-dd hh:nn',Now),FOverlaySession.Keys,Failure,Notice,
              @CancellationRequested);
            if not Cleaned then Phase:=Failure;
            Require(Cleaned);
            EnterCriticalSection(FLock);try FNotice:=Notice;finally LeaveCriticalSection(FLock);end;
            Credential:=Default(TNetworkCredential);Credential.SetupKey:=FOverlaySession.Keys.AssistedKey;Credential.ManagementUrl:=FConfig.ManagementURL;
            Require(FPublic.SendCredential(Credential));ClearMacSecret(Credential.SetupKey);ClearMacSecret(FOverlaySession.Keys.AssistedKey);
            Phase:='NetBird could not start the private network.';
            TempDirectory:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-overlay-'+IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16);
            OwnsTempDirectory:=fpMkdir(PChar(TempDirectory),&700)=0;
            Require(OwnsTempDirectory);
            Require(FOverlaySession.BeginJoin(FRuntime+'libLetsAssistNetBird.dylib',
              'LetsAssist-'+FLocalID,FOverlaySession.Keys.TechnicianKey,FConfig.ManagementURL,'',TempDirectory+'/state.json'));
            ClearMacSecret(FOverlaySession.Keys.TechnicianKey);Prepared:=True;
            FOverlaySession.HoldAddress('',0,GetTickCount64);
            SetState(misPreparing,'Joining the private network');
          end;
        end;
        while FPublic.TakePayload(Payload) do begin
          if ParseMacOverlayEndpoint(Payload,Peer,Port) then begin
            if (Host<>'') and (Host<>Peer) then raise Exception.Create('Remote overlay address changed unexpectedly');
            Host:=Peer;FOverlaySession.PeerAddress:=Peer;FOverlaySession.PeerPort:=Port;
          end;
          // No fallback to a relay-supplied LAN/public address after Internet admission.
        end;
        end;
        if Prepared then begin
          if FOverlaySession.Poll=ovsFailed then raise Exception.Create('NetBird could not join. Check the server and network.');
          if not Ready and (FOverlaySession.NextDialAction(GetTickCount64)=odaDial) then begin
            ProxyAction:=ppaReady;
            if ProxyConfigured then begin
              ProxyAction:=FOverlaySession.PrepareProxyPath(GetTickCount64,Now,Description,Failure);
              if ProxyAction=ppaFailed then raise Exception.Create(Failure);
              if ProxyAction=ppaWait then
                SetState(misPreparingProxy,'Proxy peer preparation: '+Description);
            end;
            if ProxyAction=ppaReady then begin
              Phase:='Cannot start the private-network relay';
              Require(FOverlaySession.PrepareRelay(LocalPort));
              Require((LocalPort>0) and (LocalPort<=65535));
              EnterCriticalSection(FLock);try FPort:=LocalPort;finally LeaveCriticalSection(FLock);end;
              FOverlaySession.DialStarted;
              Ready:=True;
              if ProxyConfigured then
                SetState(misReady,'Proxy end-to-end path verified (1200-byte round trip); starting QUIC')
              else SetState(misReady,'Connecting through the private network');
            end;
          end;
          if FOverlaySession.NextDialAction(GetTickCount64)=odaTimeout then
            raise Exception.Create('the private network did not come up in time');
          Path:=FOverlaySession.Network.PeerPaths(Taken);
          EnterCriticalSection(FLock);try FPath:=OverlayPeerConnectionLabel(Path,Host);finally LeaveCriticalSection(FLock);end;
        end;
        FWake.WaitFor(20);
      end;
    except on E:Exception do if not Terminated then SetState(misFailed,E.Message);end;
  finally
    // All potentially slow teardown stays on this worker, including after Cancel.
    try DetachPublic;except on E:Exception do SetState(misFailed,E.Message);end;
    try Store.Free;except on E:Exception do SetState(misFailed,E.Message);end;
    FOverlaySession.Stop(StopFailure);
    if StopFailure<>'' then SetState(misFailed,StopFailure);
    FreeAndNil(FOverlaySession);
    ClearMacSecret(FConfig.Secret);ClearMacSecret(Credential.SetupKey);
    if OwnsTempDirectory then begin DeleteFile(TempDirectory+'/state.json');RemoveDir(TempDirectory);end;
    EnterCriticalSection(FLock);
    try ClearMacSecret(FPassword);FTransport:=nil;
      if FState<>misFailed then begin FState:=misStopped;FDetail:='Internet session stopped';end;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
