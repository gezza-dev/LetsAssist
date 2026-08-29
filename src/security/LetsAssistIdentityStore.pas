unit LetsAssistIdentityStore;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  LetsAssistCrypto,
  SysUtils;

type
  ELetsAssistIdentityStore = class(Exception);

  { Two identities that used to be one. The rendezvous locator is the
    nine-digit value the user reads out; it will be assigned by the rendezvous
    server and may be rotated or revoked. The key identity names this
    installation's key material and must stay stable for the life of the
    certificate, so that a machine which has never reached the rendezvous can
    still be assisted over the local network. }
  TDeviceIdentity = record
    RendezvousLocator: string;
    KeyIdentity: string;
  end;

  TFileDeviceIdentityStore = class
  private
    FFileName: string;
    FLegacyFileName: string;
    function LoadLegacyLocator(out ALocator: string): Boolean;
  public
    constructor Create(const AFileName: string;
      const ALegacyFileName: string = '');
    function Load(out AIdentity: TDeviceIdentity): Boolean;
    procedure Save(const AIdentity: TDeviceIdentity);
  end;

implementation

const
  IDENTITY_FILE_HEADER = 'LETSASSIST-IDENTITY-1';
  IDENTITY_FILE_HEADER_V2 = 'LETSASSIST-IDENTITY-2';

function IsKeyIdentity(const AValue: string): Boolean;
var
  Character: Char;
begin
  Result := Length(AValue) = 32;
  if not Result then
    Exit;
  for Character in AValue do
    if not (Character in ['0'..'9', 'a'..'f']) then
      Exit(False);
end;

constructor TFileDeviceIdentityStore.Create(const AFileName: string;
  const ALegacyFileName: string);
begin
  inherited Create;
  if Trim(AFileName) = '' then
    raise ELetsAssistIdentityStore.Create('Identity file name is empty');
  FFileName := AFileName;
  FLegacyFileName := ALegacyFileName;
end;

{ Reads the single-value file written before the locator and the key identity
  were separated. The old file is left in place: it is the only record of the
  identifier the user already knows, and removing it would be irreversible. }
function TFileDeviceIdentityStore.LoadLegacyLocator(
  out ALocator: string): Boolean;
var
  Lines: TStringList;
begin
  ALocator := '';
  Result := False;
  if (FLegacyFileName = '') or not FileExists(FLegacyFileName) then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FLegacyFileName);
    if (Lines.Count <> 2) or (Lines[0] <> IDENTITY_FILE_HEADER) then
      Exit;
    try
      ALocator := NormalizeDeviceId(Lines[1]);
      Result := True;
    except
      on E: ELetsAssistCrypto do
        Result := False;
    end;
  finally
    Lines.Free;
  end;
end;

function TFileDeviceIdentityStore.Load(out AIdentity: TDeviceIdentity): Boolean;
var
  Lines: TStringList;
begin
  AIdentity := Default(TDeviceIdentity);
  if not FileExists(FFileName) then
  begin
    { An installation that predates the split keeps the identifier its user
      already knows; only the key identity is new. }
    Result := LoadLegacyLocator(AIdentity.RendezvousLocator);
    Exit;
  end;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FFileName);
    if (Lines.Count <> 3) or (Lines[0] <> IDENTITY_FILE_HEADER_V2) then
      raise ELetsAssistIdentityStore.Create(
        'The local device identity file has an unsupported format');
    try
      AIdentity.RendezvousLocator := NormalizeDeviceId(Lines[1]);
    except
      on E: ELetsAssistCrypto do
        raise ELetsAssistIdentityStore.Create(
          'The local device identity file contains an invalid device ID');
    end;
    AIdentity.KeyIdentity := LowerCase(Trim(Lines[2]));
    if not IsKeyIdentity(AIdentity.KeyIdentity) then
      raise ELetsAssistIdentityStore.Create(
        'The local device identity file contains an invalid key identity');
    Result := True;
  finally
    Lines.Free;
  end;
end;

procedure TFileDeviceIdentityStore.Save(const AIdentity: TDeviceIdentity);
var
  DirectoryName: string;
  Lines: TStringList;
  NormalizedId: string;
  TemporaryFileName: string;
begin
  NormalizedId := NormalizeDeviceId(AIdentity.RendezvousLocator);
  if not IsKeyIdentity(LowerCase(AIdentity.KeyIdentity)) then
    raise ELetsAssistIdentityStore.Create(
      'The local device key identity is invalid');
  DirectoryName := ExtractFileDir(FFileName);
  if (DirectoryName <> '') and not ForceDirectories(DirectoryName) then
    raise ELetsAssistIdentityStore.CreateFmt(
      'Unable to create the local identity directory: %s', [DirectoryName]);
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(IDENTITY_FILE_HEADER_V2);
    Lines.Add(NormalizedId);
    Lines.Add(LowerCase(AIdentity.KeyIdentity));
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  if FileExists(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'The local device identity already exists');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to store the local device identity');
  end;
end;

end.
