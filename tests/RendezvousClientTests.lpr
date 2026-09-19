program RendezvousClientTests;

{$mode objfpc}{$H+}

{ The rendezvous conversation, driven without a network.

  The transport is a stand-in that records what was sent and replays what it
  is told to; the signing is real, because a signature the crypto library did
  not make would prove nothing about the statements this unit builds. What is
  under test is the conversation: the statements, the claim, the attachment,
  and what the client makes of each thing the rendezvous can say. }

uses
  Classes,
  LetsAssistCrypto,
  LetsAssistDeviceSigner,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,
  LetsAssistRendezvousPresence,
  LetsAssistRetiringThreads,
  LetsAssistRendezvousIdentity,
  Windows,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var DestroyedTransports: Integer;

type
  { A socket that says what it was told to say, in order. }
  TStandInSocket = class(TInterfacedObject, IRendezvousSocket)
  public
    Sent: TStringList;
    Scripted: TStringList;
    Closed: Boolean;
    Failure: string;
    constructor Create;
    destructor Destroy; override;
    procedure SendText(const AText: UTF8String);
    function ReceiveText(ATimeoutMilliseconds: Cardinal;
      out AText: UTF8String): TRendezvousReceive;
    procedure Close;
    procedure Abort;
    function LastError: string;
  end;

  TStandInTransport = class(TInterfacedObject, IRendezvousTransport)
  public
    LastUrl: string;
    PostStatus: Integer;
    PostBody: UTF8String;
    Socket: TStandInSocket;
    SocketInterface: IRendezvousSocket;
    RefuseSocket: Boolean;
    Cancelled: LongInt;
    DelayOpen: Boolean;
    DelayPost: Boolean;
    PostCount: LongInt;
    OpenCount: LongInt;
    constructor Create;
    destructor Destroy; override;
    function Post(const AUrl: string; out AResponse: UTF8String): Integer;
    function OpenSocket(const AUrl: string): IRendezvousSocket;
    procedure Cancel;
    function LastError: string;
  end;

constructor TStandInSocket.Create;
begin
  inherited Create;
  Sent := TStringList.Create;
  Scripted := TStringList.Create;
end;

destructor TStandInSocket.Destroy;
begin
  Sent.Free;
  Scripted.Free;
  inherited Destroy;
end;

procedure TStandInSocket.SendText(const AText: UTF8String);
begin
  Sent.Add(string(AText));
end;

function TStandInSocket.ReceiveText(ATimeoutMilliseconds: Cardinal;
  out AText: UTF8String): TRendezvousReceive;
begin
  AText := '';
  { A closed socket delivers nothing further. The real one behaves this way
    because closing it is the documented way to interrupt a read that has no
    deadline: the pending receive returns cancelled and the reader ends. A
    stand-in that went on politely timing out would let a test believe a
    connection could be stopped when it could not. }
  if Closed then
  begin
    Result := rrClosed;
    Exit;
  end;
  if Failure <> '' then
  begin
    Result := rrClosed;
    Exit;
  end;
  if Scripted.Count = 0 then
  begin
    Sleep(10);
    Result := rrTimeout;
    Exit;
  end;
  AText := UTF8String(Scripted[0]);
  Scripted.Delete(0);
  Result := rrMessage;
end;

procedure TStandInSocket.Close;
begin
  Closed := True;
end;

procedure TStandInSocket.Abort;
begin
  { Nothing polite to skip here; what matters to a test is that both ways of
    ending a socket end it. }
  Closed := True;
end;

function TStandInSocket.LastError: string;
begin
  Result := Failure;
end;

constructor TStandInTransport.Create;
begin
  inherited Create;
  Socket := TStandInSocket.Create;
  SocketInterface := Socket;
  PostStatus := 200;
  PostBody := '{"id":"366193035"}';
end;

destructor TStandInTransport.Destroy;
begin
  Inc(DestroyedTransports);
  inherited Destroy;
end;

function TStandInTransport.Post(const AUrl: string;
  out AResponse: UTF8String): Integer;
