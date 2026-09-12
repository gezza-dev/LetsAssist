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
    { The Ed25519 seed this machine signs with, base64. The rendezvous knows
      the machine only by the public half and accepts a claim on an identity
      only from whoever can sign for it, so losing this is losing the number
      written on the note beside the screen.

      It lives in this file rather than in the platform's key store, which is
      where it belongs and where the TLS credential already is. That is the
      next thing to do here, not a decision. }
    SigningSecret: string;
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
    { Records a new locator, or a signing key the identity did not have.

      Save refuses to write over an identity that exists, because overwriting
      key material silently is how a machine loses the ability to prove who it
      is. This keeps that rule where it matters and relaxes it where it does
      not: the key identity may never change, a signing key may be added but
      never replaced, and the locator may be set freely - the rendezvous
      assigns it and may assign a different one than was asked for. }
    procedure Update(const AIdentity: TDeviceIdentity);
    { Changes how the same signing key is stored, not which key it is.

      Update refuses to replace a signing key, because losing one loses the
      ability to prove which machine this is. Re-wrapping a key - moving it
      from the clear into the platform's protection - is not replacing it, but
      the store cannot tell the two apart by looking. So the caller says which
      it means by choosing this name, and the distinction stays visible at
      every call site instead of living in a flag. }
    procedure RewrapSigningSecret(const ASigningSecret: string);
  end;

implementation

uses LetsAssistSettingsStore;

const
  IDENTITY_FILE_HEADER = 'LETSASSIST-IDENTITY-1';
  IDENTITY_FILE_HEADER_V2 = 'LETSASSIST-IDENTITY-2';
  IDENTITY_FILE_HEADER_V3 = 'LETSASSIST-IDENTITY-3';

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
  if (FLegacyFileName = '') or not SettingsExist(FLegacyFileName) then
    Exit;
  Lines := TStringList.Create;
  try
    ReadSettings(FLegacyFileName, Lines);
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
  if not SettingsExist(FFileName) then
  begin
    { An installation that predates the split keeps the identifier its user
      already knows; only the key identity is new. }
    Result := LoadLegacyLocator(AIdentity.RendezvousLocator);
    Exit;
  end;
  Lines := TStringList.Create;
  try
    ReadSettings(FFileName, Lines);
    { Version 2 is three lines; version 3 adds a signing key. Both are read,
      because a machine that has been through an older build still holds a
      number somebody has written down.

      A version 3 file may have three lines too: an identity that has not yet
      been given a signing key is a real state, and a trailing empty line is
      dropped when the file is read back. }
    if (Lines.Count < 3) or not ((Lines[0] = IDENTITY_FILE_HEADER_V2) or
      (Lines[0] = IDENTITY_FILE_HEADER_V3)) then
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
    { A version 2 identity has no signing key. It is left empty rather than
      invented here: whoever loads it decides whether to make one, and saying
      so is the whole point of reading an older file. }
    if (Lines[0] = IDENTITY_FILE_HEADER_V3) and (Lines.Count > 3) then
      AIdentity.SigningSecret := Trim(Lines[3]);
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
    Lines.Add(IDENTITY_FILE_HEADER_V3);
    Lines.Add(NormalizedId);
    Lines.Add(LowerCase(AIdentity.KeyIdentity));
    Lines.Add(AIdentity.SigningSecret);
    if UnifiedSettings(FFileName) then
    begin WriteSettings(FFileName, Lines, True); Exit; end;
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  if SettingsExist(FFileName) then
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

procedure TFileDeviceIdentityStore.Update(const AIdentity: TDeviceIdentity);
var
  Existing: TDeviceIdentity;
  Lines: TStringList;
  NormalizedId: string;
  Secret: string;
  TemporaryFileName: string;
begin
  NormalizedId := NormalizeDeviceId(AIdentity.RendezvousLocator);
  if not Load(Existing) then
    raise ELetsAssistIdentityStore.Create(
      'There is no local device identity to update');
  if LowerCase(AIdentity.KeyIdentity) <> LowerCase(Existing.KeyIdentity) then
    raise ELetsAssistIdentityStore.Create(
      'The local device key identity cannot be changed');
  Secret := Existing.SigningSecret;
  if Secret = '' then
    Secret := AIdentity.SigningSecret
  else if (AIdentity.SigningSecret <> '') and
    (AIdentity.SigningSecret <> Secret) then
    raise ELetsAssistIdentityStore.Create(
      'The local device signing key cannot be replaced');
  if (Existing.RendezvousLocator = NormalizedId) and
    (Existing.SigningSecret = Secret) then
    Exit;
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(IDENTITY_FILE_HEADER_V3);
    Lines.Add(NormalizedId);
    Lines.Add(LowerCase(Existing.KeyIdentity));
    Lines.Add(Secret);
    if UnifiedSettings(FFileName) then
    begin WriteSettings(FFileName, Lines, False); Exit; end;
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  { Written aside and moved into place, so a machine that loses power partway
    through still has an identity when it comes back. }
  if not DeleteFile(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to replace the local device identity');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to store the local device identity');
  end;
end;

procedure TFileDeviceIdentityStore.RewrapSigningSecret(
  const ASigningSecret: string);
var
  Existing: TDeviceIdentity;
  Lines: TStringList;
  TemporaryFileName: string;
begin
  if ASigningSecret = '' then
    raise ELetsAssistIdentityStore.Create(
      'There is no signing key to store');
  if not Load(Existing) then
    raise ELetsAssistIdentityStore.Create(
      'There is no local device identity to update');
  if Existing.SigningSecret = ASigningSecret then
    Exit;
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(IDENTITY_FILE_HEADER_V3);
    Lines.Add(NormalizeDeviceId(Existing.RendezvousLocator));
    Lines.Add(LowerCase(Existing.KeyIdentity));
    Lines.Add(ASigningSecret);
    if UnifiedSettings(FFileName) then
    begin WriteSettings(FFileName, Lines, False); Exit; end;
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  if not DeleteFile(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to replace the local device identity');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ELetsAssistIdentityStore.Create(
      'Unable to store the local device identity');
  end;
end;

end.