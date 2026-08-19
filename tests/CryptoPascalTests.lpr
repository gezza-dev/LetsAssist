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
  FirstCode: string;
  Crypto: TOpaqueCryptoLibrary;
  LibraryName: string;
  SecondCode: string;
begin
  Crypto := nil;
  try
    LibraryName := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
      'letsassist_crypto.dll';
    Crypto := TOpaqueCryptoLibrary.Create(LibraryName);
    Check(SizeOf(TLaCryptoBuffer) = 16, 'Unexpected crypto buffer ABI size');
    FirstCode := Crypto.GenerateSupportCode;
    SecondCode := Crypto.GenerateSupportCode;
    Check(Length(FirstCode) = 11, 'Generated support ID format is invalid');
    Check((FirstCode[4] = ' ') and (FirstCode[8] = ' '),
      'Generated support ID separators are invalid');
    Check(NormalizeSupportCode(StringReplace(FirstCode, ' ', '-',
      [rfReplaceAll])) = FirstCode, 'Support ID normalization failed');
    Check(FirstCode <> SecondCode, 'Generated support IDs unexpectedly match');
    WriteLn('Pascal 9-digit temporary support ID generation: OK');
    RunLogin(Crypto, '123 456 789', '123 456 789', True);
    WriteLn('Pascal OPAQUE correct password and shared key: OK');
    RunLogin(Crypto, '123 456 789', '987 654 321', False);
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
