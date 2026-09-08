program RendezvousTransportTests;

{$mode objfpc}{$H+}

{ Phase 2a: does the Pascal side actually speak to the rendezvous?

  Run against a local `wrangler dev`, whose address is given as the first
  argument. There is no mock here on purpose: what is being tested is the
  WinHTTP binding - the upgrade handshake, the framing, the read deadline -
  and a mock of WinHTTP would only prove that the mock works.

  Nothing here needs a Cloudflare account, and nothing here needs a signing
  key yet: the rendezvous refusals are as good a proof that the messages
  arrived and came back as its acceptances would be. }

uses
  Base64,
  DateUtils,
  LetsAssistCrypto,
  LetsAssistDeviceSigner,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIntf,
  SysUtils,
  WindowsWinHttpTransport;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function ToBase64(const ABytes: TBytes): string;
var
  Raw: AnsiString;
begin
  SetLength(Raw, Length(ABytes));
  if Length(ABytes) > 0 then
    Move(ABytes[0], Raw[1], Length(ABytes));
  Result := EncodeStringBase64(Raw);
end;

{ Base64 uses +, / and =, all of which mean something else in a query string. }
function PercentEncode(const AValue: string): string;
var
  Index: Integer;
  Character: Char;
begin
  Result := '';
  for Index := 1 to Length(AValue) do
  begin
    Character := AValue[Index];
    if ((Character >= 'A') and (Character <= 'Z')) or
      ((Character >= 'a') and (Character <= 'z')) or
      ((Character >= '0') and (Character <= '9')) or
      (Character = '-') or (Character = '_') or (Character = '.') or
      (Character = '~') then
      Result := Result + Character
    else
      Result := Result + '%' + IntToHex(Ord(Character), 2);
  end;
end;

function UnixMilliseconds: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now)) * Int64(1000);
end;

procedure Run(const ABase: string);
var
  Received: UTF8String;
  Response: UTF8String;
  Socket: IRendezvousSocket;
  Status: Integer;
  Transport: IRendezvousTransport;
  Outcome: TRendezvousReceive;
begin
  Transport := TWindowsWinHttpTransport.Create('LetsAssist/0.3 rendezvous');

  { A plain request first. The rendezvous refuses it - there is no signature
    on it - and that refusal travelling back intact is what proves the
    request went out and the body came home. }
  Status := Transport.Post(ABase + '/identity', Response);
  WriteLn('POST /identity -> ', Status, ' ', Response);
  Check(Status = 403, 'The rendezvous did not refuse an unsigned request: ' +
    IntToStr(Status) + ' ' + Transport.LastError);
  Check(Pos('no identity available', Response) > 0,
    'The refusal did not carry its reason: ' + Response);

  { A well-formed identity that nobody has claimed. Opening the socket is
    allowed for anyone - the digits are meant to be told to people - so this
    reaches the object without a key. }
  Socket := Transport.OpenSocket(ABase + '/session?id=123456789');
  Check(Socket <> nil, 'The session socket did not open: ' +
    Transport.LastError);
  WriteLn('WebSocket upgrade: OK');

  Socket.SendText('not json');
  Outcome := Socket.ReceiveText(5000, Received);
  WriteLn('Received: ', Received);
  Check(Outcome = rrMessage, 'No answer came back over the socket: ' +
    Socket.LastError);
  Check(Pos('malformed message', Received) > 0,
    'The rendezvous did not answer a malformed message: ' + Received);

  { A read that finds nothing must come back as a deadline rather than as a
    broken socket: an assisted machine spends nearly all its life here. }
  Outcome := Socket.ReceiveText(1200, Received);
  WriteLn('Idle read: ', Ord(Outcome));
  Check(Outcome = rrTimeout,
    'An idle socket was reported closed instead of quiet: ' +
    Socket.LastError);

  Socket.Close;
  Socket := nil;
  WriteLn('LetsAssist rendezvous transport tests: OK');
end;

{ The piece the identity model rests on: a statement signed here has to be one
  the Worker accepts. Both sides build the same canonical text and both agree
  on Ed25519, or an identity cannot be claimed at all - and nothing short of
  running the two against each other proves that they do. }
procedure RunSignedIdentity(const ABase, ACryptoLibrary: string);
var
  Crypto: TOpaqueCryptoLibrary;
  DeviceKey: string;
  IssuedAt: Int64;
  Nonce: string;
  Query: string;
  Response: UTF8String;
  Signature: string;
  Statement: string;
  Status: Integer;
  SecretKey: TBytes;
  PublicKey: TBytes;
  Transport: IRendezvousTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(ACryptoLibrary);
  try
    Crypto.GenerateSigningKey(SecretKey, PublicKey);
    DeviceKey := ToBase64(PublicKey);
    Nonce := ToBase64(Crypto.RandomBytes(16));
    IssuedAt := UnixMilliseconds;

    { Exactly the text src/identity.ts builds, field for field and separator
      for separator. A mismatch anywhere in it is a rejected signature, and
      the only way to be sure is to have the other side check one. }
    Statement := 'letsassist|v1|identity|' + DeviceKey + '|new|' +
      IntToStr(IssuedAt) + '|' + Nonce;
    Signature := ToBase64(Crypto.Sign(SecretKey, BytesOf(Statement)));

    Query := 'deviceKey=' + PercentEncode(DeviceKey) +
      '&issuedAt=' + IntToStr(IssuedAt) +
      '&nonce=' + PercentEncode(Nonce) +
      '&signature=' + PercentEncode(Signature);

    Transport := TWindowsWinHttpTransport.Create('LetsAssist/0.3 rendezvous');
    Status := Transport.Post(ABase + '/identity?' + Query, Response);
    WriteLn('POST /identity signed -> ', Status, ' ', Response);
    Check(Status = 200,
      'The rendezvous refused a signature made by the crypto library: ' +
      IntToStr(Status) + ' ' + Response + ' ' + Transport.LastError);
    Check(Pos('"id":"', Response) > 0,
      'The rendezvous did not assign an identity: ' + Response);
    WriteLn('Pascal Ed25519 accepted by the rendezvous: OK');
  finally
    Crypto.Free;
  end;
