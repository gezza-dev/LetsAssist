unit LetsAssistRendezvousClient;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistRendezvousIntf,
  SysUtils;

{ Speaking to the rendezvous.

  The rendezvous introduces two peers and carries envelopes between them
  without opening any. This unit is the half of that conversation that runs on
  the machine: it asks for an identity, attaches to one, and hands whatever
  arrives to the session above it.

  Nothing here knows what an envelope contains. The password, the keys and the
  consent are the session's business, and keeping them out of this unit is
  what makes the rendezvous unable to impersonate either peer even if it were
  entirely hostile.

  It takes a transport and a signer rather than reaching for either, so the
  whole exchange can be driven from a test without a network or a Worker. }

type
  ERendezvousClient = class(Exception);

  TRendezvousRole = (rrReceiver, rrAssistant);

  { What came back when this machine asked for a number.

    The three kinds of no are not the same thing, and treating them as one is
    how a machine came within one HTTP status of silently changing the number
    written on the note beside its screen: the rendezvous answered "too many
    requests", the client read that as "you may not have this number", and
    asked for a different one. }
  TIdentityClaim = (
    { A number is in hand. }
    icAssigned,
    { This number is not this machine's to have. Asking for another is the
      right thing to do. }
    icRefused,
    { Not now - the caller has asked too often. Nothing is wrong with the
      number this machine holds, and asking for another would be answered the
      same way. }
    icThrottled,
    { The rendezvous did not answer, or answered with its own trouble. Same
      conclusion: keep what we have and try again later. }
    icUnreachable
  );

  TRendezvousEventKind = (
    rekRegistered,
    { The other peer is attached and the session may begin. }
    rekPeerReady,
    { An assistant is asking for this machine. }
    rekSessionRequest,
    { The other peer went away. }
    rekPeerGone,
    { An envelope for the session above. }
    rekEnvelope,
    { The rendezvous refused something. }
    rekError,
    { Nothing arrived before the deadline. }
    rekQuiet,
    { The socket is gone and nothing further will arrive. }
    rekClosed
  );

  TRendezvousEvent = record
    Kind: TRendezvousEventKind;
    { The peer's declared capabilities, on the two events that carry them. }
    Capabilities: string;
    { The envelope, on rekEnvelope; the reason, on rekError. }
    Payload: UTF8String;
    Binding: string;
  end;

  { What the client needs of a signing key, without knowing where it is kept.

    A device's secret lives wherever its platform keeps secrets, and a client
    that reached for it directly could not be tested without one. }
  IRendezvousSigner = interface
    ['{9B3D5A21-7C64-4E0F-88A1-5E2D4C7B9F03}']
    { The public half, base64, exactly as the rendezvous will see it. }
    function DeviceKey: string;
    { Base64 signature over the canonical text. }
    function SignStatement(const AStatement: UTF8String): string;
    { Base64, at least sixteen bytes, never repeated. }
    function FreshNonce: string;
  end;

  TRendezvousClient = class
  private
    FBaseUrl: string;
    FIdentity: string;
    FLastError: string;
    FSigner: IRendezvousSigner;
    FSocket: IRendezvousSocket;
    FTransport: IRendezvousTransport;
    FCancelLock: TRTLCriticalSection;
    FCancelled: Boolean;
    function CancellationRequested: Boolean;
    function BuildQuery(const APurpose, ASubject: string): string;
  public
    constructor Create(const ABaseUrl: string;
      ATransport: IRendezvousTransport; ASigner: IRendezvousSigner);
    destructor Destroy; override;
    { Asks the rendezvous for an identity, or for the one already held.

      A machine that has never had one passes an empty string and signs for
      "new", because it cannot yet name what it will be given. A machine that
      holds one names it, which is what binds the signature to that identity
      and stops anyone else presenting the same words for it. }
    function ClaimIdentity(const APreferredId: string): TIdentityClaim;
    function OpenSession(const AId: string; ARole: TRendezvousRole;
      const ACapabilities: string): Boolean;
    { Hands an envelope to the other peer. }
    function SendEnvelope(const APayload: UTF8String): Boolean;
    function Poll(ATimeoutMilliseconds: Cardinal): TRendezvousEvent;
    { Unblocks a receive that is in progress, from another thread.

      Nothing is released and nothing is freed: the thread that owns this
      client is the one that tidies up, and it cannot do so while it is inside
      a read that has no deadline. This is the one thing Microsoft documents
      as interrupting such a read - closing the socket makes it return at once
      - and it is what lets a connection be stopped promptly instead of being
      waited on and then abandoned to the end of the process. }
    procedure CancelReceive;
    procedure Close;
    property Identity: string read FIdentity;
    property LastError: string read FLastError;
  end;

{ The exact text a peer signs, which the rendezvous rebuilds and checks. Any
  difference at all - a separator, a field order, a rendering of the clock -
  is an unexplained rejection, so it is written once and used by both the
  client and its tests. }
function CanonicalStatement(const APurpose, ADeviceKey, ASubject: string;
  AIssuedAt: Int64; const ANonce: string): UTF8String;

{ Nine digits and nothing else.

  The identity is stored and shown grouped - 240 430 418 - because that is how
  a person reads it out and types it back. The rendezvous wants the digits
  alone, and sending the grouped form had it refused as malformed: the machine
  was quietly given a different number, which is the one thing a number
  written on a note beside the screen must not do. }
function DigitsOnly(const AValue: string): string;
function RoleName(ARole: TRendezvousRole): string;
function UnixMilliseconds: Int64;
function PercentEncode(const AValue: string): string;
function BytesToBase64(const ABytes: TBytes): string;
function Base64ToBytes(const AValue: string): TBytes;

implementation

uses
  Base64,
  DateUtils,
  fpjson,
  jsonparser;

function CanonicalStatement(const APurpose, ADeviceKey, ASubject: string;
  AIssuedAt: Int64; const ANonce: string): UTF8String;
begin
  Result := UTF8String('letsassist|v1|' + APurpose + '|' + ADeviceKey + '|' +
    ASubject + '|' + IntToStr(AIssuedAt) + '|' + ANonce);
end;

function DigitsOnly(const AValue: string): string;
var
  Character: Char;
  Index: SizeInt;
begin
  Result := '';
  for Index := 1 to Length(AValue) do
  begin
    Character := AValue[Index];
    if (Character >= '0') and (Character <= '9') then
      Result := Result + Character;
  end;
end;

function RoleName(ARole: TRendezvousRole): string;
begin
  if ARole = rrReceiver then
    Result := 'receiver'
  else
    Result := 'assistant';
end;

function UnixMilliseconds: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now)) * Int64(1000);
end;

