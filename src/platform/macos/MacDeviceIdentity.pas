unit MacDeviceIdentity;
{$mode objfpc}{$H+}
interface
uses MacFileCredential, LetsAssistCrypto;
function EnsureMacDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary): TMacFileCredential;
implementation
uses LetsAssistPosixIdentity;
function EnsureMacDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary): TMacFileCredential;
begin
  Result := TMacFileCredential(EnsurePosixDeviceIdentity(DataDirectory, Crypto,
    'LetsAssist Mac', TMacFileCredential));
end;
end.