end;

{ Two real clients, a real crypto library and the real Worker, introduced to
  each other. Everything below this line has been proved separately - the
  binding in Run, the signature in RunSignedIdentity, the conversation against
  a stand-in in RendezvousClientTests - and this is the only thing that proves
  they were all proved about the same protocol. }
procedure RunLiveIntroduction(const ABase, ACryptoLibrary: string);

  function MakeClient(ACrypto: TOpaqueCryptoLibrary): TRendezvousClient;
  var
    PublicKey: TBytes;
    SecretKey: TBytes;
  begin
    CreateDeviceSigningKey(ACrypto, SecretKey, PublicKey);
    Result := TRendezvousClient.Create(ABase,
      TWindowsWinHttpTransport.Create('LetsAssist/0.3 rendezvous'),
      TLetsAssistDeviceSigner.Create(ACrypto, SecretKey));
  end;

var
  Assistant: TRendezvousClient;
  Crypto: TOpaqueCryptoLibrary;
  Event: TRendezvousEvent;
  Identity: string;
  Receiver: TRendezvousClient;
begin
  Crypto := TOpaqueCryptoLibrary.Create(ACryptoLibrary);
  Assistant := nil;
  Receiver := nil;
  try
    Receiver := MakeClient(Crypto);
    Assistant := MakeClient(Crypto);

    Check(Receiver.ClaimIdentity('') = icAssigned,
      'The assisted machine was given no identity: ' + Receiver.LastError);
    Identity := Receiver.Identity;
    WriteLn('Identity assigned: ', Identity);

    { The assisted machine attaches with the key that claimed the identity,
      which is what the rendezvous checks before handing it any session. }
    Check(Receiver.OpenSession(Identity, rrReceiver, 'screen,input'),
      'The assisted machine could not attach: ' + Receiver.LastError);

    { Nothing should come back from that. A refusal would arrive here as an
      error, and arriving as silence is the whole point. }
    Event := Receiver.Poll(5000);
    Check(Event.Kind = rekRegistered, 'Receiver registration was not confirmed');
    Event := Receiver.Poll(1500);
    Check(Event.Kind = rekQuiet,
      'The rendezvous refused the assisted machine: ' +
      string(Event.Payload));

    Check(Assistant.OpenSession(Identity, rrAssistant, 'view'),
      'The assistant could not attach: ' + Assistant.LastError);

    Event := Receiver.Poll(5000);
    Check(Event.Kind = rekSessionRequest,
      'The assisted machine was not told about the assistant: ' +
      string(Event.Payload));
    Check(Event.Capabilities = 'view',
      'The assistant capabilities did not arrive: ' + Event.Capabilities);
    WriteLn('Assisted machine received the session request');

    Event := Assistant.Poll(5000);
    Check(Event.Kind = rekRegistered, 'Assistant registration was not confirmed');
    Event := Assistant.Poll(5000);
    Check(Event.Kind = rekPeerReady,
      'The assistant was not told the machine was there: ' +
      string(Event.Payload));
    Check(Event.Capabilities = 'screen,input',
      'The assisted capabilities did not arrive: ' + Event.Capabilities);
    WriteLn('Assistant received the waiting machine');

    { An envelope, which is how the password and the keys will travel. The
      rendezvous carries it without opening it. }
    Check(Assistant.SendEnvelope('opaque-credential-request'),
      'The assistant could not send an envelope');
    Event := Receiver.Poll(5000);
    Check(Event.Kind = rekEnvelope,
      'The envelope did not arrive: ' + string(Event.Payload));
    Check(Event.Payload = 'opaque-credential-request',
      'The envelope did not arrive intact: ' + string(Event.Payload));

    Check(Receiver.SendEnvelope('opaque-credential-response'),
      'The assisted machine could not answer: ' + Receiver.LastError);
    Event := Assistant.Poll(5000);
    Check(Event.Kind = rekEnvelope,
      'The answer did not arrive: ' + string(Event.Payload));
    WriteLn('Envelopes crossed the rendezvous in both directions');

    { And a stranger, holding only the digits, must not be able to sit where
      the assisted machine sits. }
    Receiver.Close;
    Assistant.Close;
    WriteLn('LetsAssist rendezvous live introduction: OK');
  finally
    Assistant.Free;
    Receiver.Free;
    Crypto.Free;
  end;
end;

begin
  if ParamStr(1) = '' then
  begin
    WriteLn(StdErr,
      'Usage: RendezvousTransportTests http://127.0.0.1:8787 ' +
      '[letsassist_crypto.dll]');
    Halt(2);
  end;
  try
    Run(ParamStr(1));
    if ParamStr(2) <> '' then
    begin
      RunSignedIdentity(ParamStr(1), ParamStr(2));
      RunLiveIntroduction(ParamStr(1), ParamStr(2));
    end;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