{ Base64 uses +, / and =, and every one of them means something else inside a
  query string. }
function PercentEncode(const AValue: string): string;
var
  Character: Char;
  Index: Integer;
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

function BytesToBase64(const ABytes: TBytes): string;
var
  Raw: AnsiString;
begin
  SetLength(Raw, Length(ABytes));
  if Length(ABytes) > 0 then
    Move(ABytes[0], Raw[1], Length(ABytes));
  Result := EncodeStringBase64(Raw);
end;

function Base64ToBytes(const AValue: string): TBytes;
var
  Raw: AnsiString;
begin
  Raw := DecodeStringBase64(AValue);
  SetLength(Result, Length(Raw));
  if Length(Raw) > 0 then
    Move(Raw[1], Result[0], Length(Raw));
end;

constructor TRendezvousClient.Create(const ABaseUrl: string;
  ATransport: IRendezvousTransport; ASigner: IRendezvousSigner);
begin
  inherited Create;
  InitCriticalSection(FCancelLock);
  if not Assigned(ATransport) then
    raise ERendezvousClient.Create('A rendezvous transport is required');
  if not Assigned(ASigner) then
    raise ERendezvousClient.Create('A rendezvous signer is required');
  FBaseUrl := ABaseUrl;
  while (FBaseUrl <> '') and (FBaseUrl[Length(FBaseUrl)] = '/') do
    SetLength(FBaseUrl, Length(FBaseUrl) - 1);
  FTransport := ATransport;
  FSigner := ASigner;
end;

destructor TRendezvousClient.Destroy;
begin
  Close;
  DoneCriticalSection(FCancelLock);
  inherited Destroy;
end;

function TRendezvousClient.CancellationRequested: Boolean;
begin
  EnterCriticalSection(FCancelLock);
  try Result := FCancelled;
  finally LeaveCriticalSection(FCancelLock); end;
end;

function TRendezvousClient.BuildQuery(const APurpose,
  ASubject: string): string;
var
  DeviceKey: string;
  IssuedAt: Int64;
  Nonce: string;
  Signature: string;
begin
  DeviceKey := FSigner.DeviceKey;
  Nonce := FSigner.FreshNonce;
  IssuedAt := UnixMilliseconds;
  Signature := FSigner.SignStatement(
    CanonicalStatement(APurpose, DeviceKey, ASubject, IssuedAt, Nonce));
  Result := 'deviceKey=' + PercentEncode(DeviceKey) +
    '&issuedAt=' + IntToStr(IssuedAt) +
    '&nonce=' + PercentEncode(Nonce) +
    '&signature=' + PercentEncode(Signature);
