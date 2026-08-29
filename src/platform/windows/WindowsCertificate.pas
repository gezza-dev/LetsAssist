unit WindowsCertificate;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TManagedCertificate = record
    Created: Boolean;
    Sha1: string;
    Sha256: string;
  end;

  TProtectedCertificateBlob = record
    Data: TBytes;
    Password: UTF8String;
  end;

{ Named by the installation's key identity, not by the nine-digit rendezvous
  locator. The locator will be assigned by the rendezvous server and may
  rotate, while this certificate has to exist before any server is reachable
  so that a peer can still be assisted over the local network. }
function EnsureLetsAssistCertificate(const AKeyIdentity: string;
  AExportablePrivateKey: Boolean = False): TManagedCertificate;
function ExportCertificatePkcs12BySha1(
  const ASha1: string): TProtectedCertificateBlob;
procedure ClearProtectedCertificateBlob(
  var ABlob: TProtectedCertificateBlob);
function FindCertificateContextBySha1(const ASha1: string): Pointer;
procedure ReleaseCertificateContext(ACertificateContext: Pointer);
function CertificateSha256Hex(ACertificateContext: Pointer): string;
function EncodedCertificateSha256Hex(AData: PByte;
  ADataLength: DWORD): string;
function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;

implementation

uses
  JwaWinCrypt,
  Windows;

const
  CERTIFICATE_VALID_YEARS = 5;
  MS_KEY_STORAGE_PROVIDER: PWideChar =
    'Microsoft Software Key Storage Provider';
  NCRYPT_LENGTH_PROPERTY: PWideChar = 'Length';
  NCRYPT_KEY_USAGE_PROPERTY: PWideChar = 'Key Usage';
  NCRYPT_EXPORT_POLICY_PROPERTY: PWideChar = 'Export Policy';
  NCRYPT_ALLOW_ALL_USAGES = $00FFFFFF;
  NCRYPT_ALLOW_EXPORT_FLAG = $00000001;
  NCRYPT_RSA_ALGORITHM: PWideChar = 'RSA';
  SHA1_NAME: PWideChar = 'SHA1';
  SHA256_NAME: PWideChar = 'SHA256';
  BASIC_CONSTRAINTS_OID: PAnsiChar = '2.5.29.19';
  ENHANCED_KEY_USAGE_OID: PAnsiChar = '2.5.29.37';
  KEY_USAGE_OID: PAnsiChar = '2.5.29.15';
  SHA256_RSA_OID: PAnsiChar = '1.2.840.113549.1.1.11';
  EXPORT_PRIVATE_KEYS = $00000004;
  REPORT_NO_PRIVATE_KEY = $00000001;
  REPORT_NOT_ABLE_TO_EXPORT_PRIVATE_KEY = $00000002;

type
  TCertificateExtensionArray = array[0..2] of CERT_EXTENSION;
  TNcryptHandle = NativeUInt;
  TNcryptStatus = LongInt;

function NCryptOpenStorageProvider(out AProvider: TNcryptHandle;
  AProviderName: PWideChar; AFlags: DWORD): TNcryptStatus; stdcall;
  external 'ncrypt.dll';
function NCryptOpenKey(AProvider: TNcryptHandle; out AKey: TNcryptHandle;
  AKeyName: PWideChar; ALegacyKeySpec, AFlags: DWORD): TNcryptStatus; stdcall;
  external 'ncrypt.dll';
function NCryptCreatePersistedKey(AProvider: TNcryptHandle;
  out AKey: TNcryptHandle; AAlgorithm, AKeyName: PWideChar;
  ALegacyKeySpec, AFlags: DWORD): TNcryptStatus; stdcall;
  external 'ncrypt.dll';
function NCryptSetProperty(AObject: TNcryptHandle; AProperty: PWideChar;
  AInput: PByte; AInputSize, AFlags: DWORD): TNcryptStatus; stdcall;
  external 'ncrypt.dll';
function NCryptFinalizeKey(AKey: TNcryptHandle;
  AFlags: DWORD): TNcryptStatus; stdcall; external 'ncrypt.dll';
function NCryptFreeObject(AObject: TNcryptHandle): TNcryptStatus; stdcall;
  external 'ncrypt.dll';

function CryptHashCertificate2(AHashAlgorithm: PWideChar; AFlags: DWORD;
  AReserved: Pointer; AEncodedCertificate: PByte;
  AEncodedCertificateSize: DWORD; AHash: PByte;
  var AHashSize: DWORD): BOOL; stdcall; external 'crypt32.dll';
