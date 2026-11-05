program CryptoPascalTests;

{$mode objfpc}{$H+}

uses
  {$ifdef unix}cthreads,{$endif}
  LetsAssistCrypto,
  SysUtils;

function CompareByteArrays(const ALeft, ARight: TBytes): Boolean;
var
  Index: SizeInt;
begin
  Result := Length(ALeft) = Length(ARight);
  if not Result then
    Exit;
  for Index := 0 to High(ALeft) do
    if ALeft[Index] <> ARight[Index] then
      Exit(False);
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Utf8Bytes(const AValue: UTF8String): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AValue));
  if Length(AValue) > 0 then
    Move(AValue[1], Result[0], Length(AValue));
end;

function SameBytes(const A, B: TBytes): Boolean;
var
  Index: Integer;
begin
  Result := Length(A) = Length(B);
  if not Result then
    Exit;
  for Index := 0 to High(A) do
    if A[Index] <> B[Index] then
      Exit(False);
end;

{ What the admission's shared key is for: sealing the network credential that
  crosses a relay nobody trusts. Both sides derive the same key from the same
  material and label, an envelope opens only under that key and that
  associated data, and sealing the same thing twice never looks the same. }
procedure RunSealing(ALibrary: TOpaqueCryptoLibrary);
var
  Associated: TBytes;
  Key: TBytes;
  Material: TBytes;
  Opened: TBytes;
  OtherKey: TBytes;
  Plain: TBytes;
  Rejected: Boolean;
  Sealed: TBytes;
  SealedAgain: TBytes;
  Tampered: TBytes;
begin
  Material := ALibrary.RandomBytes(LETSASSIST_SESSION_KEY_SIZE);
  Key := ALibrary.DeriveKey(Material, 'netbird credential');
  Check(Length(Key) = LETSASSIST_SEAL_KEY_SIZE,
    'The derived key has the wrong length');
  Check(SameBytes(Key, ALibrary.DeriveKey(Material, 'netbird credential')),
    'Deriving the same key twice gave different keys');
  OtherKey := ALibrary.DeriveKey(Material, 'something else');
  Check(not SameBytes(Key, OtherKey), 'Two labels derived the same key');

  Plain := TEncoding.UTF8.GetBytes('61EA4C2B-9988-4A8B-9F81-09219D80D8D2');
  Associated := TEncoding.UTF8.GetBytes('assistant-to-receiver');
  Sealed := ALibrary.Seal(Key, Associated, Plain);
  Check(Length(Sealed) = LETSASSIST_SEAL_NONCE_SIZE + Length(Plain) +
    LETSASSIST_SEAL_TAG_SIZE, 'The sealed envelope has the wrong length');
  Opened := ALibrary.Open(Key, Associated, Sealed);
  Check(SameBytes(Opened, Plain), 'The envelope did not open to what was sealed');

  SealedAgain := ALibrary.Seal(Key, Associated, Plain);
  Check(not SameBytes(Sealed, SealedAgain),
    'Sealing the same thing twice produced the same envelope');

  Rejected := False;
  try
    ALibrary.Open(OtherKey, Associated, Sealed);
  except
    on ESealedEnvelopeRejected do
      Rejected := True;
  end;
  Check(Rejected, 'Another key opened the envelope');

  Rejected := False;
  try
    ALibrary.Open(Key, TEncoding.UTF8.GetBytes('receiver-to-assistant'),
      Sealed);
  except
    on ESealedEnvelopeRejected do
      Rejected := True;
  end;
  Check(Rejected, 'Other associated data opened the envelope');

  Tampered := Copy(Sealed);
  Tampered[LETSASSIST_SEAL_NONCE_SIZE] := Tampered[LETSASSIST_SEAL_NONCE_SIZE]
    xor 1;
  Rejected := False;
  try
    ALibrary.Open(Key, Associated, Tampered);
  except
    on ESealedEnvelopeRejected do
      Rejected := True;
  end;
  Check(Rejected, 'A changed envelope opened');
end;

procedure RunLogin(ALibrary: TOpaqueCryptoLibrary;
  const AServerPassword, AClientPassword: UTF8String;
  AExpectSuccess: Boolean);
var
  ClientKey: TBytes;
  ClientLogin: TOpaqueClientLogin;
  CredentialFinalization: TBytes;
  Identity: TBytes;
  Password: TBytes;
  Request: TBytes;
  Response: TBytes;
  Server: TOpaqueServer;
  ServerKey: TBytes;
  ServerLogin: TOpaqueServerLogin;
  SessionContext: TBytes;
