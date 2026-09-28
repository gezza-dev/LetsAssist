program OverlaySessionTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, LetsAssistOverlayNetwork,
  LetsAssistOverlaySession;
type
  TFakeNetwork=class(TOverlayNetwork)
    Current:TOverlayState;
    DialCount:Integer;
    Paths,Stats:string;
    Taken:TDateTime;
    function PeerPaths(out ATaken:TDateTime):string;override;
    function RelayStats:string;override;
    constructor Create(const LibraryPath:string);override;
    destructor Destroy;override;
    procedure Join(const Device,Key,Management,ConfigPath,StatePath:string);override;
    function Poll:TOverlayState;override;
    function GetState:TOverlayState;override;
    function DialThrough(const Peer:string;Port:Integer;out LocalPort:Integer):Boolean;override;
  end;
  TFixture=class
    Session:TOverlaySession;
    Deleted,Notices:Integer;
    RaiseNotice,RaiseCleanup:Boolean;
    procedure BeforeLeave;
    procedure Withdraw;
  end;
var Calls:string;RelayPort:Integer;JoinRaises,RelayFails,LeaveRaises:Boolean;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
constructor TFakeNetwork.Create(const LibraryPath:string);
begin
  { No bridge/account. The genuine session coordinator drives this backend. }
  Current:=ovsIdle;Calls:=Calls+'create;';
end;
destructor TFakeNetwork.Destroy;
begin
  Calls:=Calls+'leave;';inherited Destroy;
  if LeaveRaises then begin LeaveRaises:=False;raise Exception.Create('leave failure');end;
end;
procedure TFakeNetwork.Join(const Device,Key,Management,ConfigPath,StatePath:string);
begin
  Calls:=Calls+'join;';
  Check((Device='LetsAssist-test') and (Key='fixture-key') and
    (Management='https://management.invalid') and (ConfigPath='') and
    (StatePath='fixture-state'),'Join arguments changed');
  if JoinRaises then raise Exception.Create('join fixture failure');
  Current:=ovsJoining;
end;
function TFakeNetwork.Poll:TOverlayState;
begin Result:=Current;end;
function TFakeNetwork.GetState:TOverlayState;
begin Result:=Current;end;
function TFakeNetwork.DialThrough(const Peer:string;Port:Integer;out LocalPort:Integer):Boolean;
begin
  Inc(DialCount);Calls:=Calls+'relay;';
  Check((Peer='100.64.0.2') and (Port=45820),'Wrong overlay endpoint');
  LocalPort:=RelayPort;Result:=not RelayFails;
end;
function TFakeNetwork.PeerPaths(out ATaken:TDateTime):string;
begin ATaken:=Taken;Result:=Paths;end;
function TFakeNetwork.RelayStats:string;
begin Result:=Stats;end;
procedure TFixture.BeforeLeave;
begin
  Inc(Notices);Calls:=Calls+'snapshot;';
  Check(Assigned(Session.Network),'Path captured after closing network');
  if RaiseNotice then raise Exception.Create('snapshot failure');
end;
procedure TFixture.Withdraw;
begin
  Check((Session.Network=nil) and (Session.Mint=nil),'Keys withdrawn before stopping workers/network');
  Check(Session.Keys.TechnicianKeyId='key-tech','Lost cleanup key ID');
  Inc(Deleted);Calls:=Calls+'keys;';
  if RaiseCleanup then raise Exception.Create('cleanup failure');
end;
procedure Join(S:TOverlaySession);
begin Check(S.BeginJoin('fixture','LetsAssist-test','fixture-key',
  'https://management.invalid','','fixture-state'),'Join rejected');end;
