unit LetsAssistCrypto;

{$mode objfpc}{$H+}

interface

uses
  Dynlibs,
  SysUtils;

const
  LETSASSIST_CRYPTO_ABI_VERSION = 4;
  { Ed25519, as the rendezvous expects it: a raw 32-byte public key and a
    64-byte signature, small enough to travel in a query string. }
  LETSASSIST_ED25519_SECRET_SIZE = 32;
  LETSASSIST_ED25519_PUBLIC_SIZE = 32;
  LETSASSIST_ED25519_SIGNATURE_SIZE = 64;
  LETSASSIST_SESSION_KEY_SIZE = 64;
  { A sealed envelope: a nonce in front, a tag behind, and a key derived for
    one purpose from something the two peers share. }
  LETSASSIST_SEAL_KEY_SIZE = 32;
  LETSASSIST_SEAL_NONCE_SIZE = 24;
  LETSASSIST_SEAL_TAG_SIZE = 16;

type
  ELetsAssistCrypto = class(Exception);
  EOpaqueAuthenticationFailed = class(ELetsAssistCrypto);
  { The envelope was sealed under another key, with other associated data,
    or has been changed. Nothing about which. }
  ESealedEnvelopeRejected = class(ELetsAssistCrypto);

  TLaCryptoBuffer = record
    Data: PByte;
    Length: SizeUInt;
  end;
  PLaCryptoBuffer = ^TLaCryptoBuffer;

  TLaCryptoAbiVersion = function: Cardinal; cdecl;
  TLaEd25519Generate = function(ASecret, APublic: PLaCryptoBuffer): LongInt;
    cdecl;
  TLaEd25519PublicKey = function(ASecret: PByte; ASecretLength: SizeUInt;
    APublic: PLaCryptoBuffer): LongInt; cdecl;
  TLaEd25519Sign = function(ASecret: PByte; ASecretLength: SizeUInt;
    AMessage: PByte; AMessageLength: SizeUInt;
    ASignature: PLaCryptoBuffer): LongInt; cdecl;
  TLaEd25519Verify = function(APublic: PByte; APublicLength: SizeUInt;
    AMessage: PByte; AMessageLength: SizeUInt; ASignature: PByte;
    ASignatureLength: SizeUInt): LongInt; cdecl;
  TLaCryptoRandomBytes = function(ALength: SizeUInt;
    AOutput: PLaCryptoBuffer): LongInt; cdecl;
  TLaDeriveKey = function(AMaterial: PByte; AMaterialLength: SizeUInt;
    ALabel: PByte; ALabelLength: SizeUInt;
    AOutput: PLaCryptoBuffer): LongInt; cdecl;
  TLaSeal = function(AKey: PByte; AKeyLength: SizeUInt; AAssociated: PByte;
    AAssociatedLength: SizeUInt; APlaintext: PByte;
    APlaintextLength: SizeUInt; AOutput: PLaCryptoBuffer): LongInt; cdecl;
  TLaOpen = function(AKey: PByte; AKeyLength: SizeUInt; AAssociated: PByte;
    AAssociatedLength: SizeUInt; ASealed: PByte; ASealedLength: SizeUInt;
    AOutput: PLaCryptoBuffer): LongInt; cdecl;
  TLaOpaqueServerCreate = function(APassword: PByte; APasswordLength: SizeUInt;
    AServerIdentity: PByte; AServerIdentityLength: SizeUInt;
    AServerContext: PPointer): LongInt; cdecl;
  TLaOpaqueServerFree = procedure(AServerContext: Pointer); cdecl;
  TLaOpaqueClientLoginStart = function(APassword: PByte;
    APasswordLength: SizeUInt; AServerIdentity: PByte;
    AServerIdentityLength: SizeUInt; ASessionContext: PByte;
    ASessionContextLength: SizeUInt; AClientLoginContext: PPointer;
    ACredentialRequest: PLaCryptoBuffer): LongInt; cdecl;
  TLaOpaqueClientLoginFree = procedure(AClientLoginContext: Pointer); cdecl;
  TLaOpaqueServerLoginStart = function(AServerContext: Pointer;
    ACredentialRequest: PByte; ACredentialRequestLength: SizeUInt;
    ASessionContext: PByte; ASessionContextLength: SizeUInt;
    AServerLoginContext: PPointer;
    ACredentialResponse: PLaCryptoBuffer): LongInt; cdecl;
  TLaOpaqueServerLoginFree = procedure(AServerLoginContext: Pointer); cdecl;
  TLaOpaqueClientLoginFinish = function(AClientLoginContext: Pointer;
    ACredentialResponse: PByte; ACredentialResponseLength: SizeUInt;
    ACredentialFinalization, ASessionKey: PLaCryptoBuffer): LongInt; cdecl;
  TLaOpaqueServerLoginFinish = function(AServerLoginContext: Pointer;
    ACredentialFinalization: PByte; ACredentialFinalizationLength: SizeUInt;
    ASessionKey: PLaCryptoBuffer): LongInt; cdecl;
  TLaCryptoBufferFree = procedure(ABuffer: PLaCryptoBuffer); cdecl;

  TOpaqueCryptoLibrary = class;
  TOpaqueServerLogin = class;

  TOpaqueClientLogin = class
  private
    FHandle: Pointer;
    FLibrary: TOpaqueCryptoLibrary;
  public
    constructor Create(ALibrary: TOpaqueCryptoLibrary; AHandle: Pointer);
    destructor Destroy; override;
    procedure Finish(const AResponse: TBytes; out AFinalization,
      ASessionKey: TBytes);
  end;

  TOpaqueServerLogin = class
  private
    FHandle: Pointer;
    FLibrary: TOpaqueCryptoLibrary;
  public
    constructor Create(ALibrary: TOpaqueCryptoLibrary; AHandle: Pointer);
    destructor Destroy; override;
    function Finish(const AFinalization: TBytes): TBytes;
  end;

  TOpaqueServer = class
  private
    FHandle: Pointer;
    FLibrary: TOpaqueCryptoLibrary;
  public
    constructor Create(ALibrary: TOpaqueCryptoLibrary; AHandle: Pointer);
    destructor Destroy; override;
    function StartLogin(const ARequest, ASessionContext: TBytes;
      out AResponse: TBytes): TOpaqueServerLogin;
  end;

  TOpaqueCryptoLibrary = class
  private
    FBufferFree: TLaCryptoBufferFree;
    FEd25519Generate: TLaEd25519Generate;
    FEd25519PublicKey: TLaEd25519PublicKey;
    FEd25519Sign: TLaEd25519Sign;
    FEd25519Verify: TLaEd25519Verify;
    FRandomBytes: TLaCryptoRandomBytes;
    FDeriveKey: TLaDeriveKey;
    FSeal: TLaSeal;
    FOpen: TLaOpen;
    FClientLoginFinish: TLaOpaqueClientLoginFinish;
    FClientLoginFree: TLaOpaqueClientLoginFree;
    FClientLoginStart: TLaOpaqueClientLoginStart;
    FLibrary: TLibHandle;
    FServerCreate: TLaOpaqueServerCreate;
    FServerFree: TLaOpaqueServerFree;
    FServerLoginFinish: TLaOpaqueServerLoginFinish;
    FServerLoginFree: TLaOpaqueServerLoginFree;
    FServerLoginStart: TLaOpaqueServerLoginStart;
    function CopyAndFreeBuffer(var ABuffer: TLaCryptoBuffer): TBytes;
    function LoadSymbol(const AName: string): Pointer;
    procedure RaiseForStatus(AStatus: LongInt; const AOperation: string);
  public
    constructor Create(const ALibraryName: string);
    destructor Destroy; override;
    function CreateServer(const APassword,
      AServerIdentity: TBytes): TOpaqueServer;
    function GenerateDeviceId: string;
    { A stable local identifier for this installation's key material. It is
      deliberately not the nine-digit support ID: that one is a rendezvous
      locator which the server will assign and may rotate, while this must
      stay put for the lifetime of the certificate. }
    function GenerateDeviceKeyIdentity: string;
    function GenerateReplacementTemporaryPassword(
      const ACurrentPassword: string): string;
    function GenerateTemporaryPassword: string;
    function RandomBytes(ACount: SizeInt): TBytes;
    function RendezvousTransform(const Request: UTF8String): UTF8String;
    { A signing key for this device. What the rendezvous knows of a peer is
      the public half; the secret half is what makes a claim on an identity
      answerable only by the machine that made it. Storing it is the caller's
      business - on Windows, beside the TLS credential. }
    procedure GenerateSigningKey(out ASecret, APublic: TBytes);
    function SigningPublicKey(const ASecret: TBytes): TBytes;
    function Sign(const ASecret, AMessage: TBytes): TBytes;
    function VerifySignature(const APublic, AMessage,
      ASignature: TBytes): Boolean;
    function StartClientLogin(const APassword, AServerIdentity,
      ASessionContext: TBytes; out ARequest: TBytes): TOpaqueClientLogin;
    { A 32-byte key for one named purpose, from material the two peers share
      - the session key the admission leaves behind. The label is what keeps
      the key for one purpose from being the key for another. }
    function DeriveKey(const AMaterial: TBytes; const ALabel: string): TBytes;
    { Seals APlain under AKey. AAssociated is bound but not hidden: it has to
      be presented again to open, and it is how a message meant for one
      direction is kept from being played back in the other. The result is
      the nonce, the ciphertext and the tag, in that order. }
    function Seal(const AKey, AAssociated, APlain: TBytes): TBytes;
    { The reverse, or ESealedEnvelopeRejected. }
    function Open(const AKey, AAssociated, ASealed: TBytes): TBytes;
  end;

