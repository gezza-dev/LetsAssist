unit WindowsCertificate;

{$mode objfpc}{$H+}
{$packrecords c}

interface

uses
  SysUtils;

function CertificateSha256Hex(ACertificateContext: Pointer): string;
function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;

implementation

uses
  Windows;

type
  PCertContext = ^TCertContext;
  TCertContext = record
    EncodingType: DWORD;
    EncodedCertificate: PByte;
    EncodedCertificateSize: DWORD;
    CertificateInfo: Pointer;
    CertificateStore: THandle;
  end;

function CryptHashCertificate2(AHashAlgorithm: PWideChar; AFlags: DWORD;
  AReserved: Pointer; AEncodedCertificate: PByte;
  AEncodedCertificateSize: DWORD; AHash: PByte;
  var AHashSize: DWORD): BOOL; stdcall; external 'crypt32.dll';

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
      raise EConvertError.Create('Certificate fingerprint contains invalid characters');
  if Length(Result) <> AExpectedBytes * 2 then
    raise EConvertError.CreateFmt('Certificate fingerprint must contain %d hexadecimal characters',
      [AExpectedBytes * 2]);
end;

function CertificateSha256Hex(ACertificateContext: Pointer): string;
const
  SHA256_NAME: PWideChar = 'SHA256';
var
  Certificate: PCertContext;
  Hash: array[0..31] of Byte;
  HashSize: DWORD;
  Index: Integer;
begin
  if not Assigned(ACertificateContext) then
    raise Exception.Create('Peer certificate context is missing');
  Certificate := PCertContext(ACertificateContext);
  HashSize := SizeOf(Hash);
  if not CryptHashCertificate2(SHA256_NAME, 0, nil,
    Certificate^.EncodedCertificate, Certificate^.EncodedCertificateSize,
    @Hash[0], HashSize) then
    RaiseLastOSError;
  if HashSize <> SizeOf(Hash) then
    raise Exception.CreateFmt('Unexpected SHA-256 size: %d', [HashSize]);
  Result := '';
  for Index := Low(Hash) to High(Hash) do
    Result := Result + IntToHex(Hash[Index], 2);
end;

end.