procedure SetKeys(S:TOverlaySession);
begin S.Keys.TechnicianKeyId:='key-tech';S.Keys.TechnicianKey:='fixture-secret';end;
procedure TestProxyGate;
const GoodPath='ip=100.64.0.2 status=Connected path=relayed candidates=none via=rels://relay:443';
var S:TOverlaySession;N:TFakeNetwork;Description,Failure:string;Clock:TDateTime;
begin
  S:=TOverlaySession.Create(nil,nil,TFakeNetwork);
  try
    Join(S);N:=TFakeNetwork(S.Network);N.Current:=ovsJoined;
    S.PeerAddress:='100.64.0.2';S.PeerPort:=45820;Clock:=45000;
    N.Paths:=GoodPath;N.Stats:='probe-ready=true';N.Taken:=0;
    Check(S.PrepareProxyPath(100,Clock,Description,Failure)=ppaWait,'Missing snapshot allowed QUIC');
    Check((S.PrepareDeadlineTick=30100) and (N.DialCount=1),'Probe deadline or start changed');
    N.Taken:=Clock-6/86400;
    Check(S.PrepareProxyPath(200,Clock,Description,Failure)=ppaWait,'Stale peer status allowed QUIC');
    N.Taken:=Clock;N.Paths:=StringReplace(GoodPath,'100.64.0.2','100.64.0.3',[]);
    Check(S.PrepareProxyPath(300,Clock,Description,Failure)=ppaWait,'Other peer allowed QUIC');
    N.Paths:=GoodPath;N.Stats:='probe-ready=false';
    Check(S.PrepareProxyPath(400,Clock,Description,Failure)=ppaWait,'Local socket alone allowed QUIC');
    N.Stats:='probe-ready=true';
    Check(S.PrepareProxyPath(30099,Clock,Description,Failure)=ppaReady,'Verified path rejected');
    Check((N.DialCount=1) and (S.PrepareDeadlineTick=0),'Probe restarted or deadline retained');
    S.HoldAddress('',0,40000);N.Stats:='probe-ready=false';
    Check(S.PrepareProxyPath(40000,Clock,Description,Failure)=ppaWait,'New preparation skipped probe');
    N.Stats:='probe-ready=true';
    Check((S.PrepareProxyPath(70000,Clock,Description,Failure)=ppaFailed) and
      (Pos('30 seconds',Failure)>0),'Windows deadline must win over a late probe');
    S.HoldAddress('',0,80000);RelayFails:=True;
    Check((S.PrepareProxyPath(80000,Clock,Description,Failure)=ppaFailed) and
      (Pos('probe could not start',Failure)>0),'Relay failure ignored');
    RelayFails:=False;S.Stop(Failure);
    Check(S.PrepareProxyPath(90000,Clock,Description,Failure)=ppaWait,'Cancelled preparation revived');
    WriteLn('PASS shared proxy gate: fresh matching relay + round trip required, deadline/failure/cancel, single probe');
  finally RelayFails:=False;S.Free;end;
  Calls:='';
end;
procedure TestFallback;
var S:TOverlaySession;Host,Failure:string;Port:Word;
begin
  S:=TOverlaySession.Create(nil);
  try
    Check(S.SelectFallback(False,Host,Port)=fdUnavailable,'Missing address accepted');
    S.Expected:=True;S.HoldAddress('',0,100);
    Check(S.OfferLocalAddress('192.0.2.24',45999,500),'Authenticated address refused');
    Check(S.DeadlineTick=30100,'Address restarted overlay deadline');
    Check(not S.OfferLocalAddress('192.0.2.99',46000,600),'Duplicate address replaced target');
    Check(S.NextDialAction(30099)=odaWait,'Overlay timeout early');
    Check(S.NextDialAction(30100)=odaTimeout,'Overlay timeout late');
    Check((S.SelectFallback(True,Host,Port)=fdProxyBlocked) and (Host='') and (Port=0),'Proxy allowed direct target');
    Check((S.SelectFallback(False,Host,Port)=fdReady) and (Host='192.0.2.24') and (Port=45999),'Fallback target changed');
    Check(S.SelectFallback(False,Host,Port)=fdUnavailable,'Fallback dialled twice');
    Check(not S.OfferLocalAddress('192.0.2.99',45820,700),'Late address restarted active dial');
    S.Stop(Failure);
    Check(S.OfferLocalAddress('192.0.2.25',45820,800),'New attempt did not reset');
    Check(S.NextDialAction(801)=odaUnavailable,'LAN-only session waits for overlay');
    WriteLn('PASS fallback: deadline, single authenticated address, proxy block, single dial and reset');
  finally S.Free;end;