const
  { Part of the rule, so a dialog can state it rather than discover it. }
  TEMPORARY_PASSWORD_LENGTH = 8;

type
  { Why a value is not a temporary password, if it is not one. The rule has to
    be available to the dialog that asks for the password, not only to the
    code that sends it: a typo used to get past the dialog and fail where the
    operator could not see it - the window closed, the reason went to the log,
    and the session waited for a password that had already been refused. The
    rule is stated once; the caller chooses the wording. }
  TTemporaryPasswordFault = (
    tpfNone,
    tpfLength,
    tpfAlphabet
  );

procedure SecureClearBytes(var AValue: TBytes);
procedure SecureClearString(var AValue: string);
function NormalizeDeviceId(const AValue: string): string;
function CheckTemporaryPassword(const AValue: string): TTemporaryPasswordFault;
function NormalizeTemporaryPassword(const AValue: string): string;

implementation

type
  TLaRendezvousTransform = function(Input:PByte;Size:SizeUInt;Output:PLaCryptoBuffer):LongInt;cdecl;

function TOpaqueCryptoLibrary.RendezvousTransform(const Request:UTF8String):UTF8String;
var Fn:TLaRendezvousTransform;Buffer:TLaCryptoBuffer;Bytes:TBytes;Status:LongInt;
begin
  if (Length(Request)=0) or (Length(Request)>32768) then raise ELetsAssistCrypto.Create('Invalid rendezvous request size');
  Pointer(Fn):=LoadSymbol('la_rendezvous_transform');
  Buffer:=Default(TLaCryptoBuffer);
  Status:=Fn(PByte(PChar(Request)),Length(Request),@Buffer);
  RaiseForStatus(Status,'Public rendezvous cryptography');
  Bytes:=CopyAndFreeBuffer(Buffer);
  SetLength(Result,Length(Bytes));if Length(Bytes)>0 then Move(Bytes[0],Result[1],Length(Bytes));
  SecureClearBytes(Bytes);
