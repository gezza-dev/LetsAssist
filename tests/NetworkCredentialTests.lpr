program NetworkCredentialTests;

{$mode objfpc}{$H+}

{ The setup key on its way across the relay.

  The envelope must open on the machine it was sealed for, under the key its
  admission produced, and nowhere else: not on another identity, not under
  another session's key, not after a byte has changed, and not played back in
  the other direction. Those are the properties that make it safe to let a
  service nobody trusts carry the one credential that opens a private
  network. }

uses
  LetsAssistCrypto,
  LetsAssistNetworkCredential,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function Refused(ACrypto: TOpaqueCryptoLibrary; const AKey: TBytes;
  const AIdentity: string; const AEnvelope: UTF8String): Boolean;
begin
  Result := False;
  try
    OpenNetworkCredential(ACrypto, AKey, AIdentity, AEnvelope);
  except
    on ENetworkCredential do
      Result := True;
  end;
end;

var
  Credential: TNetworkCredential;
  Crypto: TOpaqueCryptoLibrary;
  Envelope: UTF8String;
  Opened: TNetworkCredential;
  OtherSession: TBytes;
  SessionKey: TBytes;
  Tampered: UTF8String;
begin
  Crypto := nil;
  try
    Crypto := TOpaqueCryptoLibrary.Create(
      IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
      'letsassist_crypto.dll');
    SessionKey := Crypto.RandomBytes(LETSASSIST_SESSION_KEY_SIZE);
    OtherSession := Crypto.RandomBytes(LETSASSIST_SESSION_KEY_SIZE);

    Credential := Default(TNetworkCredential);
    Credential.SetupKey := '61EA4C2B-9988-4A8B-9F81-09219D80D8D2';
    Envelope := SealNetworkCredential(Crypto, SessionKey, '395901108',
      Credential);
    Check(IsNetworkCredentialEnvelope(Envelope),
      'The envelope was not recognised as one');
    Check(Pos('61EA4C2B', string(Envelope)) = 0,
      'The setup key is readable in the envelope');

    Opened := OpenNetworkCredential(Crypto, SessionKey, '395901108', Envelope);
    Check(Opened.SetupKey = Credential.SetupKey,
      'The setup key did not arrive intact');
    Check(Opened.ManagementUrl = '',
      'An empty management server did not stay empty');
    WriteLn('Setup key sealed for one machine and opened there: OK');

    Credential.ManagementUrl := 'https://netbird.example.net';
    Envelope := SealNetworkCredential(Crypto, SessionKey, '395901108',
      Credential);
    Opened := OpenNetworkCredential(Crypto, SessionKey, '395901108', Envelope);
    Check(Opened.ManagementUrl = 'https://netbird.example.net',
      'The management server did not arrive intact');
    WriteLn('Management server travels with the key: OK');

    Check(Refused(Crypto, SessionKey, '624964790', Envelope),
      'An envelope for one machine opened on another');
    Check(Refused(Crypto, OtherSession, '395901108', Envelope),
      'An envelope opened under another session''s key');
    Tampered := Envelope;
    Tampered[Length(Tampered) - 5] := Chr(Ord(Tampered[Length(Tampered) - 5])
      xor 1);
    Check(Refused(Crypto, SessionKey, '395901108', Tampered),
      'A changed envelope opened');
    Check(Refused(Crypto, SessionKey, '395901108', 'network not-base64-at-all'),
      'Nonsense opened');
    WriteLn('Wrong machine, wrong session, changed byte, nonsense: refused');

    Credential.SetupKey := '';
    try
      SealNetworkCredential(Crypto, SessionKey, '395901108', Credential);
      Check(False, 'An empty setup key was sealed');
    except
      on ENetworkCredential do
        ;
    end;
    WriteLn('Nothing to send is refused before sealing: OK');

    WriteLn('LetsAssist network credential tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
  Crypto.Free;
end.
