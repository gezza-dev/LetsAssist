unit WindowsNetBirdSettings;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ What the technician tells LetsAssist about their own NetBird account.

  Two credentials, because they are two different things and either can do the
  job:

  A **personal access token** is permission to create setup keys. It never
  leaves this machine: the client mints a fresh key for each session -
  ephemeral, single use, short lived - and only that key travels to the
  assisted machine. It is also the heavier secret, because a token carrying an
  admin role can do everything else the NetBird API allows on that tenant.

  A **setup key** is a key that enrols a machine. Written here by hand, the
  same long-lived key travels to every assisted machine, and anyone who
  learned it could join the technician's network.

  Both are held the way the device signing key is: wrapped with DPAPI under
  the logged-on user, with entropy of their own so a blob taken from this file
  is of no use to another application running as the same user. That is
  protection at rest and nothing more - anything running as that user can
  still read them, which is why the token's role is worth choosing carefully
  and why a service user dedicated to this is better than a personal one. }

type
  ENetBirdSettings = class(Exception);

  TNetBirdSettings = record
    { Permission to mint keys. Preferred when present. }
    PersonalAccessToken: string;
    { A key written by hand, used when there is no token. }
    SetupKey: string;
    { The management server, empty for NetBird's own cloud. Present so that a
      self-hosted control plane needs no new build. }
    ManagementUrl: string;
  end;

  TWindowsNetBirdSettings = class
  private
    FFileName: string;
  public
    constructor Create(const AFileName: string);
    { Reads what is stored. A file that cannot be unwrapped - copied from
      another machine, or another account's - reads as empty rather than
      raising, because the technician can simply enter the credentials again
      and a machine that refuses to start is worse. }
    function Load(out ASettings: TNetBirdSettings): Boolean;
    procedure Save(const ASettings: TNetBirdSettings);
    { True when there is enough here to join a network at all. }
    class function IsUsable(const ASettings: TNetBirdSettings): Boolean;
  end;

implementation

uses
  Base64,
  Classes,
  WindowsProtectedSecret;

const
  SETTINGS_FILE_HEADER = 'LETSASSIST-NETBIRD-1';

function Wrap(const AValue: string): string;
var
  Raw: TBytes;
begin
  Result := '';
  if AValue = '' then
    Exit;
  Raw := TEncoding.UTF8.GetBytes(AValue);
  Result := EncodeStringBase64(TEncoding.ANSI.GetString(
    ProtectSecret(Raw)));
end;

function Unwrap(const AValue: string): string;
var
  Raw: TBytes;
  Wrapped: AnsiString;
begin
  Result := '';
  if AValue = '' then
    Exit;
  Wrapped := DecodeStringBase64(AValue);
  SetLength(Raw, Length(Wrapped));
  if Length(Wrapped) > 0 then
    Move(Wrapped[1], Raw[0], Length(Wrapped));
  Result := TEncoding.UTF8.GetString(UnprotectSecret(Raw));
end;

constructor TWindowsNetBirdSettings.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
end;

class function TWindowsNetBirdSettings.IsUsable(
  const ASettings: TNetBirdSettings): Boolean;
begin
  Result := (Trim(ASettings.PersonalAccessToken) <> '') or
    (Trim(ASettings.SetupKey) <> '');
end;

function TWindowsNetBirdSettings.Load(
  out ASettings: TNetBirdSettings): Boolean;
var
  Lines: TStringList;
begin
  ASettings := Default(TNetBirdSettings);
  Result := False;
  if not FileExists(FFileName) then
    Exit;
  Lines := TStringList.Create;
  try
    try
      Lines.LoadFromFile(FFileName);
      if (Lines.Count < 3) or (Lines[0] <> SETTINGS_FILE_HEADER) then
        Exit;
      ASettings.PersonalAccessToken := Unwrap(Lines[1]);
      ASettings.SetupKey := Unwrap(Lines[2]);
      if Lines.Count > 3 then
        ASettings.ManagementUrl := Lines[3];
      Result := True;
    except
      on E: Exception do
      begin
        { Unreadable rather than fatal: a settings file carried to another
          machine cannot be unwrapped there, and the answer to that is to type
          the credentials again, not to refuse to start. }
        ASettings := Default(TNetBirdSettings);
        Result := False;
      end;
    end;
  finally
    Lines.Free;
  end;
end;

procedure TWindowsNetBirdSettings.Save(const ASettings: TNetBirdSettings);
var
  DirectoryName: string;
  Lines: TStringList;
  TemporaryFileName: string;
begin
  DirectoryName := ExtractFileDir(FFileName);
  if (DirectoryName <> '') and not ForceDirectories(DirectoryName) then
    raise ENetBirdSettings.CreateFmt(
      'Unable to create the settings directory: %s', [DirectoryName]);
  TemporaryFileName := FFileName + '.tmp';
  Lines := TStringList.Create;
  try
    Lines.Add(SETTINGS_FILE_HEADER);
    Lines.Add(Wrap(Trim(ASettings.PersonalAccessToken)));
    Lines.Add(Wrap(Trim(ASettings.SetupKey)));
    Lines.Add(Trim(ASettings.ManagementUrl));
    Lines.SaveToFile(TemporaryFileName);
  finally
    Lines.Free;
  end;
  { Written aside and moved into place, so an interrupted save does not leave
    half a credential behind. }
  if FileExists(FFileName) and not DeleteFile(FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ENetBirdSettings.Create('Unable to replace the stored settings');
  end;
  if not RenameFile(TemporaryFileName, FFileName) then
  begin
    DeleteFile(TemporaryFileName);
    raise ENetBirdSettings.Create('Unable to store the settings');
  end;
end;

end.