end;

const
  LA_CRYPTO_OK = 0;
  LA_CRYPTO_AUTH_FAILED = 3;
  SUPPORT_ID_RANGE = 1000000000;
  SUPPORT_ID_REJECTION_LIMIT = 4000000000;
  TEMPORARY_PASSWORD_ALPHABET = 'abcdefghijkmnopqrstuvwxyz0123456789';
  TEMPORARY_PASSWORD_REJECTION_LIMIT = 245;

function BytesPointer(const AValue: TBytes): PByte;
begin
  if Length(AValue) = 0 then
    Result := nil
  else
    Result := @AValue[0];
end;

procedure SecureClearBytes(var AValue: TBytes);
begin
  if Length(AValue) > 0 then
    FillChar(AValue[0], Length(AValue), 0);
  SetLength(AValue, 0);
end;

procedure SecureClearString(var AValue: string);
begin
  if Length(AValue) > 0 then
  begin
    UniqueString(AValue);
    FillChar(AValue[1], Length(AValue) * SizeOf(Char), 0);
  end;
  AValue := '';
end;

function NormalizeDeviceId(const AValue: string): string;
var
  Character: Char;
  Index: SizeInt;
begin
  Result := '';
  for Index := 1 to Length(AValue) do
  begin
    Character := AValue[Index];
    if Character in ['-', ' '] then
      Continue;
    if not (Character in ['0'..'9']) then
      raise ELetsAssistCrypto.Create(
        'Device ID contains an invalid character');
    Result := Result + Character;
  end;
  if not(Length(Result) in [9,12]) then
    raise ELetsAssistCrypto.Create(
      'Device ID must contain 12 digits (9 for legacy storage)');
  if Length(Result)=12 then Result:=Copy(Result,1,3)+' '+Copy(Result,4,3)+' '+Copy(Result,7,3)+' '+Copy(Result,10,3)
  else Result := Copy(Result, 1, 3) + ' ' + Copy(Result, 4, 3) + ' ' + Copy(Result, 7, 3);