function PFXExportCertStoreEx(AStore: HCERTSTORE; APfx: PCRYPT_DATA_BLOB;
  APassword: PWideChar; AReserved: Pointer; AFlags: DWORD): BOOL; stdcall;
  external 'crypt32.dll';
function SystemFunction036(ABuffer: Pointer; ALength: ULONG): BOOL; stdcall;
  external 'advapi32.dll' name 'SystemFunction036';

procedure CheckNcrypt(AStatus: TNcryptStatus; const AOperation: string);
begin
  if AStatus <> 0 then
    raise Exception.CreateFmt('%s failed with status 0x%.8x',
      [AOperation, Cardinal(AStatus)]);
end;

procedure ReleaseCertificateContext(ACertificateContext: Pointer);
begin
  if Assigned(ACertificateContext) then
    CertFreeCertificateContext(PCCERT_CONTEXT(ACertificateContext));
end;

function FindCertificateContextBySha1(const ASha1: string): Pointer;
var
  Hash: array[0..19] of Byte;
  HashBlob: CRYPT_HASH_BLOB;
  Index: Integer;
  Normalized: string;
  Store: HCERTSTORE;
  StoreName: UnicodeString;
begin
  Result := nil;
  Normalized := NormalizeCertificateFingerprint(ASha1, SizeOf(Hash));
  for Index := Low(Hash) to High(Hash) do
    Hash[Index] := StrToInt('$' + Copy(Normalized, Index * 2 + 1, 2));
  HashBlob.cbData := SizeOf(Hash);
  HashBlob.pbData := @Hash[0];
  StoreName := 'MY';
  Store := CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0,
    CERT_SYSTEM_STORE_CURRENT_USER, PWideChar(StoreName));
  if not Assigned(Store) then
    RaiseLastOSError;
  try
    Result := CertFindCertificateInStore(Store,
      X509_ASN_ENCODING or PKCS_7_ASN_ENCODING, 0, CERT_FIND_HASH,
      @HashBlob, nil);
  finally
    FillChar(Hash, SizeOf(Hash), 0);
    CertCloseStore(Store, 0);
  end;
  if not Assigned(Result) then
    raise Exception.Create('Managed TLS certificate was not found');
end;

function NormalizeKeyIdentity(const AKeyIdentity: string): string;
var
  Character: Char;
begin
  Result := LowerCase(Trim(AKeyIdentity));
  if Length(Result) <> 32 then
    raise EConvertError.Create('Device key identity must contain 32 hexadecimal characters');
  for Character in Result do
    if not (Character in ['0'..'9', 'a'..'f']) then
      raise EConvertError.Create('Device key identity contains an invalid character');
end;

function CertificateHashHex(ACertificate: PCCERT_CONTEXT;
  AAlgorithm: PWideChar; ASize: DWORD): string;
var
  Hash: TBytes;
  HashSize: DWORD;
  Index: Integer;
begin
  Hash := nil;
  if not Assigned(ACertificate) then
    raise Exception.Create('Certificate context is missing');
  SetLength(Hash, ASize);
  try
    HashSize := ASize;
    if not CryptHashCertificate2(AAlgorithm, 0, nil,
      ACertificate^.pbCertEncoded, ACertificate^.cbCertEncoded,
      @Hash[0], HashSize) then
      RaiseLastOSError;
    if HashSize <> ASize then
      raise Exception.CreateFmt('Unexpected certificate hash size: %d',
        [HashSize]);
    Result := '';
    for Index := 0 to High(Hash) do
      Result := Result + IntToHex(Hash[Index], 2);
  finally
    if Length(Hash) > 0 then
      FillChar(Hash[0], Length(Hash), 0);
  end;
end;

function FindManagedCertificate(const AKeyName: UnicodeString;
  out ACertificate: PCCERT_CONTEXT): Boolean;
var
  KeyProviderInfo: PCRYPT_KEY_PROV_INFO;
  PropertyBuffer: TBytes;
  PropertySize: DWORD;
  Store: HCERTSTORE;
  StoreName: UnicodeString;
