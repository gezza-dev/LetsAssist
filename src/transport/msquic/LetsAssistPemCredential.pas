unit LetsAssistPemCredential;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses SysUtils, LetsAssistCredentialIntf, MsQuicCredentialIntf, MsQuicApi;

type
  { Loads an existing PEM identity. Provisioning and Keychain integration are
    intentionally separate from the transport and this credential loader. }
  TPemFileCredential = class(TObject, IDeviceCredential, IMsQuicCredentialSource)
  private
    FCertificatePath, FKeyPath: UTF8String;
  public
    constructor Create(const ACertificatePath, AKeyPath: string);
    function Sha256Fingerprint: string;
    function WasCreated: Boolean;
    function Describe: string; virtual;
    procedure LoadInto(AApi: PMsQuicApiTable; AConfiguration: Pointer);
  end;

implementation

uses LetsAssistPemCertificate, MsQuicTypes;

constructor TPemFileCredential.Create(const ACertificatePath, AKeyPath: string);
begin
  inherited Create;
  FCertificatePath := UTF8String(ExpandFileName(ACertificatePath));
  FKeyPath := UTF8String(ExpandFileName(AKeyPath));
  if not FileExists(FCertificatePath) or not FileExists(FKeyPath) then
    raise ELetsAssistCredential.Create('TLS certificate or private key file is missing');
end;

function TPemFileCredential.Sha256Fingerprint: string;
begin
  Result := CertificateFileSha256Hex(FCertificatePath);
end;

function TPemFileCredential.WasCreated: Boolean;
begin
  Result := False;
end;

function TPemFileCredential.Describe: string;
begin
  Result := 'PEM TLS identity';
end;

procedure TPemFileCredential.LoadInto(AApi: PMsQuicApiTable; AConfiguration: Pointer);
var Credential: TQuicCredentialConfig; Files: TQuicCertificateFile;
    Status: TQuicStatus;
begin
  Files.PrivateKeyFile := PAnsiChar(FKeyPath);
  Files.CertificateFile := PAnsiChar(FCertificatePath);
  Credential := Default(TQuicCredentialConfig);
  Credential.CredentialType := QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE;
  Credential.Certificate := @Files;
  Status := AApi^.ConfigurationLoadCredential(AConfiguration, @Credential);
  if QuicFailed(Status) then
    raise ELetsAssistCredential.CreateFmt('Load PEM TLS identity failed: 0x%.8x', [Status]);
end;
end.
