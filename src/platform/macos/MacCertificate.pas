unit MacCertificate;

{$mode objfpc}{$H+}

interface

uses SysUtils;

function NormalizeCertificateFingerprint(const AValue: string;
  AExpectedBytes: Integer): string;
function EncodedCertificateSha256Hex(AData: PByte; ADataLength: Cardinal): string;
function CertificateFileSha256Hex(const AFileName: string): string;

implementation

uses Classes, Base64;

{ CommonCrypto is part of the macOS system library. }
function CC_SHA256(Data: Pointer; Len: Cardinal; Digest: PByte): PByte;
  cdecl; external '/usr/lib/libSystem.B.dylib' name 'CC_SHA256';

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
  if CC_SHA256(AData, ADataLength, @Digest[0]) = nil then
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
