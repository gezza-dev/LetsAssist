unit LetsAssistPemCertificate;

{$mode objfpc}{$H+}

interface

uses SysUtils;

function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;
function EncodedCertificateSha256Hex(AData: PByte; ADataLength: Cardinal): string;
function CertificateFileSha256Hex(const AFileName: string): string;

implementation

uses Classes, Base64;

{ Native SHA-256; certificate parsing and normalization remain shared. }
{$ifdef darwin}
function PlatformSHA256(Data: Pointer; Len: Cardinal; Digest: PByte): PByte;
  cdecl; external '/usr/lib/libSystem.B.dylib' name 'CC_SHA256';
{$else}
{$ifdef linux}
function OpenSSLSHA256(Data: Pointer; Len: SizeUInt; Digest: PByte): PByte;
  cdecl; external 'crypto' name 'SHA256';
function PlatformSHA256(Data: Pointer; Len: Cardinal; Digest: PByte): PByte;
begin Result := OpenSSLSHA256(Data, Len, Digest); end;
{$else}{$fatal Unsupported PEM certificate hashing platform}{$endif}
{$endif}

function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;
var C: Char;
begin
  Result := '';
  for C in LowerCase(Trim(AValue)) do
    if C in ['0'..'9', 'a'..'f'] then Result := Result + C
    else if not (C in [':', '-', ' ']) then
      raise EConvertError.Create('Certificate fingerprint contains invalid characters');
  if Length(Result) <> AExpectedBytes * 2 then
    raise EConvertError.Create('Certificate fingerprint has an invalid length');
end;

function EncodedCertificateSha256Hex(AData: PByte; ADataLength: Cardinal): string;
var Digest: array[0..31] of Byte; I: Integer;
begin
  if (AData = nil) or (ADataLength = 0) then
    raise Exception.Create('Encoded certificate is missing');
  if PlatformSHA256(AData, ADataLength, @Digest[0]) = nil then
    raise Exception.Create('Certificate SHA-256 failed');
  Result := '';
  for I := 0 to High(Digest) do Result := Result + LowerCase(IntToHex(Digest[I], 2));
end;

function CertificateFileSha256Hex(const AFileName: string): string;
const BeginMarker = '-----BEGIN CERTIFICATE-----';
      EndMarker = '-----END CERTIFICATE-----';
var Text: TStringList; PEM, DER: AnsiString; StartPos, EndPos: SizeInt;
begin
  Text := TStringList.Create;
  try
    Text.LoadFromFile(AFileName);
    PEM := Text.Text;
    StartPos := Pos(BeginMarker, PEM);
    EndPos := Pos(EndMarker, PEM);
    if (StartPos = 0) or (EndPos <= StartPos + Length(BeginMarker)) then
      raise Exception.Create('A PEM certificate is required');
    DER := DecodeStringBase64(Copy(PEM, StartPos + Length(BeginMarker),
      EndPos - StartPos - Length(BeginMarker)));
    if DER = '' then raise Exception.Create('Certificate is empty');
    Result := EncodedCertificateSha256Hex(@DER[1], Length(DER));
  finally
    Text.Free;
  end;
end;
end.
