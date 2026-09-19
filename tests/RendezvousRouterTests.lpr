program RendezvousRouterTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,Windows,fpjson,jsonparser,LetsAssistRendezvousIntf,
 LetsAssistRendezvousClient,LetsAssistRendezvousPresence,LetsAssistRendezvousRouter,LetsAssistSettingsStore;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
type
 TSigner=class(TInterfacedObject,IRendezvousSigner)
  function DeviceKey:string;function FreshNonce:string;function SignStatement(const S:UTF8String):string;
 end;
 TFakeSocket=class(TInterfacedObject,IRendezvousSocket)
 private FLock:TRTLCriticalSection;FQueue:TStringList;FClosed:LongInt;FRelays:Integer;
 public
  ReadyPeer:Boolean;
  constructor Create;destructor Destroy;override;
  procedure Inject(const S:string);procedure SendText(const S:UTF8String);
  function ReceiveText(T:Cardinal;out S:UTF8String):TRendezvousReceive;
  procedure Close;procedure Abort;function LastError:string;function Relays:Integer;
 end;
 TFakeTransport=class(TInterfacedObject,IRendezvousTransport)
 public
  Socket:TFakeSocket;Held:IRendezvousSocket;FailOpenFlag:Boolean;Opens:LongInt;
  constructor Create(FailOpen,PeerReady:Boolean);
  function Post(const U:string;out R:UTF8String):Integer;
  function OpenSocket(const U:string):IRendezvousSocket;
  procedure Cancel;function LastError:string;
 end;
function TSigner.DeviceKey:string;begin Result:='fixture';end;
function TSigner.FreshNonce:string;begin Result:='fixture';end;
function TSigner.SignStatement(const S:UTF8String):string;begin Result:='fixture';end;
constructor TFakeSocket.Create;begin inherited Create;InitCriticalSection(FLock);FQueue:=TStringList.Create;end;
destructor TFakeSocket.Destroy;begin FQueue.Free;DoneCriticalSection(FLock);inherited Destroy;end;
procedure TFakeSocket.Inject(const S:string);begin EnterCriticalSection(FLock);try FQueue.Add(S);finally LeaveCriticalSection(FLock);end;end;
procedure TFakeSocket.SendText(const S:UTF8String);
var J:TJSONData;
begin
 J:=GetJSON(S);try
 if TJSONObject(J).Get('type','')='hello' then begin
  Inject('{"type":"registered","id":"123456789"}');
  if ReadyPeer then Inject('{"type":"peer-ready"}');
 end else begin EnterCriticalSection(FLock);try Inc(FRelays);finally LeaveCriticalSection(FLock);end;end;
 finally J.Free;end;
end;
function TFakeSocket.ReceiveText(T:Cardinal;out S:UTF8String):TRendezvousReceive;
var Deadline:QWord;
begin
 S:='';Deadline:=GetTickCount64+T;
 repeat
  if InterlockedCompareExchange(FClosed,0,0)<>0 then Exit(rrClosed);
  EnterCriticalSection(FLock);try if FQueue.Count>0 then begin S:=FQueue[0];FQueue.Delete(0);Exit(rrMessage);end;finally LeaveCriticalSection(FLock);end;
  Sleep(2);
 until GetTickCount64>=Deadline;
 Result:=rrTimeout;
end;
procedure TFakeSocket.Close;begin Abort;end;
procedure TFakeSocket.Abort;begin InterlockedExchange(FClosed,1);end;
function TFakeSocket.LastError:string;begin Result:='';end;
function TFakeSocket.Relays:Integer;begin EnterCriticalSection(FLock);try Result:=FRelays;finally LeaveCriticalSection(FLock);end;end;
constructor TFakeTransport.Create(FailOpen,PeerReady:Boolean);
begin inherited Create;FailOpenFlag:=FailOpen;Socket:=TFakeSocket.Create;Held:=Socket;Socket.ReadyPeer:=PeerReady;end;
function TFakeTransport.Post(const U:string;out R:UTF8String):Integer;begin R:='';Result:=0;end;
function TFakeTransport.OpenSocket(const U:string):IRendezvousSocket;begin InterlockedIncrement(Opens);if FailOpenFlag then Result:=nil else Result:=Held;end;
procedure TFakeTransport.Cancel;begin Socket.Abort;end;
function TFakeTransport.LastError:string;begin Result:='fixture Nostr/ntfy failure';end;
procedure Stop(var R:TRendezvousRouter);begin R.Cancel;R.WaitFor;FreeAndNil(R);end;
procedure AwaitReady(R:TRendezvousRouter);
var Started:QWord;Failure:string;
begin Started:=GetTickCount64;while R.State(Failure)<>rpsAttached do begin Sleep(10);Check(GetTickCount64-Started<2000,'not ready: '+Failure);end;end;
procedure AwaitEvent(R:TRendezvousRouter;Kind:TRendezvousEventKind);
var Started:QWord;E:TRendezvousEvent;
begin Started:=GetTickCount64;repeat if R.NextEvent(E) then begin Check(E.Kind=Kind,'wrong route event');Exit;end;Sleep(10);Check(GetTickCount64-Started<2000,'missing route event');until False;end;
procedure TestMigration;
var Dir:string;L:TStringList;D:TJSONData;
begin
 Dir:=ExtractFilePath(ParamStr(0))+'../auto-router-settings-fixture/';ForceDirectories(Dir);L:=TStringList.Create;
 try
  L.Text:='{"schemaVersion":1,"rendezvous":{"quickTunnel":"0"},"theme":{"mode":"1"}}';L.SaveToFile(Dir+'settings.json');
  EnableUnifiedSettings(Dir);L.LoadFromFile(Dir+'settings.json');D:=GetJSON(L.Text);
  try Check(TJSONObject(D).Find('rendezvous')=nil,'obsolete manual preference retained');Check(TJSONObject(D).Find('theme')<>nil,'migration lost unrelated settings');finally D.Free;end;
 finally L.Free;end;
