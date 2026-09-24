unit MacFileCredential;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses SysUtils, LetsAssistCredentialIntf, MsQuicCredentialIntf, MsQuicApi;

type
  { Loads an existing PEM identity. Provisioning and Keychain integration are
    intentionally separate from the transport and this credential loader. }
  TMacFileCredential = class(TObject, IDeviceCredential, IMsQuicCredentialSource)
  private
    FCertificatePath, FKeyPath: UTF8String;
  public
    constructor Create(const ACertificatePath, AKeyPath: string);
    function Sha256Fingerprint: string;
    function WasCreated: Boolean;
    function Describe: string;
    procedure LoadInto(AApi: PMsQuicApiTable; AConfiguration: Pointer);
  end;

implementation

uses MacCertificate, MsQuicTypes;

constructor TMacFileCredential.Create(const ACertificatePath, AKeyPath: string);
begin
  inherited Create;
  FCertificatePath := UTF8String(ExpandFileName(ACertificatePath));
  FKeyPath := UTF8String(ExpandFileName(AKeyPath));
  if not FileExists(FCertificatePath) or not FileExists(FKeyPath) then
    raise ELetsAssistCredential.Create('TLS certificate or private key file is missing');
end;

function TMacFileCredential.Sha256Fingerprint: string;
begin
  Result := CertificateFileSha256Hex(FCertificatePath);
end;

function TMacFileCredential.WasCreated: Boolean;
begin
  Result := False;
end;

function TMacFileCredential.Describe: string;
begin
  Result := 'macOS PEM TLS identity';
end;

procedure TMacFileCredential.LoadInto(AApi: PMsQuicApiTable; AConfiguration: Pointer);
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
    raise ELetsAssistCredential.CreateFmt('Load macOS TLS identity failed: 0x%.8x', [Status]);
end;
end.