begin
  Result := False;
  ACertificate := nil;
  PropertyBuffer := nil;
  StoreName := 'MY';
  Store := CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0,
    CERT_SYSTEM_STORE_CURRENT_USER, PWideChar(StoreName));
  if not Assigned(Store) then
    RaiseLastOSError;
  try
    repeat
      ACertificate := CertEnumCertificatesInStore(Store, ACertificate);
      if not Assigned(ACertificate) then
        Exit(False);
      PropertySize := 0;
      if CertGetCertificateContextProperty(ACertificate,
        CERT_KEY_PROV_INFO_PROP_ID, nil, PropertySize) then
      begin
        SetLength(PropertyBuffer, PropertySize);
        if not CertGetCertificateContextProperty(ACertificate,
          CERT_KEY_PROV_INFO_PROP_ID, @PropertyBuffer[0], PropertySize) then
          RaiseLastOSError;
        KeyProviderInfo := PCRYPT_KEY_PROV_INFO(@PropertyBuffer[0]);
        if Assigned(KeyProviderInfo^.pwszContainerName) and
          (UnicodeString(KeyProviderInfo^.pwszContainerName) = AKeyName) and
          (CertVerifyTimeValidity(nil, ACertificate^.pCertInfo) = 0) then
        begin
          Result := True;
          Exit;
        end;
      end;
    until False;
  finally
    CertCloseStore(Store, 0);
  end;
end;

function CreateManagedCertificate(const AKeyName,
  ASubject: UnicodeString; AExportablePrivateKey: Boolean): PCCERT_CONTEXT;
var
  BasicConstraintsDer: array[0..1] of Byte;
  Blob: CERT_NAME_BLOB;
  CertificateExtensions: CERT_EXTENSIONS;
  EncodedSubject: TBytes;
  EndTime: SYSTEMTIME;
  EnhancedKeyUsageDer: array[0..11] of Byte;
  Extensions: TCertificateExtensionArray;
  Key: TNcryptHandle;
  KeyLength: DWORD;
  ExportPolicy: DWORD;
  KeyUsage: DWORD;
  KeyUsageDer: array[0..3] of Byte;
  KeyProviderInfo: CRYPT_KEY_PROV_INFO;
  Provider: TNcryptHandle;
  SignatureAlgorithm: CRYPT_ALGORITHM_IDENTIFIER;
  Status: TNcryptStatus;
  Store: HCERTSTORE;
  StoreName: UnicodeString;
  SubjectSize: DWORD;
