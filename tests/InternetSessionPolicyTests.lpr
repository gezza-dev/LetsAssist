program InternetSessionPolicyTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes,SysUtils,GuiInternetController,GuiConnectionStart,LetsAssistSession,LetsAssistCrypto,LetsAssistDeviceSigner,
  LetsAssistRendezvousClient,LetsAssistRendezvousIntf,LetsAssistPublicRendezvous,LetsAssistPublicRendezvousCodec,
  LetsAssistHttpIntf,LetsAssistInternetBootstrap,LetsAssistInternetSession,
  LetsAssistOverlayNetwork,LetsAssistPublicReceiver,LetsAssistAuthenticationThrottle,
  LetsAssistProxy,PublicRendezvousFixture;
type
  TNetwork=class(TOverlayNetwork)
    Current:TOverlayState;Assistant:Boolean;
    constructor Create(const LibraryPath:string);override;
    procedure Join(const Device,Key,Management,ConfigPath,StatePath:string);override;
    function Poll:TOverlayState;override;
    function GetState:TOverlayState;override;
    function GetAddress:string;override;
    function ListenThrough(Port:Integer):Boolean;override;
    function DialThrough(const Peer:string;Port:Integer;out LocalPort:Integer):Boolean;override;
    function PeerPaths(out Taken:TDateTime):string;override;
    function RelayStats:string;override;
  end;
  THTTP=class(TInterfacedObject,IRendezvousTransport,IHttpClient)
    function Send(const Method,URL,Headers:string;const Body:UTF8String;out Response:UTF8String):Integer;
    function Post(const URL:string;out Response:UTF8String):Integer;
    function OpenSocket(const URL:string):IRendezvousSocket;
    procedure Cancel;
    function LastError:string;
  end;
  TInternet=class(TInternetSession)
    procedure LoadConfiguration(out Config:TInternetConfig);override;
    function CreateHTTP(Cleanup:Boolean):IRendezvousTransport;override;
    function PrepareState(Persistent:Boolean;out ConfigPath:string):string;override;
    procedure CleanupState;override;
  end;
var Mode,ID:string;Crypto:TOpaqueCryptoLibrary;ReceiverSigner,AssistantSigner:IRendezvousSigner;
    Calls,Deletes,AssistantJoins,ReceiverJoins,HTTPCount,CleanupCount:LongInt;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Mode+': '+Why);end;
constructor TNetwork.Create(const LibraryPath:string);
begin Current:=ovsIdle;end;
procedure TNetwork.Join(const Device,Key,Management,ConfigPath,StatePath:string);
begin
  Assistant:=Device='LetsAssist-assistant';
  Check(Management='https://management.invalid','management server');
  if Assistant then begin
    InterlockedIncrement(AssistantJoins);
    if Mode='pat' then Check((Key='fixture-tech') and (ConfigPath=''),'PAT must use ephemeral technician key')
    else Check((Key='fixture-setup') and (ConfigPath='fixture-persistent'),'Setup Key must keep technician enrollment');
    Check(StatePath='fixture-state','assistant state');
  end else begin
    InterlockedIncrement(ReceiverJoins);
    if Mode='pat' then Check(Key='fixture-guest','PAT sent instead of guest key')
    else Check(Key='fixture-setup','Setup Key not sent');
    Check(ConfigPath='','receiver must stay ephemeral');
  end;
  Current:=ovsJoining;
end;
function TNetwork.Poll:TOverlayState;
begin
  if Assistant and (Mode='join-failed') then Current:=ovsFailed
  else Current:=ovsJoined;
  Result:=Current;
end;
function TNetwork.GetState:TOverlayState;begin Result:=Current;end;
function TNetwork.GetAddress:string;begin Result:='100.64.0.24';end;
function TNetwork.ListenThrough(Port:Integer):Boolean;begin Result:=True;end;
function TNetwork.DialThrough(const Peer:string;Port:Integer;out LocalPort:Integer):Boolean;
begin
  Check((Peer='100.64.0.24') and (Port=45820),'overlay target');
  LocalPort:=46000;Result:=Mode<>'relay-failed';
