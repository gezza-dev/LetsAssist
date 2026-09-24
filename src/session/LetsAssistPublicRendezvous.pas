unit LetsAssistPublicRendezvous;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,fpjson,jsonparser,LetsAssistCrypto,LetsAssistHttpIntf,LetsAssistLog,
 LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistPublicRendezvousCodec,LetsAssistNostrRelays;
type
 TPublicBackend=(pbNostr,pbNtfy);
 TPublicTransportFactory=function:IRendezvousTransport;
 TPublicRendezvousTransport=class(TInterfacedObject,IRendezvousTransport)
 private
  FLogger:TFileLogger;FCrypto:TOpaqueCryptoLibrary;FSigner:IRendezvousSigner;FBackend:TPublicBackend;
  FRole:TRendezvousRole;FID,FRelays:string;FFactory:TPublicTransportFactory;FCancelled:LongInt;
 public
  constructor Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;Backend:TPublicBackend;
    Role:TRendezvousRole;const ID:string;Factory:TPublicTransportFactory;Logger:TFileLogger=nil;const Relays:string='');
  function Post(const URL:string;out Response:UTF8String):Integer;
  function OpenSocket(const URL:string):IRendezvousSocket;
  procedure Cancel;
  function LastError:string;
 end;
implementation
type
 TPublicSocket=class;
 TChannelWorker=class(TThread)
 private
  FOwner:TPublicSocket;FLock:TRTLCriticalSection;FTransport:IRendezvousTransport;
  FPublisher:IRendezvousTransport;FSocket:IRendezvousSocket;FOut:TStringList;
  FURL,FIncoming,FOutgoing,FSecret,FSubscription:string;FReady:Boolean;FFailure:string;
  procedure SetReady(Value:Boolean;const Failure:string='');
 protected
  procedure Execute;override;
 public
  constructor Create(Owner:TPublicSocket;const URL,Incoming,Outgoing:string);
  destructor Destroy;override;
  procedure Stop;
  procedure Queue(const Raw:string);
  function Ready:Boolean;
 end;
 TPendingPacket=record Raw,ID:string;Next:QWord;Tries:Integer;Expires:Int64;end;
 TPublicSocket=class(TInterfacedObject,IRendezvousSocket)
 private
  FLogger:TFileLogger;FCrypto:TOpaqueCryptoLibrary;FSigner:IRendezvousSigner;FBackend:TPublicBackend;
  FRole:TRendezvousRole;FID,FTopic,FPeer,FAttempt,FBinding,FFailure:string;
  FFactory:TPublicTransportFactory;FLock:TRTLCriticalSection;FClosed:LongInt;
  FWorkers:array of TChannelWorker;FInbox,FEvents,FSeen,FAttempts,FReorder:TStringList;
  FSendSequence,FReceiveSequence:Int64;
  FPending:array of TPendingPacket;FRegistered,FHello:Boolean;
  FByeSent,FRelayConfirmed:Boolean;FSelectedRelay:string;
  FUnavailableSince:QWord;
  FLastActivity,FNextDiscover,FNextRequest:QWord;FDiscoveries:Integer;FWindow:QWord;
  procedure Incoming(const Raw,Source:string);
  procedure Emit(const Kind,Payload:string);
  procedure Broadcast(const Raw:string);
  function Packet(const Kind,Payload:string;Reliable:Boolean):string;
  procedure Process(const Raw,Source:string);
  procedure Maintain;
 public
  constructor Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;Backend:TPublicBackend;
    Role:TRendezvousRole;const ID:string;Factory:TPublicTransportFactory;Logger:TFileLogger=nil;const Relays:string='');
  destructor Destroy;override;
  procedure SendText(const Text:UTF8String);
  function ReceiveText(Timeout:Cardinal;out Text:UTF8String):TRendezvousReceive;
  procedure Close;
  procedure Abort;
  function LastError:string;
 end;
function BackendName(B:TPublicBackend):string;
begin if B=pbNostr then Result:='Nostr' else Result:='ntfy';end;

