unit LetsAssistDeviceSigner;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCrypto,
  LetsAssistRendezvousClient,
  SysUtils;

{ The device's signing key, in front of the crypto library.

  The rendezvous knows a machine only by a public key and accepts a claim on
  an identity only from whoever can sign for it, so this key is what makes an
  identity belong to a machine rather than to whoever learned its number.

  Where the secret is stored is the caller's business. It is handed in already
  loaded, because a device keeps its secrets where its platform keeps secrets
  - on Windows, beside the TLS credential - and a unit that decided that here
  would decide it wrongly for every other platform. }

type
  EDeviceSigner = class(Exception);

  TLetsAssistDeviceSigner = class(TInterfacedObject, IRendezvousSigner)
  private
    FCrypto: TOpaqueCryptoLibrary;
    FDeviceKey: string;
    FSecret: TBytes;
  public
    { ASecret is the 32-byte Ed25519 seed this device signs with. }
    constructor Create(ACrypto: TOpaqueCryptoLibrary; const ASecret: TBytes);
    destructor Destroy; override;
    function DeviceKey: string;
    function SignStatement(const AStatement: UTF8String): string;
    function FreshNonce: string;
  end;

{ A signing key for a device that has none yet. The secret is the caller's to
  store; losing it means losing the identity it claimed. }
procedure CreateDeviceSigningKey(ACrypto: TOpaqueCryptoLibrary;
  out ASecret, APublic: TBytes);

implementation

const
  { Sixteen bytes is what the rendezvous requires of a nonce, and the reason
    it requires any is that a signature is a bearer token for as long as it is
    fresh. }
  NONCE_SIZE = 16;

procedure CreateDeviceSigningKey(ACrypto: TOpaqueCryptoLibrary;
  out ASecret, APublic: TBytes);
begin
  if not Assigned(ACrypto) then
    raise EDeviceSigner.Create('The crypto library is not available');
  ACrypto.GenerateSigningKey(ASecret, APublic);
end;

constructor TLetsAssistDeviceSigner.Create(ACrypto: TOpaqueCryptoLibrary;
  const ASecret: TBytes);
begin
  inherited Create;
  if not Assigned(ACrypto) then
    raise EDeviceSigner.Create('The crypto library is not available');
  if Length(ASecret) <> LETSASSIST_ED25519_SECRET_SIZE then
    raise EDeviceSigner.Create('The device signing key has the wrong length');
  FCrypto := ACrypto;
  FSecret := Copy(ASecret);
  { Derived once. It goes into every statement and into every query string,
    and deriving it each time would be work done for no reason. }
  FDeviceKey := BytesToBase64(FCrypto.SigningPublicKey(FSecret));
end;

destructor TLetsAssistDeviceSigner.Destroy;
begin
  SecureClearBytes(FSecret);
  inherited Destroy;
end;

function TLetsAssistDeviceSigner.DeviceKey: string;
begin
  Result := FDeviceKey;
end;

function TLetsAssistDeviceSigner.SignStatement(
  const AStatement: UTF8String): string;
var
  Payload: TBytes;
begin
  SetLength(Payload, Length(AStatement));
  if Length(AStatement) > 0 then
    Move(AStatement[1], Payload[0], Length(AStatement));
  Result := BytesToBase64(FCrypto.Sign(FSecret, Payload));
end;

function TLetsAssistDeviceSigner.FreshNonce: string;
begin
  Result := BytesToBase64(FCrypto.RandomBytes(NONCE_SIZE));
end;

end.
