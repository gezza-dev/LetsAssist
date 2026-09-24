unit MacInternetSession;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,SyncObjs,LetsAssistCrypto,LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,LetsAssistHttpIntf,MacPublicDial,MacNetBirdSettings,
  LetsAssistNetBirdApi,LetsAssistOverlayNetwork;
type
  TMacInternetState=(misLookingUp,misPassword,misAuthenticating,misPreparing,
    misReady,misStopping,misStopped,misFailed);
  TMacInternetSession=class(TThread)
  private
    FLock:TRTLCriticalSection;
    FWake:TEvent;
    FCrypto:TOpaqueCryptoLibrary;
    FSigner:IRendezvousSigner;
    FRuntime,FID,FLocalID,FDetail,FPassword,FPath:string;
    FState:TMacInternetState;
    FPort:Word;
    FPublic:TMacPublicDial;
    FTransport:IRendezvousTransport;
    FSessionActive:Boolean;
    procedure SetState(State:TMacInternetState;const Detail:string);
  protected procedure Execute;override;
  public
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const Runtime,ID,LocalID:string);
    destructor Destroy;override;
    function RendezvousReady:Boolean;
    procedure Cancel;
    function SupplyPassword(const Password:string):Boolean;
    procedure MarkSessionActive;
    function Snapshot(out Detail,Path:string;out Port:Word):TMacInternetState;
  end;
function ParseMacOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
implementation
uses BaseUnix,MacHttpTransport,LetsAssistNetworkCredential;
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
  const Runtime,ID,LocalID:string);
begin
  inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);
  FCrypto:=Crypto;FSigner:=Signer;FRuntime:=Runtime;FID:=ID;FLocalID:=LocalID;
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
procedure TMacInternetSession.Cancel;
begin
  Terminate;EnterCriticalSection(FLock);
  try
    if Assigned(FPublic) then FPublic.Cancel;
    if Assigned(FTransport) then FTransport.Cancel;
    if not Finished and (FState<>misFailed) then begin FState:=misStopping;FDetail:='Closing the private network...';end;
    if Assigned(FWake) then FWake.SetEvent;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TMacInternetSession.SetState(State:TMacInternetState;const Detail:string);