end;
var Q,N:TFakeTransport;QI,NI:IRendezvousTransport;S:IRendezvousSigner;R:TRendezvousRouter;E:TRendezvousEvent;I:Integer;
begin
 try
 TestMigration;
 S:=TSigner.Create;
 // Proxy mode passes no Nostr transport: no tunnel creation or ntfy lookup.
 N:=TFakeTransport.Create(False,True);NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrAssistant,'',nil,NI,S,60);
 try AwaitEvent(R,rekPeerReady);Check(Pos('ntfy',R.RouteDescription)>0,'proxy did not select ntfy');finally Stop(R);end;
 // Direct assistant uses Nostr first, and never retries auth on another path.
 Q:=TFakeTransport.Create(False,True);N:=TFakeTransport.Create(False,True);QI:=Q;NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrAssistant,'',QI,NI,S,60);
 try
  AwaitEvent(R,rekPeerReady);Q.Socket.Inject('{"type":"relay","payload":"admit-offer fixture"}');AwaitEvent(R,rekEnvelope);
  Q.Socket.Inject('{"type":"error","reason":"password rejected"}');AwaitEvent(R,rekError);Sleep(100);
  Check(N.Opens=0,'authentication error caused fallback');
 finally Stop(R);end;
 // A peer-ready signal alone cannot keep an unanswered discovery pinned forever.
 Q:=TFakeTransport.Create(False,True);N:=TFakeTransport.Create(False,True);QI:=Q;NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrAssistant,'',QI,NI,S,100);
 try
  AwaitEvent(R,rekPeerReady);Sleep(300);AwaitEvent(R,rekPeerReady);
  Check(N.Opens=1,'missing admission offer prevented fallback');
 finally Stop(R);end;
 // Both a failed lookup and a reachable but unanswered Nostr endpoint fall back.
 for I:=0 to 1 do begin
  Q:=TFakeTransport.Create(I=0,False);N:=TFakeTransport.Create(False,True);QI:=Q;NI:=N;
  R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrAssistant,'',QI,NI,S,60);
  try AwaitEvent(R,rekPeerReady);R.SendEnvelope('opaque-auth');Sleep(600);
   Check((N.Socket.Relays=1) and (Q.Socket.Relays=0),'fallback mixed outbound authentication');
  finally Stop(R);end;
 end;
 // A Direct receiver must also accept a proxy peer through the ntfy standby.
 Q:=TFakeTransport.Create(False,False);N:=TFakeTransport.Create(False,False);QI:=Q;NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrReceiver,'',QI,NI,S,60);
 try
  AwaitReady(R);N.Socket.Inject('{"type":"session-request"}');AwaitEvent(R,rekSessionRequest);
  Q.Socket.Inject('{"type":"session-request"}');Q.Socket.Inject('{"type":"peer-gone"}');
  R.SendEnvelope('private-challenge');Sleep(600);
  Check((N.Socket.Relays=1) and (Q.Socket.Relays=0),'receiver broadcast challenge');
  Check(not R.NextEvent(E),'inactive peer disturbed selected session');
  N.Socket.Inject('{"type":"peer-gone"}');AwaitEvent(R,rekPeerGone);
  Q.Socket.Inject('{"type":"session-request"}');AwaitEvent(R,rekSessionRequest);
  R.SendEnvelope('new-challenge');Sleep(600);Check(Q.Socket.Relays=1,'receiver could not accept new Nostr peer');
 finally Stop(R);end;
 // Receiver startup/publish failure still leaves the ntfy listener reachable.
 Q:=TFakeTransport.Create(True,False);N:=TFakeTransport.Create(False,False);QI:=Q;NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrReceiver,'',QI,NI,S,60);
 try AwaitReady(R);Sleep(80);Check(not R.NeedsListenerRefresh,'receiver must keep both backend listeners alive');
  N.Socket.Inject('{"type":"session-request"}');AwaitEvent(R,rekSessionRequest);
 finally Stop(R);end;
 // A fallback request racing the previous Nostr disconnect is retained, but
 // an outbound response queued by the old UI event cannot cross to ntfy.
 Q:=TFakeTransport.Create(False,False);N:=TFakeTransport.Create(False,False);QI:=Q;NI:=N;
 R:=TRendezvousRouter.Create('https://fixture.invalid','123456789',rrReceiver,'',QI,NI,S,60);
 try
  AwaitReady(R);Q.Socket.Inject('{"type":"session-request"}');AwaitEvent(R,rekSessionRequest);
  N.Socket.Inject('{"type":"session-request"}');Sleep(80);
  Q.Socket.Inject('{"type":"peer-gone"}');Sleep(80);
  R.SendEnvelope('obsolete-challenge');
  AwaitEvent(R,rekPeerGone);AwaitEvent(R,rekSessionRequest);R.SendEnvelope('new-ntfy-challenge');Sleep(600);
  Check((N.Socket.Relays=1) and (Q.Socket.Relays=0),'stale exchange crossed routes');
 finally Stop(R);end;
 QI:=nil;NI:=nil;S:=nil;
 WriteLn('PASS automatic rendezvous: ntfy-only operation, Nostr preference, lookup/no-answer fallback, mixed peers, isolated authentication and cleanup.');
 except on E:Exception do begin WriteLn('FAIL: ',E.Message);Halt(1);end;end;
end.