begin
  InterlockedIncrement(PostCount);
  if DelayPost then Sleep(2500);
  LastUrl := AUrl;
  AResponse := PostBody;
  Result := PostStatus;
end;

function TStandInTransport.OpenSocket(const AUrl: string): IRendezvousSocket;
begin
  InterlockedIncrement(OpenCount);
  if DelayOpen then Sleep(2500);
  LastUrl := AUrl;
  if RefuseSocket then
    Result := nil
  else
    Result := SocketInterface;
end;

procedure TStandInTransport.Cancel;
begin
  InterlockedExchange(Cancelled, 1);
end;

function TStandInTransport.LastError: string;
begin
  Result := 'stand-in transport';
end;

function Contains(const AHaystack, ANeedle: string): Boolean;
begin
  Result := Pos(ANeedle, AHaystack) > 0;
end;

procedure CheckPresence(ASigner: IRendezvousSigner; const AReply: string;
  AExpected: TRendezvousPresenceState; ACheckRetry: Boolean);
var Transport: TStandInTransport; Held: IRendezvousTransport;
  Presence: TRendezvousPresence; Failure: string; Started: QWord;
begin
  Transport := TStandInTransport.Create;
  Held := Transport;
  if AReply <> '' then Transport.Socket.Scripted.Add(AReply);
  Presence := TRendezvousPresence.Create('https://example.invalid',
    '366193035', rrReceiver, '', Held, ASigner);
  try
    Started := GetTickCount64;
    repeat
      Sleep(10);
    until ((InterlockedCompareExchange(Transport.OpenCount, 0, 0) > 0) and
      (Presence.State(Failure) = AExpected)) or
      (GetTickCount64 - Started > 2000);
    Check(Presence.State(Failure) = AExpected, 'Incorrect registration state');
    Sleep(300);
    Check(Presence.State(Failure) = AExpected, 'Unconfirmed presence became attached');
    if ACheckRetry then
    begin
      Check(InterlockedCompareExchange(Transport.OpenCount, 0, 0) = 1,
        'Refused registration retried without backoff');
      repeat Sleep(20);
      until (InterlockedCompareExchange(Transport.OpenCount, 0, 0) >= 2) or
        (GetTickCount64 - Started > 6500);
      Check(InterlockedCompareExchange(Transport.OpenCount, 0, 0) >= 2,
        'Refused registration was never retried');
      Check(GetTickCount64 - Started >= 4900, 'Registration backoff was too short');
    end;
  finally
    Presence.Terminate;
    Presence.Cancel;
    Presence.WaitFor;
    Presence.Free;
  end;
end;

procedure CheckCancelledOpen(ASigner: IRendezvousSigner);
var Transport: TStandInTransport; Held: IRendezvousTransport;
  Presence: TRendezvousPresence; Retiring: TRetiringThreads;
  Started, CancelStarted: QWord; I: Integer;
  Client: TRendezvousClient;
begin
  Retiring := TRetiringThreads.Create;
  try
    for I := 1 to 3 do
    begin
      Transport := TStandInTransport.Create;
      Transport.DelayOpen := True;
      Held := Transport;
      Presence := TRendezvousPresence.Create('https://example.invalid',
        '366193035', rrReceiver, '', Held, ASigner);
      Retiring.Add(Presence);
      Started := GetTickCount64;
      while (InterlockedCompareExchange(Transport.OpenCount, 0, 0) = 0) and
        (GetTickCount64 - Started < 2000) do Sleep(1);
      Presence.Cancel;
      CancelStarted := GetTickCount64;
      Check(Retiring.Pending = 1, 'Pending connection lost its owner');
      Check(GetTickCount64 - CancelStarted < 100,
        'Shutdown polling blocked the UI thread');
      Sleep(1600);
      Check(Retiring.Pending = 1, 'Old timeout abandoned pending worker');
      repeat Sleep(10);
      until (Retiring.Pending = 0) or (GetTickCount64 - Started > 5000);
      Check(Retiring.Pending = 0, 'Cancelled worker did not finish');
      Check(Transport.Socket.Sent.Count = 0, 'Hello sent after cancelled open');
      Check(Transport.Socket.Closed, 'Late socket was not aborted');
      Check(Transport.OpenCount = 1, 'Cancelled presence reconnected');
      Check(Transport.Cancelled = 1, 'Cancellation did not reach transport');
    end;
    Transport := TStandInTransport.Create;
    Held := Transport;
    Client := TRendezvousClient.Create('https://example.invalid', Held, ASigner);
    try
      Client.CancelReceive;
      Check(not Client.OpenSession('366193035', rrReceiver, ''),
        'Cancelled client opened a session');
      Check(Transport.OpenCount = 0, 'Cancelled client started network work');
    finally Client.Free; end;
  finally Retiring.Free; end;
  WriteLn('Cancel during pending open, repeated retirement and no late hello: OK');