begin
  ClientKey := nil;
  ClientLogin := nil;
  CredentialFinalization := nil;
  Identity := Utf8Bytes('letsassist-pascal-test');
  Password := Utf8Bytes(AServerPassword);
  Request := nil;
  Response := nil;
  Server := ALibrary.CreateServer(Password, Identity);
  SecureClearBytes(Password);
  ServerKey := nil;
  ServerLogin := nil;
  SessionContext := Utf8Bytes('letsassist-pascal-context-0001');
  try
    Password := Utf8Bytes(AClientPassword);
    ClientLogin := ALibrary.StartClientLogin(Password, Identity,
      SessionContext, Request);
    SecureClearBytes(Password);
    ServerLogin := Server.StartLogin(Request, SessionContext, Response);
    try
      ClientLogin.Finish(Response, CredentialFinalization, ClientKey);
      Check(AExpectSuccess, 'Wrong password was accepted');
      ServerKey := ServerLogin.Finish(CredentialFinalization);
      Check(Length(ClientKey) = LETSASSIST_SESSION_KEY_SIZE,
        'Invalid client key length');
      Check(Length(ServerKey) = Length(ClientKey),
        'Session key length mismatch');
      Check(CompareMem(@ClientKey[0], @ServerKey[0], Length(ClientKey)),
        'Client and server session keys differ');
    except
      on E: EOpaqueAuthenticationFailed do
      begin
        Check(not AExpectSuccess, 'Correct password was rejected');
        Check(Length(ClientKey) = 0, 'Failed login returned a client key');
        Check(Length(CredentialFinalization) = 0,
          'Failed login returned a finalization');
      end;
    end;
  finally
    SecureClearBytes(Password);
    SecureClearBytes(ServerKey);
    SecureClearBytes(ClientKey);
    SecureClearBytes(CredentialFinalization);
    SecureClearBytes(Response);
    SecureClearBytes(Request);
    SecureClearBytes(SessionContext);
    SecureClearBytes(Identity);
    ServerLogin.Free;
    ClientLogin.Free;
    Server.Free;
  end;
end;

var
  Crypto: TOpaqueCryptoLibrary;
  FirstDeviceId: string;
  FirstPassword: string;
  Index: SizeInt;
  InvalidPasswordRejected: Boolean;
  LibraryName: string;
  PreviousPassword: string;
  Sample: Integer;
  OtherPublic: TBytes;
  OtherSecret: TBytes;
  SensitiveText: string;
  Signature: TBytes;
  SignedMessage: TBytes;
  SigningPublic: TBytes;
  SigningSecret: TBytes;
