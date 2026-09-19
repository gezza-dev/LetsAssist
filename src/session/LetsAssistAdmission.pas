unit LetsAssistAdmission;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistAuthContext,
  LetsAssistCrypto,
  SysUtils;

{ Proving the temporary password before anything is given away.

  Until now the password was checked inside the session, over QUIC, after the
  assistant had already been told where to reach the assisted machine. That
  order only worked because the address was worth little: it was a private
  address on the same network. It stops working the moment the two peers meet
  over the internet, because what the assisted machine has to hand over then
  is a key that puts a stranger's computer inside the technician's private
  network. Handing that to whoever types nine digits, and checking the
  password afterwards, is the wrong way round.

  So the check happens first, end to end, over the rendezvous relay - which
  carries envelopes between the two peers and cannot open them. Only once it
  has succeeded does the assisted machine say anything about how to reach it.

  Four envelopes, and the round-trip order matters:

    receiver  -> admit-offer    its name, a fresh nonce, its version
    assistant -> admit-request  the same about itself, and OPAQUE's first
                                message, which it can only build once it knows
                                the receiver's half of the transcript
    receiver  -> admit-response OPAQUE's second message
    assistant -> admit-proof    OPAQUE's third
    receiver  -> admit-ok / admit-no

  OPAQUE is what makes this safe to run over a channel nobody trusts: the
  password never crosses it, in any form, and a rendezvous that turned hostile
  learns nothing it could use to guess offline. What it can do is refuse to
  carry the envelopes, which denies service and is visible.

  There is one thing the session's own authentication has that this does not:
  a channel binding. Over QUIC the transcript is tied to the TLS channel, so
  what is authenticated is that connection and no other. Here there is no such
  channel - the TLS ends at Cloudflare, which is precisely the party being
  kept out - so the transcript binds both names, both nonces and both protocol
  versions and nothing else. That is enough for what this is asked to decide:
  whether the peer knows the password. What the shared key it produces is for
  is protecting what gets handed over next, and a key derived from a password
  the relay does not know is a key the relay cannot read. }

