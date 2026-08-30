program CryptoPascalTests;

{$mode objfpc}{$H+}

uses
  LetsAssistCrypto,
  SysUtils;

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
  SensitiveText: string;
begin
  Crypto := nil;
  try
    LibraryName := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
      'letsassist_crypto.dll';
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
