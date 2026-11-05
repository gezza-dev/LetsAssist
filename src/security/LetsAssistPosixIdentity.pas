unit LetsAssistPosixIdentity;
{$mode objfpc}{$H+}
interface
uses LetsAssistPemCredential, LetsAssistCrypto;
type TPemCredentialClass = class of TPemFileCredential;
function EnsurePosixDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary; const CommonName: string; CredentialClass: TPemCredentialClass): TPemFileCredential;
implementation
uses SysUtils, BaseUnix, Process;

procedure CheckPrivatePath(const Path: string; Directory: Boolean);
var Info: Stat;
begin
  if fpLStat(Path, Info) <> 0 then
    raise Exception.Create('Cannot inspect TLS identity path');
  if (Info.st_uid <> fpGetUID) or
    (Directory and not FPS_ISDIR(Info.st_mode)) or
    (not Directory and (not FPS_ISREG(Info.st_mode) or (Info.st_nlink <> 1))) or
    ((Info.st_mode and &077) <> 0) then
    raise Exception.Create('TLS identity must be owned by this user with private permissions');
end;

function EnsurePosixDeviceIdentity(const DataDirectory: string;
  Crypto: TOpaqueCryptoLibrary; const CommonName: string; CredentialClass: TPemCredentialClass): TPemFileCredential;
var IdentityDir, Stage, Output: string;
begin
  Result := nil;
  if not ForceDirectories(DataDirectory) then
    raise Exception.Create('Cannot create application data directory');
  IdentityDir := IncludeTrailingPathDelimiter(DataDirectory) + 'tls-identity';
  if not DirectoryExists(IdentityDir) then
  begin
    Stage := IdentityDir + '-' + Crypto.GenerateDeviceKeyIdentity;
    if fpMkdir(Stage, &700) <> 0 then
      raise Exception.Create('Cannot create private TLS identity directory');
    try
      { No shell and no secret command-line arguments. The directory is private
        from creation, including while OpenSSL writes its files. }
      if not RunCommand('/usr/bin/openssl', ['req', '-x509', '-newkey', 'rsa:2048',
        '-nodes', '-days', '3650', '-subj', '/CN=' + CommonName,
        '-keyout', Stage + '/key.pem', '-out', Stage + '/cert.pem'], Output) then
        raise Exception.Create('Cannot generate the local TLS identity');
      if (fpChmod(Stage + '/key.pem', &600) <> 0) or
        (fpChmod(Stage + '/cert.pem', &600) <> 0) then
        raise Exception.Create('Cannot protect the TLS identity');
      if fpRename(Stage, IdentityDir) <> 0 then
      begin
        { Another process may have published its complete identity first. }
        if not DirectoryExists(IdentityDir) then
          raise Exception.Create('Cannot publish the TLS identity');
      end;
    finally
      DeleteFile(Stage + '/key.pem'); DeleteFile(Stage + '/cert.pem');
      RemoveDir(Stage);
    end;
  end;
  CheckPrivatePath(IdentityDir, True);
  CheckPrivatePath(IdentityDir + '/key.pem', False);
  CheckPrivatePath(IdentityDir + '/cert.pem', False);
  if not RunCommand('/usr/bin/openssl', ['x509', '-in', IdentityDir + '/cert.pem',
    '-noout', '-checkend', '0'], Output) then
    raise Exception.Create('Local TLS certificate is invalid or expired; identity was preserved');
  Result := CredentialClass.Create(IdentityDir + '/cert.pem', IdentityDir + '/key.pem');
end;
end.