end;

procedure CheckIdentityCleanup(ASigner: IRendezvousSigner);
var Transport: TStandInTransport; Held: IRendezvousTransport;
  Task: TRendezvousIdentityTask; Started: QWord; BeforeDestroyed: Integer;
  CancelledRun: Boolean;
  ID,Failure:string;
begin
  for CancelledRun := False to True do
  begin
    BeforeDestroyed := DestroyedTransports;
    Transport := TStandInTransport.Create;
    Held := Transport;
    Transport.DelayPost := CancelledRun;
    if CancelledRun then Transport.PostStatus := 403;
    Task := TRendezvousIdentityTask.Create('https://example.invalid',
      '366193035', Held, ASigner);
    try
      Started := GetTickCount64;
      if CancelledRun then Task.Cancel;
      while not Task.Finished and (GetTickCount64 - Started < 5000) do Sleep(10);
      Check(Task.Finished, 'Identity task did not finish');
      Check((Transport.PostCount = 0) and (Transport.OpenCount = 0),
        'Local identity derivation unexpectedly accessed a server');
      if not CancelledRun then begin
        Check(Task.Outcome(ID,Failure)=riAssigned,'Local identity derivation failed');
        Check(Length(ID)=12,'Local identity is not twelve digits');
      end;
    finally Task.WaitFor; Task.Free; end;
    Held := nil;
    Check(DestroyedTransports = BeforeDestroyed + 1,
      'Identity early return retained its client/transport');
  end;
  WriteLn('Local identity success/cancellation release transports without network requests: OK');
end;

