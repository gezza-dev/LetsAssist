program MacCredentialTests;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, MacCertificate, MacFileCredential, MsQuicTransport, MsQuicApi;
var Text: AnsiString; Credential: TMacFileCredential;
    Transport: TMsQuicTransport; Rejected: Boolean;
begin
  try
    if ParamCount <> 2 then raise Exception.Create('Expected PEM path and reference SHA-256');
    Text := 'abc';
    if EncodedCertificateSha256Hex(@Text[1], Length(Text)) <>
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' then
      raise Exception.Create('SHA-256 known-answer mismatch');
    Credential := TMacFileCredential.Create(ParamStr(1), ParamStr(1) + '.key');
    try
      if Credential.Sha256Fingerprint <> LowerCase(ParamStr(2)) then
        raise Exception.Create('PEM fingerprint differs from OpenSSL DER fingerprint');
      if Credential.WasCreated then raise Exception.Create('Existing identity reported as new');
    finally Credential.Free; end;
    Rejected := False;
    try EncodedCertificateSha256Hex(nil, 0);
    except on E: Exception do Rejected := True; end;
    if not Rejected then raise Exception.Create('Missing certificate was accepted');
    Rejected := False;
    try
      Transport := TMsQuicTransport.Create(nil, '/nonexistent/letsassist-test-msquic.dylib');
      Transport.Free;
    except on E: EMsQuic do Rejected := True; end;
    if not Rejected then raise Exception.Create('Missing library was accepted');
    WriteLn('Certificate hashing and failed transport construction cleanup: OK');
  except
    on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); Halt(1); end;
  end;
end.
