unit LinuxDeviceIdentity;
{$mode objfpc}{$H+}
interface
uses LetsAssistPemCredential, LetsAssistCrypto;
function EnsureLinuxDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary): TPemFileCredential;
implementation
uses LetsAssistPosixIdentity;
function EnsureLinuxDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary): TPemFileCredential;
begin
  Result := EnsurePosixDeviceIdentity(DataDirectory, Crypto,
    'LetsAssist Linux', TPemFileCredential);
end;
end.