end;

function TRendezvousClient.ClaimIdentity(
  const APreferredId: string): TIdentityClaim;
var
  Document: TJSONData;
  Query: string;
  Response: UTF8String;
  Status: Integer;
  Subject: string;
  Wanted: string;
begin
  Result := icRefused;
  if CancellationRequested then Exit(icUnreachable);
  FLastError := '';
  Wanted := DigitsOnly(APreferredId);
  if Wanted = '' then
    Subject := 'new'
  else
    Subject := Wanted;
  Query := BuildQuery('identity', Subject);
  if Wanted <> '' then
    Query := Query + '&id=' + PercentEncode(Wanted);

  Status := FTransport.Post(FBaseUrl + '/identity?' + Query, Response);
  if Status <> 200 then
  begin
    if Status = 0 then
    begin
      FLastError := 'The rendezvous could not be reached: ' +
        FTransport.LastError;
      Result := icUnreachable;
    end
    else
    begin
      FLastError := Format('The rendezvous refused the identity: HTTP %d %s',
        [Status, string(Response)]);
      if Status = 429 then
        Result := icThrottled
      else if Status >= 500 then
        { The rendezvous having trouble of its own is not a statement about
          this machine's number. }
        Result := icUnreachable
      else
        Result := icRefused;
    end;
    Exit;
  end;

  Document := nil;
  try
    try
      Document := GetJSON(string(Response));
    except
      on E: Exception do
      begin
        { Not a refusal: an answer nobody can read says nothing about whether
          this machine may keep its number. }
        FLastError := 'The rendezvous answered with something that was not ' +
          'an identity: ' + string(Response);
        Result := icUnreachable;
        Exit;
      end;
    end;
    if not (Document is TJSONObject) or
      (TJSONObject(Document).Find('id') = nil) then
    begin
      FLastError := 'The rendezvous answer carried no identity: ' +
        string(Response);
      Result := icUnreachable;
      Exit;
    end;
    FIdentity := TJSONObject(Document).Get('id', '');
    if FIdentity <> '' then
      Result := icAssigned
    else
    begin
      FLastError := 'The rendezvous assigned an empty identity';
      Result := icUnreachable;
    end;
  finally
    Document.Free;
  end;
end;

function TRendezvousClient.OpenSession(const AId: string;
  ARole: TRendezvousRole; const ACapabilities: string): Boolean;
var
  DeviceKey: string;
  Hello: TJSONObject;
  IssuedAt: Int64;
  Nonce: string;
  Role: string;
  Statement: TJSONObject;
  Wanted: string;
  Opened: IRendezvousSocket;
begin
  Result := False;
  FLastError := '';
  Close;

  Wanted := DigitsOnly(AId);
  if CancellationRequested then Exit;
  Opened := FTransport.OpenSocket(FBaseUrl + '/session?id=' +
    PercentEncode(Wanted));
  EnterCriticalSection(FCancelLock);
  try
    if FCancelled then
    begin
      if Assigned(Opened) then Opened.Abort;
      Exit;
    end;
    FSocket := Opened;
  finally
    LeaveCriticalSection(FCancelLock);
  end;
  if not Assigned(FSocket) then
  begin
    FLastError := 'The session socket did not open: ' +
      FTransport.LastError;
    Exit;
  end;

  { Bound to the identity and the role together, so a signature made to
    attach as an assistant cannot be presented to attach as the assisted
    machine - which is the difference between asking for a session and being
    handed the ones meant for someone else. }
  Role := RoleName(ARole);
  EnterCriticalSection(FCancelLock);
  try
    if FCancelled then Exit;
  finally
    LeaveCriticalSection(FCancelLock);
  end;
  DeviceKey := FSigner.DeviceKey;
  Nonce := FSigner.FreshNonce;
  IssuedAt := UnixMilliseconds;

  Statement := TJSONObject.Create;
  Hello := TJSONObject.Create;
  try
    Statement.Add('deviceKey', DeviceKey);
    Statement.Add('issuedAt', IssuedAt);
    Statement.Add('nonce', Nonce);
    Statement.Add('signature', FSigner.SignStatement(
      CanonicalStatement('session', DeviceKey, Wanted + ':' + Role, IssuedAt,
        Nonce)));
    Hello.Add('type', 'hello');
    Hello.Add('role', Role);
    Hello.Add('registrationAck', True);
    Hello.Add('statement', Statement);
    Statement := nil;
    if ACapabilities <> '' then
      Hello.Add('capabilities', ACapabilities);
    if CancellationRequested then Exit;
    FSocket.SendText(UTF8String(Hello.AsJSON));
  finally
    Statement.Free;
    Hello.Free;
  end;
  FIdentity := Wanted;
  Result := True;
end;

function TRendezvousClient.SendEnvelope(const APayload: UTF8String): Boolean;
var
  Message: TJSONObject;
begin
  Result := False;
  if CancellationRequested then Exit;
  if not Assigned(FSocket) then
  begin
    FLastError := 'There is no session socket';
    Exit;
  end;
  Message := TJSONObject.Create;
  try
    Message.Add('type', 'relay');
    Message.Add('payload', string(APayload));
    FSocket.SendText(UTF8String(Message.AsJSON));
  finally
    Message.Free;
  end;
  { A send that failed has to be a failure here. Reporting success and letting
    the answer simply never arrive turns a broken socket into a peer that
    seems not to be listening, which is a much harder thing to diagnose. }
  FLastError := FSocket.LastError;
  Result := FLastError = '';
end;

function TRendezvousClient.Poll(
  ATimeoutMilliseconds: Cardinal): TRendezvousEvent;
var
  Document: TJSONData;
  Kind: string;
  Received: UTF8String;
  Outcome: TRendezvousReceive;
begin
  Result := Default(TRendezvousEvent);
  Result.Kind := rekClosed;
  if not Assigned(FSocket) then
  begin
    Result.Payload := 'There is no session socket';
    Exit;
  end;

  Outcome := FSocket.ReceiveText(ATimeoutMilliseconds, Received);
  if Outcome = rrTimeout then
  begin
    Result.Kind := rekQuiet;
    Exit;
  end;
  if Outcome = rrClosed then
  begin
    Result.Payload := UTF8String(FSocket.LastError);
    Exit;
  end;

  Document := nil;
  try
    try
      Document := GetJSON(string(Received));
    except
      on E: Exception do
      begin
        { A rendezvous that speaks nonsense is a fault to report, not a reason
          to end a session that may still be recoverable. }
        Result.Kind := rekError;
        Result.Payload := 'The rendezvous sent something unreadable: ' +
          Received;
        Exit;
      end;
    end;
    if not (Document is TJSONObject) then
    begin
      Result.Kind := rekError;
      Result.Payload := 'The rendezvous sent something unreadable: ' +
        Received;
      Exit;
    end;
    Kind := TJSONObject(Document).Get('type', '');
    Result.Binding := TJSONObject(Document).Get('binding', '');
    Result.Capabilities := TJSONObject(Document).Get('capabilities', '');
    if (Kind = 'registered') and
      (TJSONObject(Document).Get('id', '') = FIdentity) then
      Result.Kind := rekRegistered
    else if Kind = 'relay' then
    begin
      Result.Kind := rekEnvelope;
      Result.Payload := UTF8String(TJSONObject(Document).Get('payload', ''));
    end
    else if Kind = 'session-request' then
      Result.Kind := rekSessionRequest
    else if Kind = 'peer-ready' then
      Result.Kind := rekPeerReady
    else if Kind = 'peer-gone' then
      Result.Kind := rekPeerGone
    else if Kind = 'error' then
    begin
      Result.Kind := rekError;
      Result.Payload := UTF8String(TJSONObject(Document).Get('reason', ''));
    end
    else
    begin
      { A message this build does not know is normal once versions may differ,
        and must never be silent: it is the first thing to look at when a
        feature appears not to work between peers on different builds. }
      Result.Kind := rekError;
      Result.Payload := UTF8String('The rendezvous sent an unknown message: ' +
        Kind);
    end;
  finally
    Document.Free;
  end;
end;

procedure TRendezvousClient.CancelReceive;
var
  Socket: IRendezvousSocket;
begin
  { Taken into a local first: the owning thread may be closing the socket at
    the same moment, and a reference of our own keeps it alive for the length
    of the call. }
  EnterCriticalSection(FCancelLock);
  try
    FCancelled := True;
    Socket := FSocket;
  finally
    LeaveCriticalSection(FCancelLock);
  end;
  FTransport.Cancel;
  if Assigned(Socket) then
    Socket.Abort;
end;

procedure TRendezvousClient.Close;
var Socket: IRendezvousSocket;
begin
  EnterCriticalSection(FCancelLock);
  try
    Socket := FSocket;
    FSocket := nil;
  finally
    LeaveCriticalSection(FCancelLock);
  end;
  if Assigned(Socket) then Socket.Close;
end;

end.