end;
function TNetwork.PeerPaths(out Taken:TDateTime):string;
begin Taken:=Now;Result:='ip=100.64.0.24 status=Connected path=relayed candidates=none via=rels://relay:443';end;
function TNetwork.RelayStats:string;begin Result:='probe-ready=true';end;
function THTTP.Send(const Method,URL,Headers:string;const Body:UTF8String;out Response:UTF8String):Integer;
begin
  Response:='';
  Check(Pos('fixture-token',Headers)>0,'PAT missing from management request');
  if Method='DELETE' then begin InterlockedIncrement(Deletes);Exit(204);end;
  Inc(Calls);
  if Mode='mint-failed' then Exit(401);
  case Calls of
    1,2:Response:='[{"id":"tech","name":"letsassist-technicians"},{"id":"guest","name":"letsassist-assisted"}]';
    3,7:Response:='[]';
    4:Response:='{"id":"policy"}';
    5:Response:='{"id":"key-tech","key":"fixture-tech"}';
    6:Response:='{"id":"key-guest","key":"fixture-guest"}';
  else raise Exception.Create('Unexpected management request');end;
  Result:=200;
end;
function THTTP.Post(const URL:string;out Response:UTF8String):Integer;begin Response:='';Result:=500;end;
function THTTP.OpenSocket(const URL:string):IRendezvousSocket;begin Result:=nil;end;
procedure THTTP.Cancel;begin end;
function THTTP.LastError:string;begin Result:='fixture API failure';end;
procedure TInternet.LoadConfiguration(out Config:TInternetConfig);
begin
  if (Mode='pat') or (Mode='mint-failed') or (Mode='http-failed') then
    Config:=SelectInternetCredential(True,True,'https://management.invalid','fixture-token','unused-key')
  else if Mode='none' then
    Config:=SelectInternetCredential(False,False,'','','')
  else if Mode='empty-selected' then
    Config:=SelectInternetCredential(True,False,'https://management.invalid','must-not-use-token','')
  else Config:=SelectInternetCredential(True,False,'https://management.invalid','must-not-use-token','fixture-setup');
end;
function TInternet.CreateHTTP(Cleanup:Boolean):IRendezvousTransport;
begin
  InterlockedIncrement(HTTPCount);
  if Mode='http-failed' then raise Exception.Create('fixture HTTP unavailable');
  Result:=THTTP.Create;
end;
function TInternet.PrepareState(Persistent:Boolean;out ConfigPath:string):string;
begin
  ConfigPath:='';if Persistent then ConfigPath:='fixture-persistent';Result:='fixture-state';
end;
procedure TInternet.CleanupState;begin InterlockedIncrement(CleanupCount);end;
procedure Run(const CaseName:string);
var S:TInternet;R:TPublicReceiverSession;Throttle:TAuthenticationThrottle;
    State:TInternetState;Detail,Path,Host,ReceiverDetail:string;Port:Word;Overlay,PasswordSent:Boolean;Deadline:QWord;
    ExpectLocal,ExpectFail:Boolean;
