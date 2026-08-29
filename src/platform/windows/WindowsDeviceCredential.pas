unit WindowsDeviceCredential;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  LetsAssistCredentialIntf,
  MsQuicApi,
  MsQuicCredentialIntf,
  MsQuicTypes,
  SysUtils,
  WindowsCertificate;

type
  { The Windows credential: a certificate and its key held in the current
    user's certificate store, named by the installation's key identity.

    Which MsQuic credential type applies is decided here rather than by the
    transport. A certificate context is a Windows-only construct that the
    Schannel build accepts directly; the OpenSSL build cannot take it and
    needs an exported PKCS#12 blob instead. The transport used to infer this
    from the library file name, which happens to work on Windows and would
    pick the wrong type on any system whose MsQuic is OpenSSL-backed but not
    named for it. }
  TWindowsDeviceCredential = class(TInterfacedObject, IDeviceCredential,
    IMsQuicCredentialSource)
  private
    FCreated: Boolean;
    FRequiresPkcs12: Boolean;
    FSha1: string;
    FSha256: string;
  public
    constructor Create(const ASha1, ASha256: string; ACreated: Boolean;
      ARequiresPkcs12: Boolean);
    function Sha256Fingerprint: string;
    function WasCreated: Boolean;
    function Describe: string;
    procedure LoadInto(AApi: PMsQuicApiTable; AConfiguration: HQUIC);
  end;

{ Obtains this installation's credential, creating it on first use. The key
  identity names it and is deliberately not the rendezvous locator: the
  locator will be assigned by the rendezvous server and may rotate, while a
  credential has to exist before any server is reachable so that a peer can
  still be assisted over the local network.

  The caller knows which MsQuic backend this platform selected, and that
  decides whether the credential must be exportable: an OpenSSL backend needs
  PKCS#12, which a non-exportable key cannot produce. }
function EnsureWindowsDeviceCredential(const AKeyIdentity: string;
  ARequiresPkcs12: Boolean): IMsQuicCredentialSource;
{ Builds a credential around a certificate that is already in the store,
  identified by its SHA-1. Used where the certificate was selected by other
  means than the key identity, such as a test fixture naming one explicitly. }
function CreateWindowsDeviceCredentialFromHash(const ASha1: string;
  ARequiresPkcs12: Boolean): IMsQuicCredentialSource;

implementation

{ The fingerprint has to describe the certificate the transport will really
  present, so it is read from the stored certificate rather than recomputed
  from anything else. }
function StoredCertificateSha256(const ASha1: string): string;
var
  CertificateContext: Pointer;
begin
  CertificateContext := FindCertificateContextBySha1(ASha1);
  try
    Result := CertificateSha256Hex(CertificateContext);
  finally
    ReleaseCertificateContext(CertificateContext);
  end;
end;

function CreateWindowsDeviceCredentialFromHash(const ASha1: string;
  ARequiresPkcs12: Boolean): IMsQuicCredentialSource;
begin
  Result := TWindowsDeviceCredential.Create(ASha1,
    StoredCertificateSha256(ASha1), False, ARequiresPkcs12);
end;

constructor TWindowsDeviceCredential.Create(const ASha1, ASha256: string;
  ACreated: Boolean; ARequiresPkcs12: Boolean);
begin
  inherited Create;
  if Trim(ASha1) = '' then
    raise ELetsAssistCredential.Create(
      'The local TLS credential has no certificate hash');
  FSha1 := NormalizeCertificateFingerprint(ASha1, 20);
  FSha256 := ASha256;
  FCreated := ACreated;
  FRequiresPkcs12 := ARequiresPkcs12;
end;

function TWindowsDeviceCredential.Sha256Fingerprint: string;
begin
  Result := FSha256;
end;

function TWindowsDeviceCredential.WasCreated: Boolean;
begin
  Result := FCreated;
end;

function TWindowsDeviceCredential.Describe: string;
begin
  if FRequiresPkcs12 then
    Result := 'Windows certificate store, exported as PKCS#12'
  else
    Result := 'Windows certificate store, certificate context';
end;

procedure TWindowsDeviceCredential.LoadInto(AApi: PMsQuicApiTable;
  AConfiguration: HQUIC);
var
  CertificateBlob: TProtectedCertificateBlob;
  CertificateContext: Pointer;
  CertificatePkcs12: TQuicCertificatePkcs12;
  Credentials: TQuicCredentialConfig;
  Status: TQuicStatus;
begin
  if AApi = nil then
    raise ELetsAssistCredential.Create('MsQuic API table is unavailable');
  CertificateBlob := Default(TProtectedCertificateBlob);
  CertificatePkcs12 := Default(TQuicCertificatePkcs12);
  Credentials := Default(TQuicCredentialConfig);
  Credentials.Flags := QUIC_CREDENTIAL_FLAG_NONE;
  CertificateContext := nil;
  try
    if FRequiresPkcs12 then
    begin
      CertificateBlob := ExportCertificatePkcs12BySha1(FSha1);
      CertificatePkcs12.Asn1Blob := @CertificateBlob.Data[0];
      CertificatePkcs12.Asn1BlobLength := Length(CertificateBlob.Data);
      CertificatePkcs12.PrivateKeyPassword :=
        PAnsiChar(CertificateBlob.Password);
      Credentials.CredentialType := QUIC_CREDENTIAL_TYPE_CERTIFICATE_PKCS12;
      Credentials.Certificate := @CertificatePkcs12;
    end
    else
    begin
      CertificateContext := FindCertificateContextBySha1(FSha1);
      Credentials.CredentialType := QUIC_CREDENTIAL_TYPE_CERTIFICATE_CONTEXT;
      Credentials.Certificate := CertificateContext;
    end;
    Status := AApi^.ConfigurationLoadCredential(AConfiguration, @Credentials);
    if QuicFailed(Status) then
      raise ELetsAssistCredential.CreateFmt(
        'ConfigurationLoadCredential failed: 0x%.8x', [Status]);
  finally
    { The blob and the context must outlive the load and never outlive this
      method: that is the whole reason the credential performs the load. }
    if Assigned(CertificateContext) then
      ReleaseCertificateContext(CertificateContext);
    ClearProtectedCertificateBlob(CertificateBlob);
  end;
end;

function EnsureWindowsDeviceCredential(const AKeyIdentity: string;
  ARequiresPkcs12: Boolean): IMsQuicCredentialSource;
var
  Certificate: TManagedCertificate;
begin
  Certificate := EnsureLetsAssistCertificate(AKeyIdentity, ARequiresPkcs12);
  Result := TWindowsDeviceCredential.Create(Certificate.Sha1,
    StoredCertificateSha256(Certificate.Sha1), Certificate.Created,
    ARequiresPkcs12);
end;

end.