end;
procedure TestAssistantPath;
var S:TOverlaySession;N:TFakeNetwork;Port:Integer;Description,Failure:string;
begin
  S:=TOverlaySession.Create(nil,nil,TFakeNetwork);
  try
    Join(S);N:=TFakeNetwork(S.Network);S.HoldAddress('',0,100);
    Check(S.PrepareAssistant(101,45000,False,Port,Description,Failure)=apaWait,'Dial before overlay joined');
    Check(S.PrepareAssistant(30100,45000,False,Port,Description,Failure)=apaTimeout,'Shared wait deadline');
    S.Expected:=False;
    Check(S.PrepareAssistant(30100,45000,False,Port,Description,Failure)=apaUnavailable,'Unavailable overlay ignored');
    S.Expected:=True;S.HoldAddress('',0,100);N.Current:=ovsJoined;
    S.PeerAddress:='100.64.0.2';S.PeerPort:=45820;RelayPort:=45999;
    Check((S.PrepareAssistant(101,45000,False,Port,Description,Failure)=apaReady) and (Port=45999),'Direct relay not ready');
    Check((S.PrepareAssistant(102,45000,False,Port,Description,Failure)=apaReady) and (N.DialCount=1),'Relay opened twice');
    S.DialStarted;
    Check(S.PrepareAssistant(99999,45000,False,Port,Description,Failure)=apaWait,'Active connection redialled');
    S.HoldAddress('',0,100);N.Paths:='ip=100.64.0.2 status=Connected path=relayed candidates=none via=rels://relay:443';
    N.Taken:=45000;N.Stats:='probe-ready=false';
    Check(S.PrepareAssistant(101,45000,True,Port,Description,Failure)=apaProxyWait,'Proxy allowed before round trip');
    N.Stats:='probe-ready=true';
    Check(S.PrepareAssistant(102,45000,True,Port,Description,Failure)=apaReady,'Verified proxy blocked');
    S.HoldAddress('',0,200);N.Stats:='probe-ready=false';
    Check(S.PrepareAssistant(201,45000,True,Port,Description,Failure)=apaProxyWait,'Missing proxy probe');
    Check(S.PrepareAssistant(30201,45000,True,Port,Description,Failure)=apaProxyFailed,'Proxy deadline ignored');
    S.HoldAddress('',0,100);RelayFails:=True;
    Check(S.PrepareAssistant(101,45000,False,Port,Description,Failure)=apaRelayFailed,'Relay failure ignored');
    RelayFails:=False;S.Stop(Failure);
    Check(S.PrepareAssistant(99999,45000,False,Port,Description,Failure)=apaWait,'Stopped attempt revived');
    WriteLn('PASS shared assistant path: readiness, unavailable/timeout, direct relay, proxy probe, single dial, failure and stop');
  finally RelayFails:=False;S.Free;end;
  Calls:='';