begin
  Mode:=CaseName;Calls:=0;Deletes:=0;AssistantJoins:=0;ReceiverJoins:=0;HTTPCount:=0;CleanupCount:=0;
  PasswordSent:=False;S:=nil;R:=nil;Throttle:=TAuthenticationThrottle.Create;
  ExpectLocal:=(Mode='none') or (Mode='empty-selected') or (Mode='mint-failed') or
    (Mode='join-failed') or (Mode='relay-failed') or (Mode='http-failed');
  ExpectFail:=((ProxyConfigured and ExpectLocal) or (Mode='wrong-password'));
  try
    R:=TPublicReceiverSession.Create(Crypto,ReceiverSigner,Throttle,ID,'192.0.2.24',
      'receiver','test1234','wss://fixture.invalid/policy','fixture-library','fixture-receiver-state',45999,
      @NostrFixtureTransport,@FixtureTransport,TNetwork,8000,60000);
    S:=TInternet.Create(Crypto,AssistantSigner,'fixture-library',ID,'assistant','assistant',
      'wss://fixture.invalid/policy',@NostrFixtureTransport,@FixtureTransport,TNetwork);
    Deadline:=GetTickCount64+45000;
    repeat
      State:=S.Snapshot(Detail,Path,Port);
      if (State=misPassword) and not PasswordSent then begin
        Check((AssistantJoins=0) and (ReceiverJoins=0) and (HTTPCount=0),'network used before password');
        if Mode='cancel-password' then begin S.Cancel;Break;end;
        if Mode='wrong-password' then Check(S.SupplyPassword('bad-password'),'supply wrong password')
        else Check(S.SupplyPassword('test1234'),'supply password');
        PasswordSent:=True;
      end;
      if State in [misReady,misFailed] then Break;
      Sleep(10);
    until GetTickCount64>=Deadline;
    if Mode='cancel-password' then begin
      S.WaitFor;Check(AssistantJoins+ReceiverJoins+HTTPCount=0,'cancel started network');
    end else if ExpectFail then begin
      Check(State=misFailed,'Expected refusal: '+Detail);
      Check(not S.ConnectionTarget(Host,Port,Overlay),'failure exposed a dial target');
    end else begin
      if State<>misReady then begin R.Snapshot(ReceiverDetail);WriteLn('Fixture receiver: ',ReceiverDetail);end;
      Check(State=misReady,'Connection did not become ready: '+Detail);
      Check(S.ConnectionTarget(Host,Port,Overlay),'ready without endpoint');
      Check(Overlay<>ExpectLocal,'wrong route');
      if ExpectLocal then Check((Host='192.0.2.24') and (Port=45999),'wrong LAN target')
      else Check((Host='127.0.0.1') and (Port=46000),'wrong relay target');
      S.MarkSessionActive;Sleep(60);
      Check(S.ConnectionTarget(Host,Port,Overlay),'target lost during session');
    end;
    S.Cancel;S.WaitFor;
    Check(not S.ConnectionTarget(Host,Port,Overlay),'cancelled target reused');
    Check(CleanupCount=1,'cleanup repeated or skipped');
    if Mode='pat' then Check((Deletes=2) and (AssistantJoins=1),'temporary keys not revoked')
    else if (Mode<>'mint-failed') and (Mode<>'http-failed') then Check((HTTPCount=0) and (Deletes=0),'Setup Key/LAN used PAT API');
    if (Mode='none') or (Mode='empty-selected') or (Mode='mint-failed') or (Mode='http-failed') then
      Check(AssistantJoins+ReceiverJoins=0,'unexpected join');
    WriteLn('PASS Internet policy ',Mode,' proxy=',ProxyConfigured);Flush(Output);
  finally S.Free;R.Free;Throttle.Free;end;
end;
type
  TUiHarness=class
    Client,Server:TInternetController;
    Prompts,Dials,Ends,Retries:Integer;
    CancelAtPassword,FailConnect:Boolean;
    LastStatus,Logs,RetriedTarget:string;
    OwnerThread:TThreadID;
    procedure Password;
    procedure Connect(const Host:string;Port:Word;Overlay:Boolean);
    procedure Ended(Dialed:Boolean);
    procedure Status(const Text:string;Hold:Boolean);
    procedure Log(const Text:string);
    procedure Retry(const Target:string);
  end;
procedure TUiHarness.Password;
var Rejected:Boolean;
begin
  Check(GetCurrentThreadID=OwnerThread,'password off owner thread');Inc(Prompts);
  Client.Poll(ssListening,'Listening',False); // modal loop must not prompt twice
  Rejected:=False;
  try Server.SuspendReceiver('other-target');
  except on E:EConnectionStartRejected do Rejected:=True;end;
  Check(Rejected and Assigned(Server.Receiver) and Server.Receiver.Busy,
    'connect cancelled an incoming admission');
  if CancelAtPassword then Client.Cancel
  else Check(Client.SupplyPassword('test1234'),'UI password not accepted');