end;

constructor TOpaqueClientLogin.Create(ALibrary: TOpaqueCryptoLibrary;
  AHandle: Pointer);
begin
  inherited Create;
  FLibrary := ALibrary;
  FHandle := AHandle;
end;

destructor TOpaqueClientLogin.Destroy;
begin
  if Assigned(FHandle) and Assigned(FLibrary) then
    FLibrary.FClientLoginFree(FHandle);
  FHandle := nil;
  inherited Destroy;
end;

procedure TOpaqueClientLogin.Finish(const AResponse: TBytes;
  out AFinalization, ASessionKey: TBytes);
var
  FinalizationBuffer: TLaCryptoBuffer;
  SessionKeyBuffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  if not Assigned(FHandle) then
    raise ELetsAssistCrypto.Create('OPAQUE client login state is not available');
  FinalizationBuffer := Default(TLaCryptoBuffer);
  SessionKeyBuffer := Default(TLaCryptoBuffer);
  Status := FLibrary.FClientLoginFinish(FHandle, BytesPointer(AResponse),
    Length(AResponse), @FinalizationBuffer, @SessionKeyBuffer);
  try
    FLibrary.RaiseForStatus(Status, 'OPAQUE client login finish');
    AFinalization := FLibrary.CopyAndFreeBuffer(FinalizationBuffer);
    ASessionKey := FLibrary.CopyAndFreeBuffer(SessionKeyBuffer);
    if Length(ASessionKey) <> LETSASSIST_SESSION_KEY_SIZE then
      raise ELetsAssistCrypto.Create('OPAQUE returned an invalid session key');
  finally
    FLibrary.FBufferFree(@FinalizationBuffer);
    FLibrary.FBufferFree(@SessionKeyBuffer);
  end;
end;

constructor TOpaqueServerLogin.Create(ALibrary: TOpaqueCryptoLibrary;
  AHandle: Pointer);
begin
  inherited Create;
  FLibrary := ALibrary;
  FHandle := AHandle;
end;

destructor TOpaqueServerLogin.Destroy;
begin
  if Assigned(FHandle) and Assigned(FLibrary) then
    FLibrary.FServerLoginFree(FHandle);
  FHandle := nil;
  inherited Destroy;
end;

function TOpaqueServerLogin.Finish(const AFinalization: TBytes): TBytes;
var
  SessionKeyBuffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  Result := nil;
  if not Assigned(FHandle) then
    raise ELetsAssistCrypto.Create('OPAQUE server login state is not available');
  SessionKeyBuffer := Default(TLaCryptoBuffer);
  Status := FLibrary.FServerLoginFinish(FHandle, BytesPointer(AFinalization),
    Length(AFinalization), @SessionKeyBuffer);
  try
    FLibrary.RaiseForStatus(Status, 'OPAQUE server login finish');
    Result := FLibrary.CopyAndFreeBuffer(SessionKeyBuffer);
    if Length(Result) <> LETSASSIST_SESSION_KEY_SIZE then
      raise ELetsAssistCrypto.Create('OPAQUE returned an invalid session key');
  finally
    FLibrary.FBufferFree(@SessionKeyBuffer);
  end;
end;

constructor TOpaqueServer.Create(ALibrary: TOpaqueCryptoLibrary;
  AHandle: Pointer);
begin
  inherited Create;
  FLibrary := ALibrary;
  FHandle := AHandle;
end;

destructor TOpaqueServer.Destroy;
begin
  if Assigned(FHandle) and Assigned(FLibrary) then
    FLibrary.FServerFree(FHandle);
  FHandle := nil;
  inherited Destroy;