constructor TPublicRendezvousTransport.Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
 Backend:TPublicBackend;Role:TRendezvousRole;const ID:string;Factory:TPublicTransportFactory;Logger:TFileLogger;const Relays:string);
begin inherited Create;FLogger:=Logger;FCrypto:=C;FSigner:=Signer;FBackend:=Backend;FRole:=Role;FID:=DigitsOnly(ID);FFactory:=Factory;FRelays:=NormalizeNostrRelays(Relays);if FRelays='' then FRelays:=PROJECT_NOSTR_RELAYS;end;
function TPublicRendezvousTransport.Post(const URL:string;out Response:UTF8String):Integer;
var D:TJSONObject;
begin
 if FCancelled<>0 then Exit(0);
 D:=TJSONObject.Create(['id',PublicIdentity(FCrypto,FSigner.DeviceKey)]);
 try Response:=UTF8String(D.AsJSON);Result:=200;finally D.Free;end;
end;
function TPublicRendezvousTransport.OpenSocket(const URL:string):IRendezvousSocket;
begin Result:=nil;if FCancelled=0 then Result:=TPublicSocket.Create(FCrypto,FSigner,FBackend,FRole,FID,FFactory,FLogger,FRelays);end;
procedure TPublicRendezvousTransport.Cancel;begin InterlockedExchange(FCancelled,1);end;
function TPublicRendezvousTransport.LastError:string;begin Result:='Public rendezvous unavailable';end;

constructor TChannelWorker.Create(Owner:TPublicSocket;const URL,Incoming,Outgoing:string);
begin
 inherited Create(True);FreeOnTerminate:=False;InitCriticalSection(FLock);FOut:=TStringList.Create;
 FOwner:=Owner;FURL:=URL;FIncoming:=Incoming;FOutgoing:=Outgoing;
 FSecret:=BytesHex(Owner.FCrypto.RandomBytes(32));FSubscription:=Copy(FSecret,1,16);Start;
end;
destructor TChannelWorker.Destroy;
begin FOut.Free;SecureClearString(FSecret);DoneCriticalSection(FLock);inherited Destroy;end;
procedure TChannelWorker.Stop;
begin
 Terminate;EnterCriticalSection(FLock);
 try if Assigned(FTransport) then FTransport.Cancel;if Assigned(FPublisher) then FPublisher.Cancel;
  if Assigned(FSocket) then FSocket.Abort;
 finally LeaveCriticalSection(FLock);end;
end;
procedure TChannelWorker.SetReady(Value:Boolean;const Failure:string);
begin
 EnterCriticalSection(FLock);try FReady:=Value;if Failure<>'' then FFailure:=Failure;finally LeaveCriticalSection(FLock);end;
 if Assigned(FOwner.FLogger) and (Value or (Failure<>'')) then
  FOwner.FLogger.Log(llInfo,BackendName(FOwner.FBackend)+' channel '+FURL+': '+BoolToStr(Value,True)+' '+Failure);
end;
function TChannelWorker.Ready:Boolean;
begin EnterCriticalSection(FLock);try Result:=FReady;finally LeaveCriticalSection(FLock);end;end;
procedure TChannelWorker.Queue(const Raw:string);
begin EnterCriticalSection(FLock);try if FOut.Count<32 then FOut.Add(Raw);finally LeaveCriticalSection(FLock);end;end;

procedure TChannelWorker.Execute;
var T,P:IRendezvousTransport;S:IRendezvousSocket;HTTP:IHttpClient;Raw,Response:UTF8String;
 D,E:TJSONData;O:TJSONObject;A:TJSONArray;Kind,Body:string;Code,I,Backoff:Integer;Deadline:QWord;N:Int64;