begin EnterCriticalSection(FLock);try FState:=State;FDetail:=Detail;finally LeaveCriticalSection(FLock);end;end;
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
procedure TMacInternetSession.Execute;
var Store:TMacNetBirdSettings;Config:TMacNetBirdConfig;HTTP,CleanupHTTP:IHttpClient;
    CleanupTransport:IRendezvousTransport;API,CleanupAPI:TNetBirdApi;Overlay:TOverlayNetwork;
    Credential:TNetworkCredential;PublicState:TMacPublicDialState;Detail,Route,Peer,Password:string;
    TechnicianGroup,AssistedGroup,TechnicianKey,TechnicianID,AssistedKey,AssistedID:string;
    Host,TempDirectory,Phase,Path:string;Port:Word;LocalPort:Integer;
    Payload:UTF8String;Prepared,Ready,Active,Cleaned,OwnsTempDirectory:Boolean;Deadline:QWord;Taken:TDateTime;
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
  Store:=nil;API:=nil;Overlay:=nil;Config:=Default(TMacNetBirdConfig);
  Prepared:=False;Ready:=False;OwnsTempDirectory:=False;Deadline:=0;Host:='';TempDirectory:='';Phase:='Cannot prepare the Internet connection';
  try
    try
      CheckContinue;
      Store:=TMacNetBirdSettings.Create(FRuntime+'libletsassist_settings.dylib');
      if not Store.Load(Config) then raise Exception.Create('Save a personal access token in NetBird settings first.');
      if Config.Kind<>mcToken then raise Exception.Create('Internet sessions currently require a personal access token in NetBird settings.');
      FreeAndNil(Store);CheckContinue;
      EnterCriticalSection(FLock);
      try
        FPublic:=TMacPublicDial.Create(FCrypto,FSigner,FID,'LetsAssist Mac');
        FTransport:=TMacHttpTransport.Create(FRuntime+'libletsassist_http.dylib',False,1048576,10000);
        Supports(FTransport,IHttpClient,HTTP);
      finally LeaveCriticalSection(FLock);end;
      API:=TNetBirdApi.Create(HTTP,Config.ManagementURL,Config.Secret);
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
            Phase:='NetBird could not prepare session groups. Check token permissions.';
            Require(API.EnsureGroup(LETSASSIST_TECHNICIAN_GROUP,TechnicianGroup));
            Require(API.EnsureGroup(LETSASSIST_ASSISTED_GROUP,AssistedGroup));
            Phase:='NetBird could not prepare the LetsAssist access rule.';
            Require(API.EnsurePolicy('letsassist',TechnicianGroup,AssistedGroup));
            Phase:='NetBird could not create temporary session keys.';
            // Record each key ID before checking cancellation so partial minting is cleaned up.
            Cleaned:=API.CreateSessionSetupKey('LetsAssist Mac technician',TechnicianGroup,TechnicianKey);
            TechnicianID:=API.LastKeyId;Require(Cleaned);
            Cleaned:=API.CreateSessionSetupKey('LetsAssist Mac assisted',AssistedGroup,AssistedKey);
            AssistedID:=API.LastKeyId;Require(Cleaned);
            Credential:=Default(TNetworkCredential);Credential.SetupKey:=AssistedKey;Credential.ManagementUrl:=Config.ManagementURL;
            Require(FPublic.SendCredential(Credential));ClearMacSecret(Credential.SetupKey);ClearMacSecret(AssistedKey);
            Phase:='NetBird could not start the private network.';
            Overlay:=TOverlayNetwork.Create(FRuntime+'libLetsAssistNetBird.dylib');
            TempDirectory:=IncludeTrailingPathDelimiter(GetTempDir)+'letsassist-overlay-'+IntToStr(GetProcessID)+'-'+IntToHex(GetTickCount64,16);
            OwnsTempDirectory:=fpMkdir(PChar(TempDirectory),&700)=0;
            Require(OwnsTempDirectory);
            Overlay.Join('LetsAssist-'+FLocalID,TechnicianKey,Config.ManagementURL,'',TempDirectory+'/state.json');
            ClearMacSecret(TechnicianKey);Prepared:=True;Deadline:=GetTickCount64+65000;
            SetState(misPreparing,'Joining the private network');
          end;
        end;
        while FPublic.TakePayload(Payload) do begin
          if ParseMacOverlayEndpoint(Payload,Peer,Port) then begin
            if (Host<>'') and (Host<>Peer) then raise Exception.Create('Remote overlay address changed unexpectedly');
            Host:=Peer;
          end;
          // No fallback to a relay-supplied LAN/public address after Internet admission.
        end;
        end;
        if Prepared then begin
          if Overlay.Poll=ovsFailed then raise Exception.Create('NetBird could not join. Check the server and network.');
          if not Ready and (Overlay.State=ovsJoined) and (Host<>'') then begin
            Phase:='Cannot start the private-network relay';
            Require(Overlay.DialThrough(Host,45820,LocalPort));
            Require((LocalPort>0) and (LocalPort<=65535));
            EnterCriticalSection(FLock);try FPort:=LocalPort;finally LeaveCriticalSection(FLock);end;
            Ready:=True;SetState(misReady,'Connecting through the private network');
          end;
          if Active then Deadline:=0;
          if (Deadline<>0) and (GetTickCount64>=Deadline) then raise Exception.Create('The private-network session did not start in time');
          Path:=Overlay.PeerPaths(Taken);
          EnterCriticalSection(FLock);try FPath:=OverlayPeerConnectionLabel(Path,Host);finally LeaveCriticalSection(FLock);end;
        end;
        FWake.WaitFor(20);
      end;
    except on E:Exception do if not Terminated then SetState(misFailed,E.Message);end;
  finally
    // All potentially slow teardown stays on this worker, including after Cancel.
    DetachPublic;Overlay.Free;API.Free;Store.Free;
    if (TechnicianID<>'') or (AssistedID<>'') then begin
      CleanupAPI:=nil;
      try
        CleanupTransport:=TMacHttpTransport.Create(FRuntime+'libletsassist_http.dylib',False,1048576,5000);
        Supports(CleanupTransport,IHttpClient,CleanupHTTP);
        CleanupAPI:=TNetBirdApi.Create(CleanupHTTP,Config.ManagementURL,Config.Secret);
        Cleaned:=True;
        if AssistedID<>'' then if not CleanupAPI.DeleteSetupKey(AssistedID) then Cleaned:=False;
        if TechnicianID<>'' then if not CleanupAPI.DeleteSetupKey(TechnicianID) then Cleaned:=False;
        if not Cleaned then SetState(misFailed,'Session closed; temporary key cleanup failed. Keys have a limited lifetime.');
      except SetState(misFailed,'Session closed; temporary key cleanup failed. Keys have a limited lifetime.');end;
      CleanupAPI.Free;
    end;
    ClearMacSecret(Config.Secret);ClearMacSecret(TechnicianKey);ClearMacSecret(AssistedKey);ClearMacSecret(Credential.SetupKey);
    if OwnsTempDirectory then begin DeleteFile(TempDirectory+'/state.json');RemoveDir(TempDirectory);end;
    EnterCriticalSection(FLock);
    try ClearMacSecret(FPassword);FTransport:=nil;
      if FState<>misFailed then begin FState:=misStopped;FDetail:='Internet session stopped';end;
    finally LeaveCriticalSection(FLock);end;
  end;
end;
end.