end;

function TOpaqueServer.StartLogin(const ARequest, ASessionContext: TBytes;
  out AResponse: TBytes): TOpaqueServerLogin;
var
  LoginHandle: Pointer;
  ResponseBuffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  Result := nil;
  AResponse := nil;
  if not Assigned(FHandle) then
    raise ELetsAssistCrypto.Create('OPAQUE server state is not available');
  LoginHandle := nil;
  ResponseBuffer := Default(TLaCryptoBuffer);
  Status := FLibrary.FServerLoginStart(FHandle, BytesPointer(ARequest),
    Length(ARequest), BytesPointer(ASessionContext), Length(ASessionContext),
    @LoginHandle, @ResponseBuffer);
  try
    FLibrary.RaiseForStatus(Status, 'OPAQUE server login start');
    AResponse := FLibrary.CopyAndFreeBuffer(ResponseBuffer);
    Result := TOpaqueServerLogin.Create(FLibrary, LoginHandle);
    LoginHandle := nil;
  finally
    FLibrary.FBufferFree(@ResponseBuffer);
    if Assigned(LoginHandle) then
      FLibrary.FServerLoginFree(LoginHandle);
  end;
end;

constructor TOpaqueCryptoLibrary.Create(const ALibraryName: string);
var
  AbiVersion: TLaCryptoAbiVersion;
begin
  inherited Create;
  FLibrary := Dynlibs.LoadLibrary(ALibraryName);
  if FLibrary = NilHandle then
    raise ELetsAssistCrypto.CreateFmt('Unable to load crypto library: %s',
      [ALibraryName]);
  try
    Pointer(AbiVersion) := LoadSymbol('la_crypto_abi_version');
    Pointer(FBufferFree) := LoadSymbol('la_crypto_buffer_free');
    Pointer(FRandomBytes) := LoadSymbol('la_crypto_random_bytes');
    Pointer(FDeriveKey) := LoadSymbol('la_derive_key');
    Pointer(FSeal) := LoadSymbol('la_seal');
    Pointer(FOpen) := LoadSymbol('la_open');
    Pointer(FEd25519Generate) := LoadSymbol('la_ed25519_generate');
    Pointer(FEd25519PublicKey) := LoadSymbol('la_ed25519_public_key');
    Pointer(FEd25519Sign) := LoadSymbol('la_ed25519_sign');
    Pointer(FEd25519Verify) := LoadSymbol('la_ed25519_verify');
    Pointer(FClientLoginFinish) := LoadSymbol('la_opaque_client_login_finish');
    Pointer(FClientLoginFree) := LoadSymbol('la_opaque_client_login_free');
    Pointer(FClientLoginStart) := LoadSymbol('la_opaque_client_login_start');
    Pointer(FServerCreate) := LoadSymbol('la_opaque_server_create');
    Pointer(FServerFree) := LoadSymbol('la_opaque_server_free');
    Pointer(FServerLoginFinish) := LoadSymbol('la_opaque_server_login_finish');
    Pointer(FServerLoginFree) := LoadSymbol('la_opaque_server_login_free');
    Pointer(FServerLoginStart) := LoadSymbol('la_opaque_server_login_start');
    if AbiVersion() <> LETSASSIST_CRYPTO_ABI_VERSION then
      raise ELetsAssistCrypto.CreateFmt('Unsupported crypto ABI version: %d',
        [AbiVersion()]);
  except
    Dynlibs.UnloadLibrary(FLibrary);
    FLibrary := NilHandle;
    raise;
  end;
end;

function TOpaqueCryptoLibrary.RandomBytes(ACount: SizeInt): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  Result := nil;
  if ACount <= 0 then
    raise ELetsAssistCrypto.Create('Random byte count must be positive');
  Buffer := Default(TLaCryptoBuffer);
  Status := FRandomBytes(ACount, @Buffer);
  try
    RaiseForStatus(Status, 'Operating-system random byte generation');
    Result := CopyAndFreeBuffer(Buffer);
  finally
    FBufferFree(@Buffer);
  end;
end;

function TOpaqueCryptoLibrary.GenerateDeviceId: string;
var
  Random: TBytes;
  Value: Cardinal;