begin
  Result := nil;
  CertificateExtensions := Default(CERT_EXTENSIONS);
  EncodedSubject := nil;
  EndTime := Default(SYSTEMTIME);
  Extensions := Default(TCertificateExtensionArray);
  Provider := 0;
  Key := 0;
  CheckNcrypt(NCryptOpenStorageProvider(Provider,
    MS_KEY_STORAGE_PROVIDER, 0), 'Opening the Windows key storage provider');
  try
    try
      Status := NCryptOpenKey(Provider, Key, PWideChar(AKeyName), 0, 0);
      if Status <> 0 then
      begin
        CheckNcrypt(NCryptCreatePersistedKey(Provider, Key,
          NCRYPT_RSA_ALGORITHM, PWideChar(AKeyName), 0, 0),
          'Creating the persistent TLS key');
        KeyLength := 2048;
        CheckNcrypt(NCryptSetProperty(Key, NCRYPT_LENGTH_PROPERTY,
          @KeyLength, SizeOf(KeyLength), 0), 'Setting the TLS key length');
        KeyUsage := NCRYPT_ALLOW_ALL_USAGES;
        CheckNcrypt(NCryptSetProperty(Key, NCRYPT_KEY_USAGE_PROPERTY,
          @KeyUsage, SizeOf(KeyUsage), 0), 'Setting the TLS key usage');
        if AExportablePrivateKey then
        begin
          ExportPolicy := NCRYPT_ALLOW_EXPORT_FLAG;
          CheckNcrypt(NCryptSetProperty(Key, NCRYPT_EXPORT_POLICY_PROPERTY,
            @ExportPolicy, SizeOf(ExportPolicy), 0),
            'Setting the TLS key export policy');
        end;
        CheckNcrypt(NCryptFinalizeKey(Key, 0), 'Finalizing the TLS key');
      end;
      SubjectSize := 0;
      if not CertStrToNameW(X509_ASN_ENCODING, PWideChar(ASubject),
        CERT_X500_NAME_STR, nil, nil, SubjectSize, nil) then
        RaiseLastOSError;
      SetLength(EncodedSubject, SubjectSize);
      if not CertStrToNameW(X509_ASN_ENCODING, PWideChar(ASubject),
        CERT_X500_NAME_STR, nil, @EncodedSubject[0], SubjectSize, nil) then
        RaiseLastOSError;
      Blob.cbData := SubjectSize;
      Blob.pbData := @EncodedSubject[0];
      KeyProviderInfo := Default(CRYPT_KEY_PROV_INFO);
      KeyProviderInfo.pwszContainerName := PWideChar(AKeyName);
      KeyProviderInfo.pwszProvName := MS_KEY_STORAGE_PROVIDER;
      KeyProviderInfo.dwKeySpec := 0;
      SignatureAlgorithm := Default(CRYPT_ALGORITHM_IDENTIFIER);
      SignatureAlgorithm.pszObjId := SHA256_RSA_OID;
      BasicConstraintsDer[0] := $30;
      BasicConstraintsDer[1] := $00;
      KeyUsageDer[0] := $03;
      KeyUsageDer[1] := $02;
      KeyUsageDer[2] := $05;
      KeyUsageDer[3] := $A0;
      EnhancedKeyUsageDer[0] := $30;
      EnhancedKeyUsageDer[1] := $0A;
      EnhancedKeyUsageDer[2] := $06;
      EnhancedKeyUsageDer[3] := $08;
      EnhancedKeyUsageDer[4] := $2B;
      EnhancedKeyUsageDer[5] := $06;
      EnhancedKeyUsageDer[6] := $01;
      EnhancedKeyUsageDer[7] := $05;
      EnhancedKeyUsageDer[8] := $05;
      EnhancedKeyUsageDer[9] := $07;
      EnhancedKeyUsageDer[10] := $03;
      EnhancedKeyUsageDer[11] := $01;
      Extensions[0].pszObjId := BASIC_CONSTRAINTS_OID;
      Extensions[0].fCritical := True;
      Extensions[0].Value.cbData := SizeOf(BasicConstraintsDer);
      Extensions[0].Value.pbData := @BasicConstraintsDer[0];
      Extensions[1].pszObjId := KEY_USAGE_OID;
      Extensions[1].fCritical := True;
      Extensions[1].Value.cbData := SizeOf(KeyUsageDer);
      Extensions[1].Value.pbData := @KeyUsageDer[0];
      Extensions[2].pszObjId := ENHANCED_KEY_USAGE_OID;
      Extensions[2].Value.cbData := SizeOf(EnhancedKeyUsageDer);
      Extensions[2].Value.pbData := @EnhancedKeyUsageDer[0];
      CertificateExtensions.cExtension := Length(Extensions);
      CertificateExtensions.rgExtension := @Extensions[0];
      GetSystemTime(EndTime);
      Inc(EndTime.wYear, CERTIFICATE_VALID_YEARS);
      if (EndTime.wMonth = 2) and (EndTime.wDay = 29) then
        EndTime.wDay := 28;
      Result := CertCreateSelfSignCertificate(Key, @Blob, 0,
        @KeyProviderInfo, @SignatureAlgorithm, nil, @EndTime,
        @CertificateExtensions);
      if not Assigned(Result) then
        RaiseLastOSError;
      StoreName := 'MY';
      Store := CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0,
        CERT_SYSTEM_STORE_CURRENT_USER, PWideChar(StoreName));
      if not Assigned(Store) then
        RaiseLastOSError;
      try
        if not CertAddCertificateContextToStore(Store, Result,
          CERT_STORE_ADD_NEW, nil) then
          RaiseLastOSError;
      finally
        CertCloseStore(Store, 0);
      end;
    except
      if Assigned(Result) then
        CertFreeCertificateContext(Result);
      Result := nil;
      raise;
    end;
  finally
    if Key <> 0 then
      NCryptFreeObject(Key);
    if Provider <> 0 then
      NCryptFreeObject(Provider);
  end;
end;

function EnsureLetsAssistCertificate(const AKeyIdentity: string;
  AExportablePrivateKey: Boolean): TManagedCertificate;
var
  Certificate: PCCERT_CONTEXT;
  Identity: string;
  KeyName: UnicodeString;
  Subject: UnicodeString;
begin
  Result := Default(TManagedCertificate);
  Identity := NormalizeKeyIdentity(AKeyIdentity);
  if AExportablePrivateKey then
  begin
    KeyName := UnicodeString('LetsAssist-' + Identity + '-TLS-OpenSSL');
    Subject := UnicodeString('CN=LetsAssist OpenSSL ' + Identity);
  end
  else
  begin
    KeyName := UnicodeString('LetsAssist-' + Identity + '-TLS');
    Subject := UnicodeString('CN=LetsAssist ' + Identity);
  end;
  Certificate := nil;
  if not FindManagedCertificate(KeyName, Certificate) then
  begin
    Certificate := CreateManagedCertificate(KeyName, Subject,
      AExportablePrivateKey);
    Result.Created := True;
  end;
  try
    Result.Sha1 := CertificateHashHex(Certificate, SHA1_NAME, 20);
    Result.Sha256 := CertificateHashHex(Certificate, SHA256_NAME, 32);
  finally
    CertFreeCertificateContext(Certificate);
  end;
end;

function ExportCertificatePkcs12BySha1(
  const ASha1: string): TProtectedCertificateBlob;
