unit MacCertificate;
{$mode objfpc}{$H+}
interface
function NormalizeCertificateFingerprint(const AValue: string; AExpectedBytes: Integer): string;
function EncodedCertificateSha256Hex(AData: PByte; ADataLength: Cardinal): string;
function CertificateFileSha256Hex(const AFileName: string): string;
implementation
uses LetsAssistPemCertificate;
function NormalizeCertificateFingerprint(const AValue: string; AExpectedBytes: Integer): string;
begin Result := LetsAssistPemCertificate.NormalizeCertificateFingerprint(AValue, AExpectedBytes); end;
function EncodedCertificateSha256Hex(AData: PByte; ADataLength: Cardinal): string;
begin Result := LetsAssistPemCertificate.EncodedCertificateSha256Hex(AData, ADataLength); end;
function CertificateFileSha256Hex(const AFileName: string): string;
begin Result := LetsAssistPemCertificate.CertificateFileSha256Hex(AFileName); end;
end.