type
  EAdmission = class(Exception);

  TAdmissionRole = (
    { The machine being helped: it holds the password and decides. }
    adReceiver,
    { The technician's machine: it must prove it was told the password. }
    adAssistant
  );

  TAdmissionStep = (
    { Nothing has been said yet. }
    adsIdle,
    { An envelope has gone out and the peer has to answer it. }
    adsAwaitingPeer,
    { Assistant only: the receiver has answered and is demonstrably there,
      which is the earliest moment at which asking a person for the password
      means anything. }
    adsAwaitingPassword,
    { The password was proved. A session key is available to both sides. }
    adsGranted,
    { The peer said no. }
    adsRefused,
    { The exchange cannot continue: an envelope out of order, malformed, or
      an error underneath. }
    adsFailed
  );

  TAdmissionExchange = class
  private
    FClientLogin: TOpaqueClientLogin;
    FCrypto: TOpaqueCryptoLibrary;
    FDetail: string;
    FLocalName: UTF8String;
    FLocalNonce: TBytes;
    FPassword: TBytes;
    FPeerName: UTF8String;
    FPeerNonce: TBytes;
    FPeerMajor: Byte;
    FPeerMinor: Byte;
    FPeerPatch: Byte;
    FPeerDescribed: Boolean;
    FRole: TAdmissionRole;
    FServer: TOpaqueServer;
    FServerLogin: TOpaqueServerLogin;
    FSessionKey: TBytes;
    FTransportBinding: string;
    FStep: TAdmissionStep;
    function BuildContext: TBytes;
    procedure Fail(const ADetail: string);
    function ReadPeerDescription(const AFields: array of string;
      AFirst: Integer): Boolean;
    function StartServer: Boolean;
  public
    constructor Create(ACrypto: TOpaqueCryptoLibrary; ARole: TAdmissionRole;
      const ALocalName: UTF8String);
    destructor Destroy; override;
    { Receiver: the opening envelope, sent the moment an assistant asks for
      this machine. The password is the one currently on screen. }
    function Open(const APassword: string; out AEnvelope: UTF8String): Boolean;
    { Assistant: what the operator typed, once the receiver has answered.
      Produces the envelope that starts the key exchange. }
    function SupplyPassword(const APassword: string;
      out AEnvelope: UTF8String): Boolean;
    { Feeds one envelope from the peer. AReply is what to send back, or empty
      when there is nothing to say. }
    function Accept(const AEnvelope: UTF8String;
      out AReply: UTF8String): TAdmissionStep;
    { Shared between the two peers once the password has been proved, and by
      nobody else. What the network credential will travel under. }
    function SessionKey: TBytes;
    procedure BindTransport(const Value:string);
    property Detail: string read FDetail;
    property PeerName: UTF8String read FPeerName;
    property Step: TAdmissionStep read FStep;
  end;

{ True when this envelope belongs to this exchange, so a caller can leave
  everything else alone. }
function IsAdmissionEnvelope(const AEnvelope: UTF8String): Boolean;

implementation

uses
  Base64,
  Classes,
  LetsAssistProtocol;

const
  ENVELOPE_OFFER = 'admit-offer';
  ENVELOPE_REQUEST = 'admit-request';
  ENVELOPE_RESPONSE = 'admit-response';
  ENVELOPE_PROOF = 'admit-proof';
  ENVELOPE_OK = 'admit-ok';
  ENVELOPE_NO = 'admit-no';
  ADMISSION_NONCE_SIZE = LETSASSIST_AUTH_CONTEXT_NONCE_SIZE;

{ Base64 of the bytes themselves. A blob is not text in any encoding, and
  building a string out of one and hoping is how a stored credential was
  already lost once. }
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

function TextToBytes(const AValue: UTF8String): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
    Move(AValue[1], Result[0], Length(AValue));
end;

function BytesToText(const ABytes: TBytes): UTF8String;
begin
  Result := '';
  SetLength(Result, Length(ABytes));
  if Length(ABytes) > 0 then
    Move(ABytes[0], Result[1], Length(ABytes));
end;

function Split(const AEnvelope: UTF8String): TStringArray;
var
  Parts: TStringList;
  Index: Integer;
begin
  Parts := TStringList.Create;
  try
    Parts.Delimiter := ' ';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := string(AEnvelope);
    SetLength(Result, Parts.Count);
    for Index := 0 to Parts.Count - 1 do
      Result[Index] := Parts[Index];
  finally
    Parts.Free;
  end;
end;

function IsAdmissionEnvelope(const AEnvelope: UTF8String): Boolean;
var
  Keyword: string;
begin
  Keyword := Copy(string(AEnvelope), 1, 6);
  Result := Keyword = 'admit-';
end;

function VersionText: string;
begin
  Result := Format('%d.%d.%d', [LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR, LETSASSIST_PROTOCOL_PATCH]);
end;

constructor TAdmissionExchange.Create(ACrypto: TOpaqueCryptoLibrary;
  ARole: TAdmissionRole; const ALocalName: UTF8String);
begin
  inherited Create;
  if not Assigned(ACrypto) then
    raise EAdmission.Create('An admission exchange needs the crypto library');
  if ALocalName = '' then
    raise EAdmission.Create('An admission exchange needs a local name');
  FCrypto := ACrypto;
  FRole := ARole;
  FLocalName := ALocalName;
  FStep := adsIdle;
end;

destructor TAdmissionExchange.Destroy;
begin
  FClientLogin.Free;
  FServerLogin.Free;
  FServer.Free;
  SecureClearBytes(FPassword);
  SecureClearBytes(FSessionKey);
  inherited Destroy;
end;

procedure TAdmissionExchange.Fail(const ADetail: string);
begin
  FStep := adsFailed;
  FDetail := ADetail;
end;

function TAdmissionExchange.BuildContext: TBytes;
var
  Role: TAuthenticationRole;
  Binding:TBytes;
begin
  if FRole = adReceiver then
    Role := arReceiver
  else
    Role := arAssistant;
  { No capabilities: this exchange negotiates nothing, it only decides whether
    the session may be attempted at all. In place of the channel binding, the
    label that says this was an admission and not a session - see
    AdmissionChannelBinding, and the note at the top of this unit. }
  Binding:=AdmissionChannelBinding;
  if FTransportBinding<>'' then Binding:=FCrypto.DeriveKey(TextToBytes(UTF8String(FTransportBinding)),'admission-transport-v1');
  Result := BuildAuthenticationContext(Role, FLocalName, FPeerName,
    FLocalNonce, FPeerNonce, Binding, 0, 0,
    LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
    LETSASSIST_PROTOCOL_PATCH, FPeerMajor, FPeerMinor, FPeerPatch);
end;

procedure TAdmissionExchange.BindTransport(const Value:string);
begin
 if FTransportBinding=Value then Exit;
 if (FTransportBinding<>'') or not(FStep in [adsIdle,adsAwaitingPassword]) then
  raise EAdmission.Create('Admission transport binding cannot change');
 FTransportBinding:=Value;
end;

{ Reads the three fields every peer sends about itself: version, name, nonce. }
function TAdmissionExchange.ReadPeerDescription(
  const AFields: array of string; AFirst: Integer): Boolean;
var
  Parts: TStringArray;
begin
  Result := False;
  if FPeerDescribed then
    Exit;
  Parts := Split(UTF8String(StringReplace(AFields[AFirst], '.', ' ',
    [rfReplaceAll])));
  if Length(Parts) <> 3 then
    Exit;
  FPeerMajor := Byte(StrToIntDef(Parts[0], -1));
  FPeerMinor := Byte(StrToIntDef(Parts[1], -1));
  FPeerPatch := Byte(StrToIntDef(Parts[2], -1));
  FPeerName := BytesToText(Base64ToBytes(AFields[AFirst + 1]));
  FPeerNonce := Base64ToBytes(AFields[AFirst + 2]);
  if (FPeerName = '') or (Length(FPeerNonce) <> ADMISSION_NONCE_SIZE) then
    Exit;
  FPeerDescribed := True;
  Result := True;
end;

function TAdmissionExchange.StartServer: Boolean;
var
  Identity: TBytes;
begin
  Identity := OpaqueServerIdentityBytes;
  try
    try
      FServer := FCrypto.CreateServer(FPassword, Identity);
      Result := True;
    except
      on E: Exception do
      begin
        Fail(E.Message);
        Result := False;
      end;
    end;
  finally
    SecureClearBytes(Identity);
  end;
end;

function TAdmissionExchange.Open(const APassword: string;
  out AEnvelope: UTF8String): Boolean;
begin
  AEnvelope := '';
  Result := False;
  if FRole <> adReceiver then
    raise EAdmission.Create('Only the assisted machine opens an admission');
  if FStep <> adsIdle then
    raise EAdmission.Create('This admission has already started');
  FPassword := TextToBytes(UTF8String(NormalizeTemporaryPassword(APassword)));
  if Length(FPassword) = 0 then
  begin
    Fail('There is no temporary password to check against');
    Exit;
  end;
  if not StartServer then
    Exit;
  FLocalNonce := FCrypto.RandomBytes(ADMISSION_NONCE_SIZE);
  AEnvelope := UTF8String(Format('%s %s %s %s', [ENVELOPE_OFFER, VersionText,
    BytesToBase64(TextToBytes(FLocalName)), BytesToBase64(FLocalNonce)]));
  FStep := adsAwaitingPeer;
  Result := True;
end;

function TAdmissionExchange.SupplyPassword(const APassword: string;
  out AEnvelope: UTF8String): Boolean;
var
  Context: TBytes;
  Request: TBytes;
  ServerIdentity: TBytes;
begin
  AEnvelope := '';
  Result := False;
  if FRole <> adAssistant then
    raise EAdmission.Create('Only the assistant supplies a password here');
  if FStep <> adsAwaitingPassword then
    raise EAdmission.Create('The peer has not asked for a password yet');
  FPassword := TextToBytes(UTF8String(NormalizeTemporaryPassword(APassword)));
  if Length(FPassword) = 0 then
  begin
    Fail('No temporary password was supplied');
    Exit;
  end;
  FLocalNonce := FCrypto.RandomBytes(ADMISSION_NONCE_SIZE);
  Context := BuildContext;
  ServerIdentity := OpaqueServerIdentityBytes;
  Request := nil;
  try
    try
      FClientLogin := FCrypto.StartClientLogin(FPassword, ServerIdentity,
        Context, Request);
    except
      on E: Exception do
      begin
        Fail(E.Message);
        Exit;
      end;
    end;
    AEnvelope := UTF8String(Format('%s %s %s %s %s', [ENVELOPE_REQUEST,
      VersionText, BytesToBase64(TextToBytes(FLocalName)),
      BytesToBase64(FLocalNonce), BytesToBase64(Request)]));
    FStep := adsAwaitingPeer;
    Result := True;
  finally
    SecureClearBytes(Context);
    SecureClearBytes(Request);
    SecureClearBytes(ServerIdentity);
  end;
end;

function TAdmissionExchange.Accept(const AEnvelope: UTF8String;
  out AReply: UTF8String): TAdmissionStep;
var
  Context: TBytes;
  Fields: TStringArray;
  Proof: TBytes;
  Response: TBytes;
begin
  AReply := '';
  Result := FStep;
  if FStep in [adsGranted, adsRefused, adsFailed] then
    Exit;
  Fields := Split(AEnvelope);
  if Length(Fields) = 0 then
  begin
    Fail('An empty envelope arrived');
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_OFFER) and (FRole = adAssistant) and
    (FStep = adsIdle) then
  begin
    if (Length(Fields) <> 4) or not ReadPeerDescription(Fields, 1) then
      Fail('The assisted machine did not introduce itself properly')
    else
      { The peer answered, so it is there. Nothing more can happen until a
        person types the password. }
      FStep := adsAwaitingPassword;
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_REQUEST) and (FRole = adReceiver) and
    (FStep = adsAwaitingPeer) then
  begin
    if (Length(Fields) <> 5) or not ReadPeerDescription(Fields, 1) then
    begin
      Fail('The assistant did not introduce itself properly');
      Exit(FStep);
    end;
    Context := BuildContext;
    Response := nil;
    try
      try
        FServerLogin := FServer.StartLogin(Base64ToBytes(Fields[4]), Context,
          Response);
      except
        on E: Exception do
        begin
          { A malformed first message is not a wrong password, and saying so
            would tell an attacker which of the two they got wrong. }
          AReply := UTF8String(ENVELOPE_NO);
          FStep := adsRefused;
          FDetail := E.Message;
          Exit(FStep);
        end;
      end;
      AReply := UTF8String(ENVELOPE_RESPONSE + ' ' + BytesToBase64(Response));
      FStep := adsAwaitingPeer;
    finally
      SecureClearBytes(Context);
      SecureClearBytes(Response);
    end;
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_RESPONSE) and (FRole = adAssistant) and
    (FStep = adsAwaitingPeer) and Assigned(FClientLogin) then
  begin
    if Length(Fields) <> 2 then
    begin
      Fail('The assisted machine sent a malformed answer');
      Exit(FStep);
    end;
    Proof := nil;
    try
      try
        FClientLogin.Finish(Base64ToBytes(Fields[1]), Proof,
          FSessionKey);
      except
        on E: Exception do
        begin
          { This is where a wrong password lands on the assistant: OPAQUE
            fails to finish rather than being told it was refused. }
          FStep := adsRefused;
          FDetail := E.Message;
          Exit(FStep);
        end;
      end;
      FreeAndNil(FClientLogin);
      AReply := UTF8String(ENVELOPE_PROOF + ' ' +
        BytesToBase64(Proof));
      FStep := adsAwaitingPeer;
    finally
      SecureClearBytes(Proof);
    end;
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_PROOF) and (FRole = adReceiver) and
    (FStep = adsAwaitingPeer) and Assigned(FServerLogin) then
  begin
    if Length(Fields) <> 2 then
    begin
      Fail('The assistant sent a malformed proof');
      Exit(FStep);
    end;
    try
      FSessionKey := FServerLogin.Finish(Base64ToBytes(Fields[1]));
    except
      on E: Exception do
      begin
        AReply := UTF8String(ENVELOPE_NO);
        FStep := adsRefused;
        FDetail := E.Message;
        Exit(FStep);
      end;
    end;
    AReply := UTF8String(ENVELOPE_OK);
    FStep := adsGranted;
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_OK) and (FRole = adAssistant) and
    (FStep = adsAwaitingPeer) and (Length(FSessionKey) > 0) then
  begin
    FStep := adsGranted;
    Exit(FStep);
  end;

  if (Fields[0] = ENVELOPE_NO) and (FRole = adAssistant) then
  begin
    FStep := adsRefused;
    FDetail := 'The assisted machine refused the password';
    Exit(FStep);
  end;

  { Anything else is an envelope that does not belong where it arrived. It is
    refused rather than ignored: an exchange that quietly skips a step is an
    exchange whose transcript no longer means what both sides think it does. }
  Fail('Unexpected admission envelope: ' + Fields[0]);
  Result := FStep;
end;

function TAdmissionExchange.SessionKey: TBytes;
begin
  if FStep <> adsGranted then
    raise EAdmission.Create('There is no admission key until the password ' +
      'has been proved');
  Result := Copy(FSessionKey);
end;

end.
