program NetBirdSettingsTests;

{$mode objfpc}{$H+}

{ The technician's own NetBird credentials, at rest.

  A personal access token carrying an admin role can do everything the NetBird
  API allows on that tenant, and a setup key lets anyone holding it join the
  network. Neither belongs in a file anybody can read. }

uses
  Classes,
  SysUtils,
  WindowsNetBirdSettings;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function ReadWholeFile(const APath: string): string;
var
  Stream: TFileStream;
  Raw: AnsiString;
begin
  Stream := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Raw, Stream.Size);
    if Stream.Size > 0 then
      Stream.ReadBuffer(Raw[1], Stream.Size);
  finally
    Stream.Free;
  end;
  Result := string(Raw);
end;

procedure Run;
const
  TOKEN = 'nbp_ThisIsAPersonalAccessToken0123456789';
  SETUP_KEY = '61EA4C2B-9988-4A8B-9F81-09219D80D8D2';
var
  Loaded: TNetBirdSettings;
  Path: string;
  Settings: TWindowsNetBirdSettings;
  Stored: string;
  Values: TNetBirdSettings;
begin
  Path := IncludeTrailingPathDelimiter(GetTempDir) +
    'letsassist-netbird-settings-test.txt';
  DeleteFile(Path);
  Settings := TWindowsNetBirdSettings.Create(Path);
  try
    Check(not Settings.Load(Loaded), 'Missing settings were reported present');
    Check(not TWindowsNetBirdSettings.IsUsable(Loaded),
      'Empty settings were called usable');

    Values := Default(TNetBirdSettings);
    Values.PersonalAccessToken := TOKEN;
    Values.SetupKey := SETUP_KEY;
    Values.ManagementUrl := 'https://netbird.example.net';
    Settings.Save(Values);

    { Neither secret may appear in the file. This is the whole point of the
      unit, and the one thing that would be silently wrong if the wrapping
      were skipped. }
    Stored := ReadWholeFile(Path);
    Check(Pos(TOKEN, Stored) = 0,
      'The access token was written where it could be read');
    Check(Pos(SETUP_KEY, Stored) = 0,
      'The setup key was written where it could be read');
    { The management server is not a secret, and being able to see it is
      useful when something is misconfigured. }
    Check(Pos('netbird.example.net', Stored) > 0,
      'The management server was hidden for no reason');

    Check(Settings.Load(Loaded), 'Stored settings were not found');
    Check(Loaded.PersonalAccessToken = TOKEN,
      'The access token did not survive being stored');
    Check(Loaded.SetupKey = SETUP_KEY,
      'The setup key did not survive being stored');
    Check(Loaded.ManagementUrl = 'https://netbird.example.net',
      'The management server did not survive being stored');
    Check(TWindowsNetBirdSettings.IsUsable(Loaded),
      'Settings with both credentials were called unusable');

    { Either credential alone is enough to join a network. }
    Values := Default(TNetBirdSettings);
    Values.SetupKey := SETUP_KEY;
    Check(TWindowsNetBirdSettings.IsUsable(Values),
      'A setup key alone was called unusable');
    Values := Default(TNetBirdSettings);
    Values.PersonalAccessToken := TOKEN;
    Check(TWindowsNetBirdSettings.IsUsable(Values),
      'A token alone was called unusable');

    { Saving again replaces what was there rather than refusing: these are
      credentials a person changes, not key material. }
    Values := Default(TNetBirdSettings);
    Values.PersonalAccessToken := 'nbp_ADifferentToken';
    Settings.Save(Values);
    Check(Settings.Load(Loaded), 'Replaced settings were not found');
    Check(Loaded.PersonalAccessToken = 'nbp_ADifferentToken',
      'The replacement token was not stored');
    Check(Loaded.SetupKey = '',
      'A setup key survived being cleared');

    { A file from another machine cannot be unwrapped here, and the answer to
      that is an empty page to fill in again, not a refusal to start. }
    Settings.Free;
    Settings := nil;
    with TFileStream.Create(Path, fmCreate) do
    try
      Stored := 'LETSASSIST-NETBIRD-1'#10'bm90LWEtYmxvYg=='#10'x'#10#10;
      WriteBuffer(Stored[1], Length(Stored));
    finally
      Free;
    end;
    Settings := TWindowsNetBirdSettings.Create(Path);
    Check(not Settings.Load(Loaded),
      'A file that cannot be unwrapped was reported as read');
    Check(Loaded.PersonalAccessToken = '',
      'An unreadable file left something behind');
  finally
    Settings.Free;
    DeleteFile(Path);
  end;
  WriteLn('LetsAssist NetBird settings tests: OK');
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
