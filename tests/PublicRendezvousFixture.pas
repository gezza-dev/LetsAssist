unit PublicRendezvousFixture;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,fpjson,jsonparser,LetsAssistRendezvousIntf,LetsAssistHttpIntf;
function NostrFixtureTransport:IRendezvousTransport;
function FixtureTransport:IRendezvousTransport;
function UnreachableTransport:IRendezvousTransport;
procedure FixtureReorderNext;
procedure ResetFixtureRelayURLs;
function FixtureRelayURLs:string;
procedure FixtureReplayLastBye;
implementation
type
 TSocket=class(TInterfacedObject,IRendezvousSocket)
 private FQueue:TStringList;FClosed:Boolean;
 public
  Topic,Relay,Subscription:string;Nostr:Boolean;
  constructor Create(const Value:string);destructor Destroy;override;
  procedure SendText(const S:UTF8String);
  function ReceiveText(T:Cardinal;out S:UTF8String):TRendezvousReceive;
  procedure Close;procedure Abort;function LastError:string;
 end;
 TTransport=class(TInterfacedObject,IRendezvousTransport,IHttpClient)
 public
  Dead,Nostr:Boolean;
  function Post(const U:string;out R:UTF8String):Integer;
  function Send(const M,U,H:string;const B:UTF8String;out R:UTF8String):Integer;
  function OpenSocket(const U:string):IRendezvousSocket;
  procedure Cancel;function LastError:string;
 end;
var RelayURLs:TStringList;Lock:TRTLCriticalSection;Sockets:TList;Dropped,Reorder:Boolean;Held:string;DropSelect,DropSelected:Boolean;
    LastBye,LastByeTopic,LastByeRelay:string;LastByeNostr:Boolean;
procedure FixtureReplayLastBye;
var I:Integer;S:TSocket;A:TJSONArray;
begin
 EnterCriticalSection(Lock);
 try
  if LastBye='' then raise Exception.Create('No signed bye captured');
  for I:=0 to Sockets.Count-1 do begin
   S:=TSocket(Sockets[I]);
   if S.FClosed or (S.Nostr<>LastByeNostr) or (S.Topic<>LastByeTopic) then Continue;
   if LastByeNostr then begin
    if (S.Relay<>LastByeRelay) or (S.Subscription='') then Continue;
    A:=TJSONArray.Create(['EVENT',S.Subscription]);
    try A.Add(GetJSON(LastBye));S.FQueue.Add(A.AsJSON);finally A.Free;end;
   end else S.FQueue.Add(LastBye);
  end;
 finally LeaveCriticalSection(Lock);end;
end;
procedure ResetFixtureRelayURLs;
begin EnterCriticalSection(Lock);try RelayURLs.Clear;finally LeaveCriticalSection(Lock);end;end;
function FixtureRelayURLs:string;
begin EnterCriticalSection(Lock);try Result:=RelayURLs.Text;finally LeaveCriticalSection(Lock);end;end;
procedure FixtureReorderNext;
begin EnterCriticalSection(Lock);try Reorder:=True;Held:='';finally LeaveCriticalSection(Lock);end;end;
function TopicOf(const URL:string):string;
var I:Integer;
begin I:=Pos('://',URL);Result:=Copy(URL,I+3,MaxInt);I:=Pos('/',Result);Result:=Copy(Result,I+1,MaxInt);
 I:=Pos('/',Result);if I>0 then Result:=Copy(Result,1,I-1);end;
constructor TSocket.Create(const Value:string);
var O:TJSONObject;
begin inherited Create;Topic:=Value;FQueue:=TStringList.Create;
 O:=TJSONObject.Create(['event','open','topic',Topic]);try FQueue.Add(O.AsJSON);finally O.Free;end;
 EnterCriticalSection(Lock);try Sockets.Add(Self);finally LeaveCriticalSection(Lock);end;end;
destructor TSocket.Destroy;
begin EnterCriticalSection(Lock);try Sockets.Remove(Self);finally LeaveCriticalSection(Lock);end;FQueue.Free;inherited Destroy;end;
procedure TSocket.SendText(const S:UTF8String);
var D,P:TJSONData;A,E:TJSONArray;O:TJSONObject;Other:TSocket;I:Integer;Kind,Raw:string;Drop:Boolean;
begin
 if not Nostr then Exit;
 D:=GetJSON(string(S));P:=nil;
 try
  A:=D as TJSONArray;
  EnterCriticalSection(Lock);
  try
   if A.Strings[0]='REQ' then begin
    Subscription:=A.Strings[1];Topic:=(A.Objects[2].Find('#t') as TJSONArray).Strings[0];
    E:=TJSONArray.Create(['EOSE',Subscription]);try FQueue.Add(E.AsJSON);finally E.Free;end;
   end else if A.Strings[0]='EVENT' then begin
    O:=A.Objects[1];P:=GetJSON(O.Get('content',''));Kind:=(P as TJSONObject).Get('kind','');
    if Kind='bye' then begin
     LastBye:=O.AsJSON;LastByeTopic:=Topic;LastByeRelay:=Relay;LastByeNostr:=True;
    end;
    Drop:=False;
    if (Kind='select') and not DropSelect then begin DropSelect:=True;Drop:=True;end;
    if (Kind='selected') and not DropSelected then begin DropSelected:=True;Drop:=True;end;
    E:=TJSONArray.Create(['OK',O.Get('id',''),True,'']);try FQueue.Add(E.AsJSON);finally E.Free;end;
    if not Drop then for I:=0 to Sockets.Count-1 do begin
     Other:=TSocket(Sockets[I]);
     if Other.Nostr and not Other.FClosed and (Other.Relay=Relay) and (Other.Topic=Topic) and (Other.Subscription<>'') then begin
      E:=TJSONArray.Create(['EVENT',Other.Subscription]);E.Add(O.Clone);
      try Raw:=E.AsJSON;Other.FQueue.Add(Raw);Other.FQueue.Add(Raw);finally E.Free;end;
     end;
    end;
   end;
  finally LeaveCriticalSection(Lock);end;
 finally P.Free;D.Free;end;