end;
var F:TFixture;S:TOverlaySession;Failure,Host:string;Port:Word;LocalPort:Integer;Raised:Boolean;
begin
  F:=TFixture.Create;
  S:=TOverlaySession.Create(@F.Withdraw,@F.BeforeLeave,TFakeNetwork);F.Session:=S;
  try
    RelayPort:=45999;TestProxyGate;TestAssistantPath;TestFallback;
    Check(not S.BeginJoin('fixture','LetsAssist-test','','','',''),'Empty key accepted');
    S.Expected:=True;S.HoldAddress('192.0.2.1',45820,100);
    Check(S.NextDialAction(30099)=odaWait,'Early timeout');
    Check(S.NextDialAction(30100)=odaTimeout,'Windows 30-second deadline lost');
    S.Expected:=False;Check(S.NextDialAction(101)=odaUnavailable,'Missing network ignored');
    S.TakeFallback(Host,Port);
    Check((Host='192.0.2.1') and (Port=45820) and (S.NextDialAction(50000)=odaWait),'Fallback repeated');
    Join(S);SetKeys(S);S.HoldAddress('192.0.2.1',45820,100);
    Check(not S.BeginJoin('','','','','',''),'Joined twice');
    S.PeerAddress:='100.64.0.2';S.PeerPort:=45820;
    Check(S.NextDialAction(101)=odaWait,'Dial before join completed');
    TFakeNetwork(S.Network).Current:=ovsJoined;S.Poll;
    Check(S.NextDialAction(30100)=odaDial,'Ready network must win at deadline like Windows');
    Check(S.PrepareRelay(LocalPort) and (LocalPort=45999),'Relay not prepared');
    Check(S.PrepareRelay(LocalPort) and (TFakeNetwork(S.Network).DialCount=1),'Prepared proxy relay started twice');
    S.DialStarted;Check(S.NextDialAction(999999)=odaWait,'Active session dialled/timed out again');
    S.Stop(Failure);
    Check((Failure='') and (Calls='create;join;relay;snapshot;leave;keys;'),'Wrong teardown order: '+Calls);
    Check((S.Keys.TechnicianKey='') and (S.Keys.TechnicianKeyId=''),'Secrets/IDs retained');
    S.Stop(Failure);Check((F.Deleted=1) and (F.Notices=1),'Double cleanup');
    { Reconnection uses a new network and no previous peer/proxy port. }
    Join(S);Check((S.PeerAddress='') and (S.PreparedPort=0),'Stale reconnect state');
    S.HoldAddress('',0,100);TFakeNetwork(S.Network).Current:=ovsFailed;
    Check((S.Poll=ovsFailed) and (S.NextDialAction(101)=odaUnavailable),'Join failure did not release wait');
    S.Stop(Failure);Check(S.NextDialAction(999999)=odaWait,'Cancelled join revived');
    Join(S);TFakeNetwork(S.Network).Current:=ovsJoined;
    S.PeerAddress:='100.64.0.2';S.PeerPort:=45820;RelayPort:=70000;
    Check(not S.PrepareRelay(LocalPort) and (LocalPort=0),'Invalid local port admitted');
    RelayPort:=45999;RelayFails:=True;
    Check(not S.PrepareRelay(LocalPort),'Relay error admitted');RelayFails:=False;
    SetKeys(S);F.RaiseNotice:=True;F.RaiseCleanup:=True;LeaveRaises:=True;S.Stop(Failure);
    Check((Pos('snapshot failure',Failure)>0) and (Pos('leave failure',Failure)>0) and
      (Pos('cleanup failure',Failure)>0),
      'Teardown errors lost');
    Check((F.Deleted=2) and (S.Network=nil) and (S.Keys.TechnicianKey=''),'Error skipped cleanup');
    F.RaiseNotice:=False;F.RaiseCleanup:=False;JoinRaises:=True;Raised:=False;
    try Join(S);except on E:Exception do Raised:=True;end;
    Check(Raised and (S.Network=nil) and not S.Expected,'Join exception retained backend');
    JoinRaises:=False;SetKeys(S);S.Stop(Failure);
    Check(F.Deleted=3,'Partial keys without network not withdrawn');
    WriteLn('PASS: shared overlay join/wait/relay, Windows timeout/fallback, cancellation, teardown order/errors and reconnect');
  finally S.Free;F.Free;end;
end.