begin
  Value := 0;
  repeat
    Random := RandomBytes(SizeOf(Value));
    try
      Move(Random[0], Value, SizeOf(Value));
    finally
      SecureClearBytes(Random);
    end;
  until QWord(Value) < QWord(SUPPORT_ID_REJECTION_LIMIT);
  Value := Value mod SUPPORT_ID_RANGE;
  Result := Format('%.3d %.3d %.3d', [Value div 1000000,
    (Value div 1000) mod 1000, Value mod 1000]);
end;

function TOpaqueCryptoLibrary.GenerateDeviceKeyIdentity: string;
const
  HEX_DIGITS: array[0..15] of Char =
    ('0', '1', '2', '3', '4', '5', '6', '7',
     '8', '9', 'a', 'b', 'c', 'd', 'e', 'f');
var
  Index: SizeInt;
  Random: TBytes;
begin
  Result := '';
  Random := RandomBytes(16);
  try
    for Index := 0 to High(Random) do
      Result := Result + HEX_DIGITS[Random[Index] shr 4] +
        HEX_DIGITS[Random[Index] and $0F];
  finally
    SecureClearBytes(Random);
  end;
end;

function TOpaqueCryptoLibrary.GenerateTemporaryPassword: string;
var
  Candidate: Byte;
  Index: SizeInt;
  Random: TBytes;
begin
  Result := '';
  while Length(Result) < TEMPORARY_PASSWORD_LENGTH do
  begin
    Random := RandomBytes(TEMPORARY_PASSWORD_LENGTH);
    try
      for Index := 0 to High(Random) do
      begin
        Candidate := Random[Index];
        if Candidate >= TEMPORARY_PASSWORD_REJECTION_LIMIT then
          Continue;
        Result := Result + TEMPORARY_PASSWORD_ALPHABET[
          (Candidate mod Length(TEMPORARY_PASSWORD_ALPHABET)) + 1];
        if Length(Result) = TEMPORARY_PASSWORD_LENGTH then
          Break;
      end;
    finally
      SecureClearBytes(Random);
    end;
  end;
end;

function TOpaqueCryptoLibrary.GenerateReplacementTemporaryPassword(
  const ACurrentPassword: string): string;
const
  MAXIMUM_GENERATION_ATTEMPTS = 16;
var
  Attempt: Integer;
begin
  Result := '';
  for Attempt := 1 to MAXIMUM_GENERATION_ATTEMPTS do
  begin
    Result := GenerateTemporaryPassword;
    if Result <> ACurrentPassword then
      Exit;
    SecureClearString(Result);
  end;
  raise ELetsAssistCrypto.Create(
    'Could not generate a distinct temporary password');
end;

function CheckTemporaryPassword(const AValue: string): TTemporaryPasswordFault;
var
  Character: Char;
  Index: SizeInt;
  Trimmed: string;
begin
  Trimmed := Trim(AValue);
  if Length(Trimmed) <> TEMPORARY_PASSWORD_LENGTH then
  begin
    Result := tpfLength;
    Exit;
  end;
  for Index := 1 to Length(Trimmed) do
  begin
    Character := Trimmed[Index];
    if Pos(Character, TEMPORARY_PASSWORD_ALPHABET) = 0 then
    begin
      Result := tpfAlphabet;
      Exit;
    end;
  end;
  Result := tpfNone;
end;

function NormalizeTemporaryPassword(const AValue: string): string;
begin
  Result := Trim(AValue);
  case CheckTemporaryPassword(Result) of
    tpfLength:
      raise ELetsAssistCrypto.Create(
        'Temporary password must contain exactly 8 characters');
    tpfAlphabet:
      raise ELetsAssistCrypto.Create(
        'Temporary password may contain only lowercase letters and digits, excluding l');
    tpfNone: ;
  end;
end;

destructor TOpaqueCryptoLibrary.Destroy;
begin
  if FLibrary <> NilHandle then
    Dynlibs.UnloadLibrary(FLibrary);
  FLibrary := NilHandle;
  inherited Destroy;
end;

function TOpaqueCryptoLibrary.LoadSymbol(const AName: string): Pointer;
begin
  Result := Dynlibs.GetProcedureAddress(FLibrary, PChar(AName));
  if not Assigned(Result) then
    raise ELetsAssistCrypto.CreateFmt('Crypto ABI symbol is missing: %s',
      [AName]);
end;

procedure TOpaqueCryptoLibrary.RaiseForStatus(AStatus: LongInt;
  const AOperation: string);
