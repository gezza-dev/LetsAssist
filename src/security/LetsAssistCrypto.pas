unit LetsAssistCrypto;

{$mode objfpc}{$H+}

interface

uses
  Dynlibs,
  SysUtils;

const
  LETSASSIST_CRYPTO_ABI_VERSION = 2;
  LETSASSIST_SESSION_KEY_SIZE = 64;

type
  ELetsAssistCrypto = class(Exception);
  EOpaqueAuthenticationFailed = class(ELetsAssistCrypto);

  TLaCryptoBuffer = record
    Data: PByte;
    Length: SizeUInt;
  end;
  PLaCryptoBuffer = ^TLaCryptoBuffer;

  TLaCryptoAbiVersion = function: Cardinal; cdecl;
  TLaCryptoRandomBytes = function(ALength: SizeUInt;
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
    FRandomBytes: TLaCryptoRandomBytes;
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
    function GenerateSupportCode: string;
    function RandomBytes(ACount: SizeInt): TBytes;
    function StartClientLogin(const APassword, AServerIdentity,
      ASessionContext: TBytes; out ARequest: TBytes): TOpaqueClientLogin;
  end;

procedure SecureClearBytes(var AValue: TBytes);
function NormalizeSupportCode(const AValue: string): string;

implementation

const
  LA_CRYPTO_OK = 0;
  LA_CRYPTO_AUTH_FAILED = 3;
  SUPPORT_CODE_ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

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

function NormalizeSupportCode(const AValue: string): string;
var
  Character: Char;
  Index: SizeInt;
begin
  Result := '';
  for Index := 1 to Length(AValue) do
  begin
    Character := UpCase(AValue[Index]);
    if Character in ['-', ' '] then
      Continue;
    if Pos(Character, SUPPORT_CODE_ALPHABET) = 0 then
      raise ELetsAssistCrypto.Create('Support code contains an invalid character');
    Result := Result + Character;
  end;
  if Length(Result) <> 16 then
    raise ELetsAssistCrypto.Create('Support code must contain 16 characters');
  Result := Copy(Result, 1, 4) + '-' + Copy(Result, 5, 4) + '-' +
    Copy(Result, 9, 4) + '-' + Copy(Result, 13, 4);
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

function TOpaqueCryptoLibrary.GenerateSupportCode: string;
var
  BitBuffer: Cardinal;
  BitCount: Integer;
  CharacterIndex: Integer;
  Index: SizeInt;
  Random: TBytes;
begin
  Result := '';
  Random := RandomBytes(10);
  try
    BitBuffer := 0;
    BitCount := 0;
    for Index := 0 to High(Random) do
    begin
      BitBuffer := (BitBuffer shl 8) or Random[Index];
      Inc(BitCount, 8);
      while BitCount >= 5 do
      begin
        Dec(BitCount, 5);
        CharacterIndex := (BitBuffer shr BitCount) and $1F;
        Result := Result + SUPPORT_CODE_ALPHABET[CharacterIndex + 1];
        if (Length(Result) in [4, 9, 14]) then
          Result := Result + '-';
      end;
    end;
  finally
    SecureClearBytes(Random);
  end;
  Result := NormalizeSupportCode(Result);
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
