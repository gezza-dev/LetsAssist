unit LetsAssistCredentialIntf;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  SysUtils;

type
  ELetsAssistCredential = class(Exception);

  { The device's own TLS credential, seen by everything that does not need to
    know how the platform stores it. Windows keeps a certificate and a
    non-exportable key in the user's certificate store; other systems keep a
    certificate and key file, or a blob. What every platform must provide is
    the same: a stable credential for this installation, and the SHA-256
    fingerprint that binds the OPAQUE authentication transcript to the TLS
    channel actually in use. }
  IDeviceCredential = interface
    ['{4B9C5E71-2A08-4D63-9E15-7C3A8F0B62D4}']
    { Lowercase hexadecimal SHA-256 of the local certificate. This is the
      channel binding, so it must describe the certificate the transport will
      really present, not a copy or a re-encoding of it. }
    function Sha256Fingerprint: string;
    { True when this run had to create the credential rather than reuse a
      stored one. Only of interest to diagnostics. }
    function WasCreated: Boolean;
    { Short human-readable description for logs. Must not contain key
      material or anything secret. }
    function Describe: string;
  end;

implementation

end.