begin
 while not Terminated do begin
  T:=nil;P:=nil;S:=nil;HTTP:=nil;Backoff:=20;
  try
   try
    T:=FOwner.FFactory();P:=FOwner.FFactory();
    EnterCriticalSection(FLock);try FTransport:=T;FPublisher:=P;if Terminated then begin T.Cancel;P.Cancel;end;finally LeaveCriticalSection(FLock);end;
    if Terminated then Break;
    if FOwner.FBackend=pbNostr then S:=T.OpenSocket(FURL)
    else S:=T.OpenSocket(FURL+'/'+FIncoming+'/ws');
    if not Assigned(S) then raise Exception.Create('Subscription connection failed');
    EnterCriticalSection(FLock);try FSocket:=S;if Terminated then S.Abort;finally LeaveCriticalSection(FLock);end;
    if FOwner.FBackend=pbNostr then begin
     O:=TJSONObject.Create;O.Add('kinds',TJSONArray.Create([29382]));O.Add('#t',TJSONArray.Create([FOwner.FTopic]));O.Add('limit',0);
     A:=TJSONArray.Create;A.Add('REQ');A.Add(FSubscription);A.Add(O);try S.SendText(UTF8String(A.AsJSON));finally A.Free;end;
    end;
    Deadline:=GetTickCount64+12000;
    while not Terminated do begin
     if not Ready and (GetTickCount64>Deadline) then raise Exception.Create('Subscription confirmation timed out');
     Raw:='';
     if Ready then begin
      EnterCriticalSection(FLock);try if FOut.Count>0 then begin Raw:=UTF8String(FOut[0]);FOut.Delete(0);end;finally LeaveCriticalSection(FLock);end;
      if Raw<>'' then begin
       D:=GetJSON(string(Raw));try N:=TJSONObject(D).Get('expires',Int64(0));finally D.Free;end;
       if N>PublicSeconds then begin
        if FOwner.FBackend=pbNostr then begin
         O:=CryptoJSON(FOwner.FCrypto,TJSONObject.Create(['op','sign','secret',FSecret,'topic',FOwner.FTopic,'content',string(Raw),'now',PublicSeconds,'expires',N]));
         A:=TJSONArray.Create;A.Add('EVENT');A.Add(O);try S.SendText(UTF8String(A.AsJSON));finally A.Free;end;
         if S.LastError<>'' then raise Exception.Create('Relay send failed');
        end else begin
         if not Supports(P,IHttpClient,HTTP) then raise Exception.Create('HTTP transport unavailable');
         Code:=HTTP.Send('POST',FURL+'/'+FOutgoing,'Content-Type: text/plain; charset=utf-8'+#13#10+'Cache: no'+#13#10+'Firebase: no',Raw,Response);
         if Code<>200 then begin
          if (Code=401) or (Code=403) or (Code=429) then Backoff:=600;
          raise Exception.CreateFmt('ntfy POST HTTP %d',[Code]);
         end;
        end;
       end;
      end;
     end;
     case S.ReceiveText(50,Raw) of
      rrClosed:raise Exception.Create('Subscription closed');
      rrTimeout:Continue;
     end;
     D:=nil;
     try
      try
       if Length(Raw)>16384 then Continue;D:=GetJSON(string(Raw));
       if FOwner.FBackend=pbNostr then begin
        if not(D is TJSONArray) or (D.Count<2) then Continue;A:=TJSONArray(D);Kind:=A.Strings[0];
        if (Kind='EOSE') and (A.Strings[1]=FSubscription) then SetReady(True)
        else if (Kind='AUTH') or (Kind='CLOSED') then raise Exception.Create('Relay requires authentication or closed subscription')
        else if (Kind='OK') and (A.Count>=3) and not A.Booleans[2] then begin
         Backoff:=100;raise Exception.Create('Relay rejected publication');
        end
        else if (Kind='EVENT') and (A.Count=3) and (A.Strings[1]=FSubscription) then begin
         O:=TJSONObject.Create(['op','verify','topic',FOwner.FTopic,'now',PublicSeconds]);O.Add('event',A.Items[2].Clone);
         E:=CryptoJSON(FOwner.FCrypto,O);try Body:=TJSONObject(E).Get('content','');finally E.Free;end;FOwner.Incoming(Body,FURL);
        end;
       end else begin
        if not(D is TJSONObject) then Continue;O:=TJSONObject(D);if O.Get('topic','')<>FIncoming then Continue;
        Kind:=O.Get('event','');if Kind='open' then SetReady(True)
        else if (Kind='message') and (O.Find('attachment')=nil) then FOwner.Incoming(O.Get('message',''),FURL);
       end;
      except on E:ELetsAssistCrypto do ;on E:EJSON do ;end;
     finally D.Free;end;
    end;
   except on E:Exception do SetReady(False,E.Message);end;
  finally
   SetReady(False);if Assigned(S) then S.Abort;
   EnterCriticalSection(FLock);try FSocket:=nil;FTransport:=nil;FPublisher:=nil;FOut.Clear;finally LeaveCriticalSection(FLock);end;
   S:=nil;T:=nil;P:=nil;HTTP:=nil;
  end;
  for I:=1 to Backoff do begin if Terminated then Break;Sleep(100);end;
 end;
end;

constructor TPublicSocket.Create(C:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;Backend:TPublicBackend;
 Role:TRendezvousRole;const ID:string;Factory:TPublicTransportFactory;Logger:TFileLogger;const Relays:string);
var I:Integer;A,B,Base:string;L:TStringList;
begin
 inherited Create;InitCriticalSection(FLock);FInbox:=TStringList.Create;FEvents:=TStringList.Create;FSeen:=TStringList.Create;FAttempts:=TStringList.Create;FReorder:=TStringList.Create;
 FLogger:=Logger;FCrypto:=C;FSigner:=Signer;FBackend:=Backend;FRole:=Role;FID:=ID;FFactory:=Factory;FTopic:=PublicTopic(C,ID);
 if (Length(ID)<>12) or ((Role=rrReceiver) and (PublicIdentity(C,Signer.DeviceKey)<>ID)) then raise Exception.Create('Invalid public rendezvous identity');
 if Role=rrAssistant then FAttempt:=Signer.FreshNonce;
 if Backend=pbNostr then begin
  L:=TStringList.Create;
  try
   L.Text:=NormalizeNostrRelays(Relays);if L.Count=0 then L.Text:=PROJECT_NOSTR_RELAYS;
   SetLength(FWorkers,L.Count);for I:=0 to L.Count-1 do FWorkers[I]:=TChannelWorker.Create(Self,RelayTransportURL(L[I]),'','');
  finally L.Free;end;
 end
 else begin
  Base:='la-v1-'+Copy(FTopic,1,32);A:=Base+'-assisted';B:=Base+'-technician';
  if Role=rrAssistant then begin A:=Base+'-technician';B:=Base+'-assisted';end;
  SetLength(FWorkers,1);FWorkers[0]:=TChannelWorker.Create(Self,'https://ntfy.sh',A,B);
 end;
end;
destructor TPublicSocket.Destroy;
var W:TChannelWorker;
begin Close;for W in FWorkers do if Assigned(W) then begin W.WaitFor;W.Free;end;
 FInbox.Free;FEvents.Free;FSeen.Free;FAttempts.Free;FReorder.Free;DoneCriticalSection(FLock);inherited Destroy;end;
procedure TPublicSocket.Incoming(const Raw,Source:string);
begin
 if Length(Raw)>4096 then Exit;EnterCriticalSection(FLock);
 try if FInbox.Count<256 then FInbox.Add(Source+#9+Raw);finally LeaveCriticalSection(FLock);end;
end;
procedure TPublicSocket.Emit(const Kind,Payload:string);
var O:TJSONObject;
begin
 O:=TJSONObject.Create(['type',Kind,'payload',Payload,'reason',Payload,'id',FID,'binding',FBinding]);
 try if FEvents.Count<128 then FEvents.Add(O.AsJSON);finally O.Free;end;
end;
procedure TPublicSocket.Broadcast(const Raw:string);
var W:TChannelWorker;
begin for W in FWorkers do if W.Ready and ((FSelectedRelay='') or (W.FURL=FSelectedRelay)) then W.Queue(Raw);end;
function TPublicSocket.Packet(const Kind,Payload:string;Reliable:Boolean):string;
var P:TPublicPacket;I:Integer;
begin
 P:=Default(TPublicPacket);P.Topic:=FTopic;P.Attempt:=FAttempt;P.Sender:=FSigner.DeviceKey;P.Recipient:=FPeer;
 P.MessageID:=FSigner.FreshNonce;P.Kind:=Kind;P.Payload:=Payload;P.Expires:=PublicSeconds+90;
 if Kind='data' then begin Inc(FSendSequence);P.Sequence:=FSendSequence;end;
 Result:=string(EncodePublicPacket(P,FSigner));Broadcast(Result);
 if Assigned(FLogger) then FLogger.Log(llDebug,Format('%s rendezvous TX kind=%s seq=%d bytes=%d',[BackendName(FBackend),Kind,P.Sequence,Length(Result)]));
 if Reliable then begin
  if Length(FPending)>=32 then raise Exception.Create('Rendezvous send queue full');
  I:=Length(FPending);SetLength(FPending,I+1);FPending[I].Raw:=Result;FPending[I].ID:=P.MessageID;
  FPending[I].Next:=GetTickCount64+4000;FPending[I].Tries:=1;FPending[I].Expires:=P.Expires;
 end;
end;
procedure TPublicSocket.Process(const Raw,Source:string);
var P:TPublicPacket;I,J:Integer;NowTick:QWord;
begin
 if not DecodePublicPacket(FCrypto,Raw,FTopic,P) or (P.Sender=FSigner.DeviceKey) then Exit;
 if (P.Recipient<>'') and (P.Recipient<>FSigner.DeviceKey) then Exit;
 NowTick:=GetTickCount64;
 if (FRole=rrReceiver) and (P.Kind='discover') and (P.Recipient='') then begin
  if (P.Attempt<>FAttempt) and (FAttempts.IndexOf(P.Attempt)>=0) then Exit;
  if (FPeer=P.Sender) and (P.Attempt<>FAttempt) then begin
   Emit('peer-gone','');FPeer:='';FSelectedRelay:='';FRelayConfirmed:=False;FSeen.Clear;FReorder.Clear;FSendSequence:=0;FReceiveSequence:=0;SetLength(FPending,0);
  end;
  if (FPeer<>'') and ((P.Attempt<>FAttempt) or (P.Sender<>FPeer)) then Exit;
  if FPeer='' then begin
   if NowTick-FWindow>60000 then begin FWindow:=NowTick;FDiscoveries:=0;end;
   if (FDiscoveries>=6) or (NowTick<FNextRequest) then Exit;Inc(FDiscoveries);FNextRequest:=NowTick+1000;
   if FAttempts.Count>=512 then Exit;
   FSeen.Clear;FReorder.Clear;FSendSequence:=0;FReceiveSequence:=0;SetLength(FPending,0);
   FAttempts.AddObject(P.Attempt,TObject(PtrUInt(P.Expires)));FPeer:=P.Sender;FAttempt:=P.Attempt;FLastActivity:=NowTick;
   FBinding:=PublicBinding(BackendName(FBackend),FTopic,FAttempt,FSigner.DeviceKey,FPeer);
   Packet('ready','',True);if FBackend=pbNtfy then Emit('session-request','');
  end;
  Exit;
 end;
 if (FRole=rrAssistant) and (P.Kind='ready') and (P.Attempt=FAttempt) then begin
  if PublicIdentity(FCrypto,P.Sender)<>FID then Exit;
  if (FPeer<>'') and (FPeer<>P.Sender) then begin FFailure:='Ambiguous public identity';Emit('error',FFailure);InterlockedExchange(FClosed,1);Exit;end;
  if FPeer='' then begin
   FPeer:=P.Sender;
   if FBackend=pbNostr then begin
    FSelectedRelay:=Source;
    FBinding:=PublicBinding('Nostr|'+FSelectedRelay,FTopic,FAttempt,FPeer,FSigner.DeviceKey);
    Packet('select',FSelectedRelay,True);
   end else begin
    FBinding:=PublicBinding(BackendName(FBackend),FTopic,FAttempt,FPeer,FSigner.DeviceKey);Emit('peer-ready','');
   end;
  end;
 end;
 if (FPeer='') or (P.Sender<>FPeer) or (P.Attempt<>FAttempt) then Exit;
 if FBackend=pbNostr then begin
  { A signed selection must arrive on that same relay. Bind admission to its
    URL so peers cannot silently authenticate through different channels. }
  if (FSelectedRelay<>'') and (Source<>FSelectedRelay) then Exit;
  if (FRole=rrReceiver) and (P.Kind='select') and (P.Payload=Source) and (FSelectedRelay='') then begin
   FSelectedRelay:=Source;FRelayConfirmed:=True;SetLength(FPending,0);
   FBinding:=PublicBinding('Nostr|'+FSelectedRelay,FTopic,FAttempt,FSigner.DeviceKey,FPeer);
   Packet('selected',FSelectedRelay,True);Emit('session-request','');
   if Assigned(FLogger) then FLogger.Log(llInfo,'Nostr selected relay: '+FSelectedRelay);
  end;
  if (FRole=rrAssistant) and (P.Kind='selected') and (P.Payload=FSelectedRelay) and not FRelayConfirmed then begin
   FRelayConfirmed:=True;Emit('peer-ready','');
   if Assigned(FLogger) then FLogger.Log(llInfo,'Nostr selected relay: '+FSelectedRelay);
  end;
  if (P.Kind='data') and not FRelayConfirmed then Exit;
 end;
 FLastActivity:=NowTick;
 if P.Kind='ack' then begin
  for I:=High(FPending) downto 0 do if FPending[I].ID=P.Payload then begin
   for J:=I to High(FPending)-1 do FPending[J]:=FPending[J+1];SetLength(FPending,Length(FPending)-1);
  end;Exit;
 end;
 if (P.Kind='data') and (P.Sequence>FReceiveSequence+1) then begin
  if (P.Sequence<=FReceiveSequence+32) and (FReorder.Count<32) then FReorder.Values[IntToStr(P.Sequence)]:=Raw;
  Exit;
 end;
 I:=FSeen.IndexOf(P.MessageID);
 if I>=0 then begin
  if ((P.Kind='data') or (P.Kind='ready') or (P.Kind='select') or (P.Kind='selected')) and (NowTick-PtrUInt(FSeen.Objects[I])>=1000) then begin
   Packet('ack',P.MessageID,False);FSeen.Objects[I]:=TObject(PtrUInt(NowTick));
  end;Exit;
 end;
 if (P.Kind='data') and (P.Sequence<=FReceiveSequence) then Exit;
 if FSeen.Count>=512 then Exit;FSeen.AddObject(P.MessageID,TObject(PtrUInt(NowTick)));
 if (P.Kind='data') or (P.Kind='ready') or (P.Kind='select') or (P.Kind='selected') then Packet('ack',P.MessageID,False);
 if P.Kind='data' then begin Inc(FReceiveSequence);Emit('relay',P.Payload);end
 else if P.Kind='bye' then begin
  Emit('peer-gone','');FPeer:='';FSelectedRelay:='';FRelayConfirmed:=False;FAttempt:='';FBinding:='';FSeen.Clear;FReorder.Clear;FSendSequence:=0;FReceiveSequence:=0;SetLength(FPending,0);
  if FRole=rrAssistant then InterlockedExchange(FClosed,1);
 end;
end;
procedure TPublicSocket.Maintain;
var W:TChannelWorker;Available:Boolean;I:Integer;N:QWord;
begin
 Available:=False;for W in FWorkers do if (FSelectedRelay='') or (W.FURL=FSelectedRelay) then Available:=Available or W.Ready;N:=GetTickCount64;
 if Available then FUnavailableSince:=0
 else if FRegistered then begin
  if FUnavailableSince=0 then FUnavailableSince:=N;
  if N-FUnavailableSince>=5000 then begin FFailure:='All '+BackendName(FBackend)+' subscriptions disconnected';InterlockedExchange(FClosed,1);end;
 end;
 for I:=FAttempts.Count-1 downto 0 do if PtrUInt(FAttempts.Objects[I])<=QWord(PublicSeconds) then FAttempts.Delete(I);
 if Available and FHello and not FRegistered then begin FRegistered:=True;Emit('registered','');end;
 if Available and FRegistered and (FRole=rrAssistant) and (FPeer='') and (N>=FNextDiscover) then begin Packet('discover','',False);FNextDiscover:=N+4000;end;
 if (FPeer<>'') and (N-FLastActivity>120000) then begin
  Emit('peer-gone','');FPeer:='';FSelectedRelay:='';FRelayConfirmed:=False;FBinding:='';SetLength(FPending,0);FSeen.Clear;FReorder.Clear;FSendSequence:=0;FReceiveSequence:=0;
 end;
 for I:=High(FPending) downto 0 do if Available and (N>=FPending[I].Next) then begin
  if (FPending[I].Expires<=PublicSeconds) or (FPending[I].Tries>=5) then begin
   FFailure:='Public rendezvous delivery timed out';Emit('peer-gone','');SetLength(FPending,0);FPeer:='';FSelectedRelay:='';FRelayConfirmed:=False;Break;
  end;
  Broadcast(FPending[I].Raw);Inc(FPending[I].Tries);FPending[I].Next:=N+4000;
 end;
end;
procedure TPublicSocket.SendText(const Text:UTF8String);
var D:TJSONData;Kind:string;
begin
 if FClosed<>0 then Exit;D:=GetJSON(string(Text));
 try if not(D is TJSONObject) then Exit;Kind:=TJSONObject(D).Get('type','');
  if Kind='hello' then FHello:=True else if (Kind='relay') and (FPeer<>'') then Packet('data',TJSONObject(D).Get('payload',''),True);
 finally D.Free;end;
end;
function TPublicSocket.ReceiveText(Timeout:Cardinal;out Text:UTF8String):TRendezvousReceive;
var Deadline:QWord;Raw,Source:string;I,P:Integer;
begin
 Text:='';Deadline:=GetTickCount64+Timeout;
 repeat
  if FClosed<>0 then Exit(rrClosed);
  for I:=1 to 32 do begin
   Raw:='';EnterCriticalSection(FLock);try if FInbox.Count>0 then begin Raw:=FInbox[0];FInbox.Delete(0);end;finally LeaveCriticalSection(FLock);end;
   if Raw='' then Break;P:=Pos(#9,Raw);Source:=Copy(Raw,1,P-1);Delete(Raw,1,P);Process(Raw,Source);
  end;
  for I:=1 to 32 do begin
   Raw:=FReorder.Values[IntToStr(FReceiveSequence+1)];if Raw='' then Break;
   FReorder.Delete(FReorder.IndexOfName(IntToStr(FReceiveSequence+1)));Process(Raw,FSelectedRelay);
  end;
  Maintain;
  if FEvents.Count>0 then begin Text:=UTF8String(FEvents[0]);FEvents.Delete(0);Exit(rrMessage);end;
  if FClosed<>0 then Exit(rrClosed);
  if GetTickCount64>=Deadline then Exit(rrTimeout);Sleep(10);
 until False;
end;
procedure TPublicSocket.Close;
var W:TChannelWorker;
begin
 InterlockedExchange(FClosed,1);
 if not FByeSent then begin
  FByeSent:=True;
  if (FPeer<>'') and Assigned(FSigner) then begin
   try Packet('bye','',False);Sleep(1000);except end;
  end;
 end;
 for W in FWorkers do if Assigned(W) then W.Stop;
end;
procedure TPublicSocket.Abort;
var W:TChannelWorker;
begin
 InterlockedExchange(FClosed,1);
 { Cancel every relay now, rather than waiting for socket destruction to reach
   it. Stop is idempotent and only signals the native synchronous transports;
   never close a WinHTTP request handle from a competing thread. }
 for W in FWorkers do if Assigned(W) then W.Stop;
end;
function TPublicSocket.LastError:string;begin Result:=FFailure;end;
end.
