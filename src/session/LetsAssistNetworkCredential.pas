unit LetsAssistNetworkCredential;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCrypto,
  SysUtils;

{ The network credential, on its way from the technician to the assisted
  machine.

  What travels is a NetBird setup key and the management server it belongs
  to: enough to put the assisted machine inside the technician's private
  network, and therefore the one thing in this application that must never be
  readable by whoever carries it. It crosses the rendezvous relay, which is
  designed to be unable to open what it carries, sealed under a key that only
  the two peers hold - the one the admission left behind when the password
  was proved.

  The key is derived for this purpose alone, under its own label, and the
  envelope is bound to the identity it was sealed for and to its direction:
  an envelope sealed for one assisted machine does not open on another, and
  one that came from the technician cannot be played back at the technician.

  Nothing here talks to anybody. It makes and opens envelopes; the relay, the
  settings and the network are somebody else's. }

type
  ENetworkCredential = class(Exception);

  TNetworkCredential = record
    SetupKey: string;
    { Empty for NetBird's own cloud. }
    ManagementUrl: string;
  end;

{ The text of the envelope to hand to the relay. ASessionKey is what the
  admission produced; AIdentity is the nine digits of the machine this is
  for. }
function SealNetworkCredential(ACrypto: TOpaqueCryptoLibrary;
  const ASessionKey: TBytes; const AIdentity: string;
  const ACredential: TNetworkCredential): UTF8String;

{ True when this envelope is one of ours, so the caller can leave everything
  else alone. }
function IsNetworkCredentialEnvelope(const AEnvelope: UTF8String): Boolean;

{ The reverse. Raises ENetworkCredential when the envelope is not for this
  identity and this key, or has been changed - without saying which. }
function OpenNetworkCredential(ACrypto: TOpaqueCryptoLibrary;
  const ASessionKey: TBytes; const AIdentity: string;
  const AEnvelope: UTF8String): TNetworkCredential;

implementation

uses
  Base64,
  Classes;

const
  ENVELOPE_KEYWORD = 'network';
  KEY_LABEL = 'LetsAssist network credential v1';
  { A URL has no spaces, so one field can stand for "none". }
  NO_MANAGEMENT_URL = '-';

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

{ What the envelope is bound to besides its key: the machine it is for and
  the direction it travels in. }
function AssociatedData(const AIdentity: string): TBytes;
begin
  Result := TextToBytes(UTF8String('technician to assisted ' + AIdentity));
end;

function SealNetworkCredential(ACrypto: TOpaqueCryptoLibrary;
  const ASessionKey: TBytes; const AIdentity: string;
  const ACredential: TNetworkCredential): UTF8String;
var
  Key: TBytes;
  Plain: string;
  Sealed: TBytes;
  Url: string;
begin
  if Trim(ACredential.SetupKey) = '' then
    raise ENetworkCredential.Create('There is no setup key to send');
  if (Pos(' ', ACredential.SetupKey) > 0) or
    (Pos(' ', ACredential.ManagementUrl) > 0) then
    raise ENetworkCredential.Create('A credential cannot contain spaces');
  Url := Trim(ACredential.ManagementUrl);
  if Url = '' then
    Url := NO_MANAGEMENT_URL;
  Plain := 'setup-key ' + Trim(ACredential.SetupKey) + ' ' + Url;
  Key := ACrypto.DeriveKey(ASessionKey, KEY_LABEL);
  try
    Sealed := ACrypto.Seal(Key, AssociatedData(AIdentity),
      TextToBytes(UTF8String(Plain)));
  finally
    SecureClearBytes(Key);
    SecureClearString(Plain);
  end;
  Result := UTF8String(ENVELOPE_KEYWORD + ' ' + BytesToBase64(Sealed));
end;

function IsNetworkCredentialEnvelope(const AEnvelope: UTF8String): Boolean;
begin
  Result := Copy(string(AEnvelope), 1, Length(ENVELOPE_KEYWORD) + 1) =
    ENVELOPE_KEYWORD + ' ';
end;

function OpenNetworkCredential(ACrypto: TOpaqueCryptoLibrary;
  const ASessionKey: TBytes; const AIdentity: string;
  const AEnvelope: UTF8String): TNetworkCredential;
var
  Fields: TStringList;
  Key: TBytes;
  Opened: TBytes;
  Plain: string;
begin
  Result := Default(TNetworkCredential);
  if not IsNetworkCredentialEnvelope(AEnvelope) then
    raise ENetworkCredential.Create('Not a network credential envelope');
  Key := ACrypto.DeriveKey(ASessionKey, KEY_LABEL);
  try
    try
      Opened := ACrypto.Open(Key, AssociatedData(AIdentity), Base64ToBytes(
        Copy(string(AEnvelope), Length(ENVELOPE_KEYWORD) + 2, MaxInt)));
    except
      on E: ELetsAssistCrypto do
        raise ENetworkCredential.Create(
          'The network credential was not sealed for this machine and this ' +
          'session, or has been changed');
    end;
  finally
    SecureClearBytes(Key);
  end;
  Plain := string(BytesToText(Opened));
  SecureClearBytes(Opened);
  Fields := TStringList.Create;
  try
    Fields.Delimiter := ' ';
    Fields.StrictDelimiter := True;
    Fields.DelimitedText := Plain;
    if (Fields.Count <> 3) or (Fields[0] <> 'setup-key') or (Fields[1] = '') then
      raise ENetworkCredential.Create(
        'The network credential envelope did not carry a setup key');
    Result.SetupKey := Fields[1];
    if Fields[2] <> NO_MANAGEMENT_URL then
      Result.ManagementUrl := Fields[2];
  finally
    Fields.Free;
    SecureClearString(Plain);
  end;
end;

end.