begin
  if AStatus = LA_CRYPTO_OK then
    Exit;
  if AStatus = LA_CRYPTO_AUTH_FAILED then
    raise EOpaqueAuthenticationFailed.Create('Authentication failed');
  raise ELetsAssistCrypto.CreateFmt('%s failed with status %d',
    [AOperation, AStatus]);
end;

procedure TOpaqueCryptoLibrary.GenerateSigningKey(out ASecret,
  APublic: TBytes);
var
  PublicBuffer: TLaCryptoBuffer;
  SecretBuffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  ASecret := nil;
  APublic := nil;
  SecretBuffer := Default(TLaCryptoBuffer);
  PublicBuffer := Default(TLaCryptoBuffer);
  Status := FEd25519Generate(@SecretBuffer, @PublicBuffer);
  if Status <> LA_CRYPTO_OK then
    raise ELetsAssistCrypto.CreateFmt('Signing key generation failed: %d',
      [Status]);
  ASecret := CopyAndFreeBuffer(SecretBuffer);
  APublic := CopyAndFreeBuffer(PublicBuffer);
end;

function TOpaqueCryptoLibrary.SigningPublicKey(const ASecret: TBytes): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  if Length(ASecret) <> LETSASSIST_ED25519_SECRET_SIZE then
    raise ELetsAssistCrypto.Create('The signing key has the wrong length');
  Buffer := Default(TLaCryptoBuffer);
  Status := FEd25519PublicKey(@ASecret[0], Length(ASecret), @Buffer);
  if Status <> LA_CRYPTO_OK then
    raise ELetsAssistCrypto.CreateFmt('Signing key derivation failed: %d',
      [Status]);
  Result := CopyAndFreeBuffer(Buffer);
end;

function TOpaqueCryptoLibrary.Sign(const ASecret, AMessage: TBytes): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Payload: PByte;
  Status: LongInt;
begin
  if Length(ASecret) <> LETSASSIST_ED25519_SECRET_SIZE then
    raise ELetsAssistCrypto.Create('The signing key has the wrong length');
  Buffer := Default(TLaCryptoBuffer);
  if Length(AMessage) = 0 then
    Payload := nil
  else
    Payload := @AMessage[0];
  Status := FEd25519Sign(@ASecret[0], Length(ASecret), Payload,
    Length(AMessage), @Buffer);
  if Status <> LA_CRYPTO_OK then
    raise ELetsAssistCrypto.CreateFmt('Signing failed: %d', [Status]);
  Result := CopyAndFreeBuffer(Buffer);
end;

function BytesOrNil(const AValue: TBytes): PByte;
begin
  if Length(AValue) = 0 then
    Result := nil
  else
    Result := @AValue[0];
end;

function TOpaqueCryptoLibrary.DeriveKey(const AMaterial: TBytes;
  const ALabel: string): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Status: LongInt;
  Tag: UTF8String;
begin
  if Length(AMaterial) = 0 then
    raise ELetsAssistCrypto.Create('Key material is required');
  Tag := UTF8Encode(ALabel);
  if (Tag = '') or (Length(Tag) > 255) then
    raise ELetsAssistCrypto.Create('A key label must be 1 to 255 bytes');
  Buffer := Default(TLaCryptoBuffer);
  Status := FDeriveKey(@AMaterial[0], Length(AMaterial), @Tag[1], Length(Tag),
    @Buffer);
  try
    RaiseForStatus(Status, 'Key derivation');
    Result := CopyAndFreeBuffer(Buffer);
  finally
    FBufferFree(@Buffer);
  end;
end;

function TOpaqueCryptoLibrary.Seal(const AKey, AAssociated,
  APlain: TBytes): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  if Length(AKey) <> LETSASSIST_SEAL_KEY_SIZE then
    raise ELetsAssistCrypto.Create('The sealing key has the wrong length');
  if Length(APlain) = 0 then
    raise ELetsAssistCrypto.Create('There is nothing to seal');
  Buffer := Default(TLaCryptoBuffer);
  Status := FSeal(@AKey[0], Length(AKey), BytesOrNil(AAssociated),
    Length(AAssociated), @APlain[0], Length(APlain), @Buffer);
  try
    RaiseForStatus(Status, 'Sealing');
    Result := CopyAndFreeBuffer(Buffer);
  finally
    FBufferFree(@Buffer);
  end;
