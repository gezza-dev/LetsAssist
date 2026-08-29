program IdentityStoreTests;

{$mode objfpc}{$H+}

uses
  Classes,
  LetsAssistIdentityStore,
  SysUtils;

const
  SAMPLE_KEY_IDENTITY = '0123456789abcdef0123456789abcdef';

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure WriteLines(const AFileName: string; const AValues: array of string);
var
  Lines: TStringList;
  Value: string;
begin
  Lines := TStringList.Create;
  try
    for Value in AValues do
      Lines.Add(Value);
    Lines.SaveToFile(AFileName);
  finally
    Lines.Free;
  end;
end;

function MakeIdentity(const ALocator, AKeyIdentity: string): TDeviceIdentity;
begin
  Result := Default(TDeviceIdentity);
  Result.RendezvousLocator := ALocator;
  Result.KeyIdentity := AKeyIdentity;
end;

procedure TestRoundTrip(const ADirectory: string);
var
  FileName: string;
  Loaded: TDeviceIdentity;
  Store: TFileDeviceIdentityStore;
begin
  FileName := IncludeTrailingPathDelimiter(ADirectory) + 'identity-v2.txt';
  Store := TFileDeviceIdentityStore.Create(FileName);
  try
    Check(not Store.Load(Loaded), 'Missing identity was reported as present');
    Store.Save(MakeIdentity('123-456-789', SAMPLE_KEY_IDENTITY));
    Check(Store.Load(Loaded), 'Stored identity was not found');
    Check(Loaded.RendezvousLocator = '123 456 789',
      'The rendezvous locator was not normalized');
    Check(Loaded.KeyIdentity = SAMPLE_KEY_IDENTITY,
      'The key identity was not preserved');
    WriteLn('Persistent device identity reload: OK');
  finally
    Store.Free;
    DeleteFile(FileName);
  end;
end;

{ An installation that predates the split must keep the identifier its user
  already knows; only the key identity is new. }
procedure TestLegacyMigration(const ADirectory: string);
var
  Legacy: string;
  Loaded: TDeviceIdentity;
  Store: TFileDeviceIdentityStore;
  Target: string;
begin
  Legacy := IncludeTrailingPathDelimiter(ADirectory) + 'identity-v1.txt';
  Target := IncludeTrailingPathDelimiter(ADirectory) + 'identity-v2.txt';
  WriteLines(Legacy, ['LETSASSIST-IDENTITY-1', '987 654 321']);
  Store := TFileDeviceIdentityStore.Create(Target, Legacy);
  try
    Check(Store.Load(Loaded), 'The previous identity file was ignored');
    Check(Loaded.RendezvousLocator = '987 654 321',
      'Migration did not keep the identifier the user already knows');
    Check(Loaded.KeyIdentity = '',
      'Migration invented a key identity instead of leaving it to the caller');
    Store.Save(MakeIdentity(Loaded.RendezvousLocator, SAMPLE_KEY_IDENTITY));
    Check(Store.Load(Loaded), 'The migrated identity was not stored');
    Check((Loaded.RendezvousLocator = '987 654 321') and
      (Loaded.KeyIdentity = SAMPLE_KEY_IDENTITY),
      'The migrated identity was not reloaded intact');
    { The previous file must survive: it is the only record of that
      identifier, and removing it would be irreversible. }
    Check(FileExists(Legacy),
      'Migration deleted the previous identity file');
    WriteLn('Legacy identity migration: OK');
  finally
    Store.Free;
    DeleteFile(Legacy);
    DeleteFile(Target);
  end;
end;

procedure TestInvalidContentIsRejected(const ADirectory: string);
var
  FileName: string;
  Loaded: TDeviceIdentity;
  Rejected: Boolean;
  Store: TFileDeviceIdentityStore;

  procedure ExpectRejected(const AValues: array of string;
    const AMessage: string);
  begin
    DeleteFile(FileName);
    WriteLines(FileName, AValues);
    Rejected := False;
    try
      Store.Load(Loaded);
    except
      on E: ELetsAssistIdentityStore do
        Rejected := True;
    end;
    Check(Rejected, AMessage);
  end;

begin
  FileName := IncludeTrailingPathDelimiter(ADirectory) + 'identity-v2.txt';
  Store := TFileDeviceIdentityStore.Create(FileName);
  try
    ExpectRejected(['LETSASSIST-IDENTITY-2', 'invalid', SAMPLE_KEY_IDENTITY],
      'An invalid rendezvous locator was accepted');
    ExpectRejected(['LETSASSIST-IDENTITY-2', '123 456 789', 'too-short'],
      'An invalid key identity was accepted');
    ExpectRejected(['LETSASSIST-IDENTITY-2', '123 456 789',
      '0123456789abcdef0123456789abcdeZ'],
      'A non-hexadecimal key identity was accepted');
    ExpectRejected(['LETSASSIST-IDENTITY-1', '123 456 789'],
      'The superseded single-value format was accepted as current');
    WriteLn('Invalid stored device identity rejection: OK');

    DeleteFile(FileName);
    Rejected := False;
    try
      Store.Save(MakeIdentity('123 456 789', 'not-a-key-identity'));
    except
      on E: ELetsAssistIdentityStore do
        Rejected := True;
    end;
    Check(Rejected, 'An invalid key identity was written to disk');
    WriteLn('Invalid key identity write rejection: OK');
  finally
    Store.Free;
    DeleteFile(FileName);
  end;
end;

var
  DirectoryName: string;
begin
  DirectoryName := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'LetsAssistIdentityStoreTests-' + IntToStr(GetTickCount64);
  ForceDirectories(DirectoryName);
  try
    TestRoundTrip(DirectoryName);
    TestLegacyMigration(DirectoryName);
    TestInvalidContentIsRejected(DirectoryName);
  finally
    RemoveDir(DirectoryName);
  end;
  WriteLn('LetsAssist identity store tests: OK');
end.