procedure Run(const ACryptoLibrary: string);
var
  Client: TRendezvousClient;
  Crypto: TOpaqueCryptoLibrary;
  Event: TRendezvousEvent;
  Public_: TBytes;
  Secret: TBytes;
  Signer: IRendezvousSigner;
  SignerObject: TLetsAssistDeviceSigner;
  Transport: TStandInTransport;
  TransportInterface: IRendezvousTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(ACryptoLibrary);
  try
    CreateDeviceSigningKey(Crypto, Secret, Public_);
    SignerObject := TLetsAssistDeviceSigner.Create(Crypto, Secret);
    Signer := SignerObject;
    CheckCancelledOpen(Signer);
    CheckIdentityCleanup(Signer);
    CheckPresence(Signer, '', rpsConnecting, False);
    CheckPresence(Signer, '{"type":"registered","id":"366193035"}',
      rpsAttached, False);
    CheckPresence(Signer, '{"type":"error","reason":"receiver already present"}',
      rpsWaiting, True);
    Check(SignerObject.DeviceKey = BytesToBase64(Public_),
      'The signer did not present the public half of its own key');

    Transport := TStandInTransport.Create;
    TransportInterface := Transport;
    Client := TRendezvousClient.Create('https://rendezvous.letsassist.net/',
      TransportInterface, Signer);
    try
      { A machine with no identity signs for "new", because it cannot name
        what it has not been given. }
      Check(Client.ClaimIdentity('') = icAssigned,
        'A first identity was not claimed: ' + Client.LastError);
      Check(Client.Identity = '366193035',
        'The assigned identity was not taken from the answer');
      Check(Contains(Transport.LastUrl, '/identity?'),
        'The claim did not go to the identity endpoint: ' + Transport.LastUrl);
      Check(Contains(Transport.LastUrl, 'deviceKey=') and
        Contains(Transport.LastUrl, 'signature=') and
        Contains(Transport.LastUrl, 'nonce=') and
        Contains(Transport.LastUrl, 'issuedAt='),
        'The claim carried no signed statement: ' + Transport.LastUrl);
      Check(not Contains(Transport.LastUrl, '&id='),
        'A machine with no identity asked for a particular one');
      { Base64 is full of characters that mean something else in a query
        string, and an unencoded one silently changes the statement that the
        rendezvous then rebuilds and fails to verify. The equals signs that
        remain are the ones separating each name from its value. }
      Check(not Contains(Transport.LastUrl, '+'),
        'The query carried an unencoded plus: ' + Transport.LastUrl);
      Check(Contains(Transport.LastUrl, '%3D'),
        'Base64 padding was not encoded: ' + Transport.LastUrl);

      { A machine that holds one names it, which is what binds the signature
        to that identity. }
      Check(Client.ClaimIdentity('366193035') = icAssigned,
        'A held identity was not reclaimed: ' + Client.LastError);
      Check(Contains(Transport.LastUrl, 'id=366193035'),
        'The reclaim did not name the identity: ' + Transport.LastUrl);

      Transport.PostStatus := 403;
      Transport.PostBody := '{"error":"no identity available"}';
      Check(Client.ClaimIdentity('') = icRefused,
        'A refused claim was reported as success');
      Check(Contains(Client.LastError, '403'),
        'A refusal did not carry its status: ' + Client.LastError);

      { The three kinds of no, told apart.

        A machine that is refused should ask for a different number; a machine
        that is merely asking too often must keep the one it has, because that
        number is written on a note beside somebody's screen. Reading "too
        many requests" as "you may not have this number" is how it came within
        one HTTP status of changing underneath them. }
      Transport.PostStatus := 429;
      Transport.PostBody := '{"error":"too many requests"}';
      Check(Client.ClaimIdentity('366193035') = icThrottled,
        'Being asked to slow down was mistaken for a refusal');

      Transport.PostStatus := 503;
      Transport.PostBody := 'busy';
      Check(Client.ClaimIdentity('366193035') = icUnreachable,
        'The rendezvous having trouble was mistaken for a refusal');

      Transport.PostStatus := 0;
      Check(Client.ClaimIdentity('366193035') = icUnreachable,
        'No answer at all was mistaken for a refusal');

      Transport.PostStatus := 200;
      Transport.PostBody := 'not json at all';
      Check(Client.ClaimIdentity('') = icUnreachable,
        'An unreadable answer was accepted as an identity');

      { Attaching. The statement names the identity and the role together, so
        one made to ask for a session cannot be presented to be handed one. }
      Check(Client.OpenSession('366193035', rrReceiver, 'screen,input'),
        'The session did not open: ' + Client.LastError);
      Check(Transport.Socket.Sent.Count = 1, 'No hello was sent');
      Check(Contains(Transport.Socket.Sent[0], '"type" : "hello"') or
        Contains(Transport.Socket.Sent[0], '"type":"hello"'),
        'The first message was not a hello: ' + Transport.Socket.Sent[0]);
      Check(Contains(Transport.Socket.Sent[0], 'receiver'),
        'The hello did not declare its role: ' + Transport.Socket.Sent[0]);
      Check(Contains(Transport.Socket.Sent[0], 'screen,input'),
        'The hello did not carry its capabilities: ' +
        Transport.Socket.Sent[0]);
      Check(Contains(Transport.Socket.Sent[0], 'signature'),
        'The hello carried no signature: ' + Transport.Socket.Sent[0]);

      { Everything the rendezvous can say, and what the session above should
        make of it. }
      Check(Contains(Transport.Socket.Sent[0], 'registrationAck'),
        'Client did not request registration confirmation');
      Transport.Socket.Scripted.Add('{"type":"registered","id":"366193035"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekRegistered, 'Registration confirmation was not recognized');
      Transport.Socket.Scripted.Add('{"type":"registered","id":"999999999"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekError, 'Wrong identity registration was accepted');
      Transport.Socket.Scripted.Add(
        '{"type":"session-request","capabilities":"view"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekSessionRequest,
        'A session request was not recognised');
      Check(Event.Capabilities = 'view',
        'A session request lost the peer capabilities');

      Transport.Socket.Scripted.Add(
        '{"type":"peer-ready","capabilities":"screen"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekPeerReady, 'A ready peer was not recognised');

      Transport.Socket.Scripted.Add('{"type":"relay","payload":"opaque-1"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekEnvelope, 'An envelope was not recognised');
      Check(Event.Payload = 'opaque-1',
        'An envelope did not arrive intact: ' + string(Event.Payload));

      Transport.Socket.Scripted.Add('{"type":"peer-gone"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekPeerGone, 'A departing peer was not recognised');

      Transport.Socket.Scripted.Add(
        '{"type":"error","reason":"not this identity"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekError, 'A refusal was not recognised');
      Check(Event.Payload = 'not this identity',
        'A refusal lost its reason: ' + string(Event.Payload));

      { Quiet is not the same as gone. An assisted machine spends nearly all
        its life waiting here, and a session that ended a wait by treating it
        as a failure would end itself several times an hour. }
      Event := Client.Poll(10);
      Check(Event.Kind = rekQuiet,
        'A quiet socket was mistaken for something else');

      { A message from a newer build must be reported, never swallowed: it is
        the first thing to look at when peers on different versions cannot do
        something they should. }
      Transport.Socket.Scripted.Add('{"type":"invented-later"}');
      Event := Client.Poll(10);
      Check(Event.Kind = rekError,
        'An unknown message was accepted in silence');
      Check(Contains(string(Event.Payload), 'invented-later'),
        'An unknown message did not name itself: ' + string(Event.Payload));

      Transport.Socket.Scripted.Add('{ this is not json');
      Event := Client.Poll(10);
      Check(Event.Kind = rekError, 'Unreadable text was not reported');

      Check(Client.SendEnvelope('opaque-2'), 'An envelope was not sent');

      { Stopping a connection has to reach the socket.

        A machine that is merely reachable sits in a read with no deadline of
        its own, and being asked to stop reached it only when the rendezvous
        next said something - which for an idle connection is never. It was
        waited on for a second and a half and then abandoned to the end of the
        process, ten times in one evening of tests. Cancelling closes the
        socket and nothing else: the thread that owns the client is still the
        one that tidies it up, which is why the client keeps working here
        rather than being torn down underneath its owner. }
      Check(not Transport.Socket.Closed,
        'The socket was closed before anything asked for it');
      Client.CancelReceive;
      Check(Transport.Socket.Closed, 'Cancelling did not reach the socket');
      Event := Client.Poll(10);
      Check(Event.Kind = rekClosed,
        'A cancelled read did not report the socket as gone');
      Check(Contains(Transport.Socket.Sent[Transport.Socket.Sent.Count - 1],
        'opaque-2'), 'The envelope did not carry its payload');

      Transport.Socket.Failure := 'the rendezvous went away';
      Event := Client.Poll(10);
      Check(Event.Kind = rekClosed, 'A dead socket was not reported closed');

      Client.Close;
      Check(Transport.Socket.Closed, 'Closing the client left the socket open');

      Transport.RefuseSocket := True;
      FreeAndNil(Client);
      Client := TRendezvousClient.Create('https://example.invalid',
        TransportInterface, Signer);
      Check(not Client.OpenSession('366193035', rrAssistant, ''),
        'A refused socket was reported as an open session');
      Check(Client.LastError <> '', 'A refused socket carried no reason');
    finally
      Client.Free;
    end;
  finally
    Crypto.Free;
  end;
  WriteLn('LetsAssist rendezvous client tests: OK');
end;

begin
  if ParamStr(1) = '' then
  begin
    WriteLn(StdErr, 'Usage: RendezvousClientTests letsassist_crypto.dll');
    Halt(2);
  end;
  try
    Run(ParamStr(1));
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