end;

function TOpaqueCryptoLibrary.Open(const AKey, AAssociated,
  ASealed: TBytes): TBytes;
var
  Buffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  if Length(AKey) <> LETSASSIST_SEAL_KEY_SIZE then
    raise ELetsAssistCrypto.Create('The sealing key has the wrong length');
  if Length(ASealed) < LETSASSIST_SEAL_NONCE_SIZE + LETSASSIST_SEAL_TAG_SIZE then
    raise ESealedEnvelopeRejected.Create('The envelope is too short to be one');
  Buffer := Default(TLaCryptoBuffer);
  Status := FOpen(@AKey[0], Length(AKey), BytesOrNil(AAssociated),
    Length(AAssociated), @ASealed[0], Length(ASealed), @Buffer);
  try
    if Status = LA_CRYPTO_AUTH_FAILED then
      raise ESealedEnvelopeRejected.Create('The envelope was not sealed for ' +
        'this key, or has been changed');
    RaiseForStatus(Status, 'Opening a sealed envelope');
    Result := CopyAndFreeBuffer(Buffer);
  finally
    FBufferFree(@Buffer);
  end;
end;

function TOpaqueCryptoLibrary.VerifySignature(const APublic, AMessage,
  ASignature: TBytes): Boolean;
var
  Payload: PByte;
  Status: LongInt;
begin
  if (Length(APublic) <> LETSASSIST_ED25519_PUBLIC_SIZE) or
    (Length(ASignature) <> LETSASSIST_ED25519_SIGNATURE_SIZE) then
  begin
    Result := False;
    Exit;
  end;
  if Length(AMessage) = 0 then
    Payload := nil
  else
    Payload := @AMessage[0];
  Status := FEd25519Verify(@APublic[0], Length(APublic), Payload,
    Length(AMessage), @ASignature[0], Length(ASignature));
  Result := Status = LA_CRYPTO_OK;
end;

function TOpaqueCryptoLibrary.CopyAndFreeBuffer(
  var ABuffer: TLaCryptoBuffer): TBytes;
begin
  Result := nil;
  try
    if ABuffer.Length > High(SizeInt) then
      raise ELetsAssistCrypto.Create('Crypto output is too large');
    SetLength(Result, SizeInt(ABuffer.Length));
    if ABuffer.Length > 0 then
    begin
      if not Assigned(ABuffer.Data) then
        raise ELetsAssistCrypto.Create('Crypto output pointer is missing');
      Move(ABuffer.Data^, Result[0], ABuffer.Length);
    end;
  finally
    FBufferFree(@ABuffer);
  end;
end;

function TOpaqueCryptoLibrary.CreateServer(const APassword,
  AServerIdentity: TBytes): TOpaqueServer;
var
  Handle: Pointer;
  Status: LongInt;
begin
  Result := nil;
  Handle := nil;
  Status := FServerCreate(BytesPointer(APassword), Length(APassword),
    BytesPointer(AServerIdentity), Length(AServerIdentity), @Handle);
  try
    RaiseForStatus(Status, 'OPAQUE server creation');
    Result := TOpaqueServer.Create(Self, Handle);
    Handle := nil;
  finally
    if Assigned(Handle) then
      FServerFree(Handle);
  end;
end;

function TOpaqueCryptoLibrary.StartClientLogin(const APassword,
  AServerIdentity, ASessionContext: TBytes; out ARequest: TBytes):
  TOpaqueClientLogin;
var
  Handle: Pointer;
  RequestBuffer: TLaCryptoBuffer;
  Status: LongInt;
begin
  Result := nil;
  ARequest := nil;
  Handle := nil;
  RequestBuffer := Default(TLaCryptoBuffer);
  Status := FClientLoginStart(BytesPointer(APassword), Length(APassword),
    BytesPointer(AServerIdentity), Length(AServerIdentity),
    BytesPointer(ASessionContext), Length(ASessionContext), @Handle,
    @RequestBuffer);
  try
    RaiseForStatus(Status, 'OPAQUE client login start');
    ARequest := CopyAndFreeBuffer(RequestBuffer);
    Result := TOpaqueClientLogin.Create(Self, Handle);
    Handle := nil;
  finally
    FBufferFree(@RequestBuffer);
    if Assigned(Handle) then
      FClientLoginFree(Handle);
  end;
end;

end.