var
  Certificate: PCCERT_CONTEXT;
  DataBlob: CRYPT_DATA_BLOB;
  Index: Integer;
  MemoryStore: HCERTSTORE;
  PasswordBytes: array[0..31] of Byte;
  WidePassword: UnicodeString;
begin
  Result := Default(TProtectedCertificateBlob);
  try
    FillChar(PasswordBytes, SizeOf(PasswordBytes), 0);
    if not SystemFunction036(@PasswordBytes[0], SizeOf(PasswordBytes)) then
      RaiseLastOSError;
    for Index := Low(PasswordBytes) to High(PasswordBytes) do
      Result.Password := Result.Password + UTF8String(IntToHex(
        PasswordBytes[Index], 2));
    FillChar(PasswordBytes, SizeOf(PasswordBytes), 0);
    WidePassword := UnicodeString(Result.Password);
    Certificate := PCCERT_CONTEXT(FindCertificateContextBySha1(ASha1));
    MemoryStore := CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0,
      CERT_STORE_CREATE_NEW_FLAG, nil);
    if not Assigned(MemoryStore) then
    begin
      CertFreeCertificateContext(Certificate);
      RaiseLastOSError;
    end;
    try
      if not CertAddCertificateContextToStore(MemoryStore, Certificate,
        CERT_STORE_ADD_ALWAYS, nil) then
        RaiseLastOSError;
      DataBlob := Default(CRYPT_DATA_BLOB);
      if not PFXExportCertStoreEx(MemoryStore, @DataBlob,
        PWideChar(WidePassword), nil, EXPORT_PRIVATE_KEYS or
        REPORT_NO_PRIVATE_KEY or REPORT_NOT_ABLE_TO_EXPORT_PRIVATE_KEY) then
        RaiseLastOSError;
      SetLength(Result.Data, DataBlob.cbData);
      DataBlob.pbData := @Result.Data[0];
      if not PFXExportCertStoreEx(MemoryStore, @DataBlob,
        PWideChar(WidePassword), nil, EXPORT_PRIVATE_KEYS or
        REPORT_NO_PRIVATE_KEY or REPORT_NOT_ABLE_TO_EXPORT_PRIVATE_KEY) then
        RaiseLastOSError;
    finally
      CertCloseStore(MemoryStore, 0);
      CertFreeCertificateContext(Certificate);
      if Length(WidePassword) > 0 then
        FillChar(WidePassword[1], Length(WidePassword) * SizeOf(WideChar), 0);
    end;
  except
    ClearProtectedCertificateBlob(Result);
    raise;
  end;
end;

procedure ClearProtectedCertificateBlob(
  var ABlob: TProtectedCertificateBlob);
begin
  if Length(ABlob.Data) > 0 then
    FillChar(ABlob.Data[0], Length(ABlob.Data), 0);
  if Length(ABlob.Password) > 0 then
    FillChar(ABlob.Password[1], Length(ABlob.Password), 0);
  ABlob.Data := nil;
  ABlob.Password := '';
end;

function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;
var
  Character: Char;
begin
  Result := '';
  for Character in UpperCase(Trim(AValue)) do
    if Character in ['0'..'9', 'A'..'F'] then
      Result := Result + Character
    else if not (Character in [':', '-', ' ']) then
      raise EConvertError.Create(
        'Certificate fingerprint contains invalid characters');
  if Length(Result) <> AExpectedBytes * 2 then
    raise EConvertError.CreateFmt(
      'Certificate fingerprint must contain %d hexadecimal characters',
      [AExpectedBytes * 2]);
end;

function CertificateSha256Hex(ACertificateContext: Pointer): string;
begin
  Result := CertificateHashHex(PCCERT_CONTEXT(ACertificateContext),
    SHA256_NAME, 32);
end;

function EncodedCertificateSha256Hex(AData: PByte;
  ADataLength: DWORD): string;
var
  Hash: array[0..31] of Byte;
  HashSize: DWORD;
  Index: Integer;
begin
  if (not Assigned(AData)) or (ADataLength = 0) then
    raise Exception.Create('Encoded certificate is missing');
  HashSize := SizeOf(Hash);
  if not CryptHashCertificate2(SHA256_NAME, 0, nil, AData, ADataLength,
    @Hash[0], HashSize) then
    RaiseLastOSError;
  if HashSize <> SizeOf(Hash) then
    raise Exception.CreateFmt('Unexpected certificate hash size: %d',
      [HashSize]);
  Result := '';
  for Index := Low(Hash) to High(Hash) do
    Result := Result + IntToHex(Hash[Index], 2);
  FillChar(Hash, SizeOf(Hash), 0);
end;

end.