end;
function TSocket.ReceiveText(T:Cardinal;out S:UTF8String):TRendezvousReceive;
var N:QWord;
begin
 N:=GetTickCount64+T;S:='';repeat
  EnterCriticalSection(Lock);try
   if FClosed then Exit(rrClosed);
   if FQueue.Count>0 then begin S:=UTF8String(FQueue[0]);FQueue.Delete(0);Exit(rrMessage);end;
  finally LeaveCriticalSection(Lock);end;
  Sleep(2);
 until GetTickCount64>=N;Result:=rrTimeout;
end;
procedure TSocket.Close;begin Abort;end;
procedure TSocket.Abort;begin EnterCriticalSection(Lock);try FClosed:=True;finally LeaveCriticalSection(Lock);end;end;
function TSocket.LastError:string;begin Result:='';end;
function TTransport.Post(const U:string;out R:UTF8String):Integer;begin R:='';Result:=0;end;
function TTransport.Send(const M,U,H:string;const B:UTF8String;out R:UTF8String):Integer;
var D:TJSONData;O:TJSONObject;I:Integer;Topic,Raw:string;Socket:TSocket;Drop:Boolean;
begin
 if Dead then Exit(0);
 if (M<>'POST') or (Pos('Cache: no',H)=0) or (Pos('Firebase: no',H)=0) then raise Exception.Create('Unsafe ntfy publication headers');
 Topic:=TopicOf(U);D:=GetJSON(string(B));
 try
  EnterCriticalSection(Lock);try
   Drop:=(TJSONObject(D).Get('kind','')='data') and not Dropped;if Drop then Dropped:=True;
   O:=TJSONObject.Create(['event','message','topic',Topic,'message',string(B)]);
   try Raw:=O.AsJSON;R:=UTF8String(Raw);finally O.Free;end;
   if TJSONObject(D).Get('kind','')='bye' then begin
    LastBye:=Raw;LastByeTopic:=Topic;LastByeRelay:='';LastByeNostr:=False;
   end;
   if Reorder and (TJSONObject(D).Get('kind','')='data') then begin
    if Held='' then begin Held:=Raw;Drop:=True;end
    else begin Reorder:=False;end;
   end;
   if not Drop then for I:=0 to Sockets.Count-1 do begin Socket:=TSocket(Sockets[I]);
    if (Socket.Topic=Topic) and not Socket.FClosed then begin Socket.FQueue.Add(Raw);Socket.FQueue.Add(Raw);
     if (Held<>'') and not Reorder then Socket.FQueue.Add(Held);end;
   end;
   if not Reorder then Held:='';
  finally LeaveCriticalSection(Lock);end;
 finally D.Free;end;Result:=200;
end;
function TTransport.OpenSocket(const U:string):IRendezvousSocket;
var S:TSocket;
begin
 if Nostr or Dead then begin
  EnterCriticalSection(Lock);try
   if RelayURLs.IndexOf(U)<0 then RelayURLs.Add(U);
  finally LeaveCriticalSection(Lock);end;
 end;
 if Dead then Exit(nil);
 S:=TSocket.Create(TopicOf(U));
 if Nostr then begin
  EnterCriticalSection(Lock);try S.Nostr:=True;S.Relay:=U;S.FQueue.Clear;finally LeaveCriticalSection(Lock);end;
 end;
 Result:=S;
end;
procedure TTransport.Cancel;begin end;
function TTransport.LastError:string;begin Result:='fixture unavailable';end;
function NostrFixtureTransport:IRendezvousTransport;
var T:TTransport;begin T:=TTransport.Create;T.Nostr:=True;Result:=T;end;
function FixtureTransport:IRendezvousTransport;begin Result:=TTransport.Create;end;
function UnreachableTransport:IRendezvousTransport;
var T:TTransport;begin T:=TTransport.Create;T.Dead:=True;Result:=T;end;
initialization InitCriticalSection(Lock);Sockets:=TList.Create;RelayURLs:=TStringList.Create;
finalization RelayURLs.Free;Sockets.Free;DoneCriticalSection(Lock);
end.