begin
  Crypto := nil;
  try
    LibraryName := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
      {$ifdef darwin}'libletsassist_crypto.dylib'{$else}
      {$ifdef linux}'libletsassist_crypto.so'{$else}'letsassist_crypto.dll'{$endif}{$endif};
    Crypto := TOpaqueCryptoLibrary.Create(LibraryName);
    Check(SizeOf(TLaCryptoBuffer) = 16, 'Unexpected crypto buffer ABI size');
    FirstDeviceId := Crypto.GenerateDeviceId;
    Check(Length(FirstDeviceId) = 11, 'Generated device ID format is invalid');
    Check((FirstDeviceId[4] = ' ') and (FirstDeviceId[8] = ' '),
      'Generated device ID separators are invalid');
    Check(NormalizeDeviceId(StringReplace(FirstDeviceId, ' ', '-',
      [rfReplaceAll])) = FirstDeviceId, 'Device ID normalization failed');
    WriteLn('Pascal 9-digit device ID generation: OK');
    for Sample := 1 to 2048 do
    begin
      FirstPassword := Crypto.GenerateTemporaryPassword;
      Check(Length(FirstPassword) = 8,
        'Generated temporary password length is invalid');
      for Index := 1 to Length(FirstPassword) do
      begin
        Check(FirstPassword[Index] in ['a'..'z', '0'..'9'],
          'Generated temporary password contains an invalid character');
        Check(FirstPassword[Index] <> 'l',
          'Generated temporary password contains ambiguous lowercase l');
      end;
    end;
    Check(NormalizeTemporaryPassword(FirstPassword) = FirstPassword,
      'Temporary password normalization failed');
    InvalidPasswordRejected := False;
    try
      NormalizeTemporaryPassword('ABC12345');
    except
      on E: ELetsAssistCrypto do
        InvalidPasswordRejected := True;
    end;
    Check(InvalidPasswordRejected,
      'Invalid temporary password alphabet was accepted');
    InvalidPasswordRejected := False;
    try
      NormalizeTemporaryPassword('abc1l234');
    except
      on E: ELetsAssistCrypto do
        InvalidPasswordRejected := True;
    end;
    Check(InvalidPasswordRejected,
      'Ambiguous lowercase l was accepted in a temporary password');
    { The dialog that asks for the password enables its button from this, so
      it has to agree with what the session will accept. A password refused
      after the window closed used to leave the session waiting for one that
      would never arrive. }
    Check(CheckTemporaryPassword(FirstPassword) = tpfNone,
      'A generated temporary password was not recognised as valid');
    Check(CheckTemporaryPassword('  ' + FirstPassword + ' ') = tpfNone,
      'Surrounding blanks made a valid temporary password invalid');
    Check(CheckTemporaryPassword('') = tpfLength,
      'An empty temporary password was not reported as the wrong length');
    Check(CheckTemporaryPassword('abc1234') = tpfLength,
      'A seven-character temporary password was accepted');
    Check(CheckTemporaryPassword('abc123456') = tpfLength,
      'A nine-character temporary password was accepted');
    Check(CheckTemporaryPassword('ABC12345') = tpfAlphabet,
      'Upper case was not reported as an alphabet fault');
    Check(CheckTemporaryPassword('abc1l234') = tpfAlphabet,
      'Ambiguous lowercase l was not reported as an alphabet fault');
    WriteLn('Pascal 8-character password generation without lowercase l: OK');

    { The rendezvous accepts a claim on an identity only from whoever can sign
      for the public key that made it, so this is the piece the whole identity
      model rests on. }
    Crypto.GenerateSigningKey(SigningSecret, SigningPublic);
    Check(Length(SigningSecret) = LETSASSIST_ED25519_SECRET_SIZE,
      'The signing secret was not 32 bytes');
    Check(Length(SigningPublic) = LETSASSIST_ED25519_PUBLIC_SIZE,
      'The signing public key was not 32 bytes');
    Check(CompareByteArrays(Crypto.SigningPublicKey(SigningSecret),
      SigningPublic), 'A public key derived twice was not the same key');

    SignedMessage := BytesOf('letsassist|v1|identity|new|1|nonce');
    Signature := Crypto.Sign(SigningSecret, SignedMessage);
    Check(Length(Signature) = LETSASSIST_ED25519_SIGNATURE_SIZE,
      'The signature was not 64 bytes');
    Check(Crypto.VerifySignature(SigningPublic, SignedMessage, Signature),
      'A signature did not verify against the key that made it');

    { A statement that differs by one byte is a different statement, which is
      the property that makes binding a signature to an identity work. }
    SignedMessage[0] := Byte(Ord('L'));
    Check(not Crypto.VerifySignature(SigningPublic, SignedMessage, Signature),
      'A signature verified against a message it was not made for');

    Crypto.GenerateSigningKey(OtherSecret, OtherPublic);
    Check(not CompareByteArrays(SigningPublic, OtherPublic),
      'Two generated signing keys were the same');
    SignedMessage := BytesOf('letsassist|v1|identity|new|1|nonce');
    Check(not Crypto.VerifySignature(OtherPublic, SignedMessage, Signature),
      'A signature verified against a key that did not make it');
    WriteLn('Pascal Ed25519 signing and verification: OK');
    SensitiveText := 'temporary-sensitive-value';
    SecureClearString(SensitiveText);
    Check(SensitiveText = '', 'Sensitive string was not cleared');
    for Sample := 1 to 256 do
    begin
      PreviousPassword := FirstPassword;
      FirstPassword := Crypto.GenerateReplacementTemporaryPassword(
        PreviousPassword);
      Check(FirstPassword <> PreviousPassword,
        'Replacement temporary password repeated the previous value');
      Check(Length(FirstPassword) = 8,
        'Replacement temporary password length is invalid');
      Check(Pos('l', FirstPassword) = 0,
        'Replacement temporary password contains lowercase l');
      SecureClearString(PreviousPassword);
    end;
    WriteLn('Pascal distinct temporary-password rotation: OK');
    RunLogin(Crypto, 'a1b2c3d4', 'a1b2c3d4', True);
    WriteLn('Pascal OPAQUE correct password and shared key: OK');
    RunLogin(Crypto, 'a1b2c3d4', 'z9y8x7w6', False);
    WriteLn('Pascal OPAQUE wrong password rejection: OK');
    RunSealing(Crypto);
    WriteLn('Pascal sealed envelope round trip and refusals: OK');
    WriteLn('LetsAssist Pascal crypto binding tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
  Crypto.Free;
end.