end;
procedure TUiHarness.Connect(const Host:string;Port:Word;Overlay:Boolean);
var Secret:string;
begin
  Check(GetCurrentThreadID=OwnerThread,'connect off owner thread');Inc(Dials);
  Client.Poll(ssConnecting,'Connecting',False); // must not dial twice
  Secret:=Client.TakeAdmittedPassword;
  Check(Secret='test1234','admitted password lost');SecureClearString(Secret);
  Check(Client.TakeAdmittedPassword='','admitted password reused');
  if FailConnect then raise Exception.Create('fixture transport start failed');
  Client.MarkActive;Server.SessionChanged(ssReady,False,'Ready');
end;
procedure TUiHarness.Ended(Dialed:Boolean);
begin Check(Dialed=(Dials=1),'dial ownership lost');Inc(Ends);end;
procedure TUiHarness.Status(const Text:string;Hold:Boolean);
begin LastStatus:=Text;end;
procedure TUiHarness.Log(const Text:string);
begin Logs:=Logs+Text+LineEnding;end;
procedure TUiHarness.Retry(const Target:string);
begin Inc(Retries);RetriedTarget:=Target;end;
procedure RunUi(const CaseName:string;CancelAtPassword,FailConnect:Boolean);
var H:TUiHarness;Throttle:TAuthenticationThrottle;Deadline:QWord;I:Integer;
begin
  Mode:=CaseName;Calls:=0;Deletes:=0;AssistantJoins:=0;ReceiverJoins:=0;HTTPCount:=0;CleanupCount:=0;
  H:=TUiHarness.Create;Throttle:=TAuthenticationThrottle.Create;
  H.Client:=TInternetController.Create;H.Server:=TInternetController.Create;
  H.OwnerThread:=GetCurrentThreadID;H.CancelAtPassword:=CancelAtPassword;H.FailConnect:=FailConnect;
  try
    H.Client.OnPassword:=@H.Password;H.Client.OnConnect:=@H.Connect;
    H.Client.OnEnded:=@H.Ended;H.Client.OnStatus:=@H.Status;H.Client.OnLog:=@H.Log;
    H.Server.OnRetryTarget:=@H.Retry;H.Server.OnLog:=@H.Log;
    H.Server.Listen(TPublicReceiverSession.Create(Crypto,ReceiverSigner,Throttle,ID,'192.0.2.24',
      'receiver','test1234','wss://fixture.invalid/ui','fixture-library','fixture-receiver-state',45999,
      @NostrFixtureTransport,@FixtureTransport,TNetwork,8000,60000));
    H.Client.Start(TInternet.Create(Crypto,AssistantSigner,'fixture-library',ID,'assistant','assistant',
      'wss://fixture.invalid/ui',@NostrFixtureTransport,@FixtureTransport,TNetwork),ID);
    Deadline:=GetTickCount64+45000;
    repeat
      H.Server.Poll(ssListening,'Listening',False);H.Client.Poll(ssListening,'Listening',False);
      if (H.Dials>0) or (H.Ends>0) then Break;Sleep(10);
    until GetTickCount64>=Deadline;
    Check(H.Prompts=1,'password not requested exactly once');
    if CancelAtPassword then Check(H.Dials=0,'cancelled password dialled')
    else Check(H.Dials=1,'ready target not dialled');
    for I:=1 to 10 do begin H.Client.Poll(ssReady,'Ready',False);Sleep(5);end;
    Check(H.Dials<=1,'repeated QUIC launch');
    if not FailConnect then H.Client.Cancel;
    H.Server.Cancel;
    repeat
      H.Client.Poll(ssIdle,'Idle',False);H.Server.Poll(ssIdle,'Idle',False);Sleep(10);
    until not (H.Client.Pending or H.Server.Pending) or (GetTickCount64>=Deadline);
    Check(not H.Client.Pending and not H.Server.Pending,'UI cleanup did not finish');
    Check(H.Ends=1,'cleanup callback repeated/skipped');
    Check(H.Client.TakeAdmittedPassword='','secret retained after stop');
    Check(CleanupCount=1,'UI cleanup skipped');
    if FailConnect then Check(Pos('fixture transport start failed',H.LastStatus)>0,'startup error overwritten');
    Check((Pos('test1234',H.Logs)=0) and (Pos('fixture-token',H.Logs)=0) and
      (Pos('fixture-setup',H.Logs)=0),'secret in worker logs');
    if (Mode='pat') and not CancelAtPassword then begin
      Check(Deletes=2,'UI did not withdraw keys');
      Check(Pos('session end',H.Logs)>0,'final path log lost');
    end;
    // Receiver cancellation defers a new dial until asynchronous cleanup is done.
    H.Server.Listen(TPublicReceiverSession.Create(Crypto,ReceiverSigner,Throttle,ID,'192.0.2.24',
      'receiver','test1234','wss://fixture.invalid/ui-deferred','fixture-library','fixture-receiver-state',45999,
      @NostrFixtureTransport,@FixtureTransport,TNetwork,8000,60000));
    Check(not H.Server.SuspendReceiver('733170425660'),'receiver freed synchronously');
    Deadline:=GetTickCount64+10000;
    repeat H.Server.Poll(ssListening,'Listening',False);Sleep(10);
    until not H.Server.Pending or (GetTickCount64>=Deadline);
    Check((H.Retries=1) and (H.RetriedTarget='733170425660'),'deferred dial lost/repeated');
    H.Server.Listen(TPublicReceiverSession.Create(Crypto,ReceiverSigner,Throttle,ID,'192.0.2.24',
      'receiver','test1234','wss://fixture.invalid/ui-close','fixture-library','fixture-receiver-state',45999,
      @NostrFixtureTransport,@FixtureTransport,TNetwork,8000,60000));
    H.Server.SuspendReceiver('must-not-retry');
    Deadline:=GetTickCount64+10000;
    repeat H.Server.Poll(ssListening,'Listening',True);Sleep(10);
    until not H.Server.Pending or (GetTickCount64>=Deadline);
    Check((H.Retries=1) and not H.Server.Pending,'closing restarted a deferred dial');
    WriteLn('PASS shared GUI Internet driver ',Mode,' cancel=',CancelAtPassword,' transport-error=',FailConnect);
  finally H.Client.Free;H.Server.Free;Throttle.Free;H.Free;end;
end;
var Seed,PublicKey:TBytes;LibraryPath:string;
begin
  LibraryPath:=ParamStr(1);if LibraryPath='' then LibraryPath:=IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+{$ifdef linux}'libletsassist_crypto.so'{$else}'letsassist_crypto.dll'{$endif};
  Crypto:=TOpaqueCryptoLibrary.Create(LibraryPath);
  try
    Crypto.GenerateSigningKey(Seed,PublicKey);ReceiverSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
    Crypto.GenerateSigningKey(Seed,PublicKey);AssistantSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
    ID:=PublicIdentity(Crypto,ReceiverSigner.DeviceKey);
    if ParamStr(2)<>'' then Run(ParamStr(2)) else begin
    Run('pat');Run('setup');Run('none');Run('empty-selected');Run('mint-failed');
    Run('http-failed');Run('join-failed');Run('relay-failed');Run('wrong-password');Run('cancel-password');
    RunUi('pat',False,False);RunUi('setup',True,False);RunUi('setup',False,True);
    if not ProxyConfigured then RunUi('none',False,False);end;
  finally ReceiverSigner:=nil;AssistantSigner:=nil;Crypto.Free;end;
end.
