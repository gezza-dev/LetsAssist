program UnifiedSettingsTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, fpjson, jsonparser, LetsAssistSettingsStore,
  LetsAssistIdentityStore, LetsAssistDiagnosticSettings, LetsAssistListeningPort,
  LetsAssistRecentTargets, WindowsNetBirdSettings;

procedure Check(B: Boolean; const Message: string);
begin if not B then raise Exception.Create(Message); end;

function ReadRaw(const Path: string): string;
var L: TStringList;
begin L := TStringList.Create; try L.LoadFromFile(Path); Result := L.Text; finally L.Free; end; end;

procedure Put(const Path, Value: string);
var L: TStringList;
begin L := TStringList.Create; try L.Text := Value; L.SaveToFile(Path); finally L.Free; end; end;

type TWriter = class(TThread)
  Dir: string; Kind: Integer; Error: string;
  procedure Execute; override;
end;
procedure TWriter.Execute;
var I: Integer;
begin
  try
    for I := 1 to 20 do
      if Kind = 0 then SaveDiagnosticSharing(Dir + 'diagnostics-v1.txt', True)
      else SaveListeningPort(Dir + 'listening-port.txt', 45999);
  except on E: Exception do Error := E.Message; end;
end;

var Dir, Before, ProtectedNetBird, ProtectedIdentity: string;
  ID: TGUID; Store: TFileDeviceIdentityStore; Identity, Loaded: TDeviceIdentity;
  NetBird: TWindowsNetBirdSettings; Values, Recovered: TNetBirdSettings;
  Items: TStringList; D: TJSONData; A, B: TWriter; Rejected: Boolean;
  Search: TSearchRec;
begin
  try
    CreateGUID(ID); Dir := IncludeTrailingPathDelimiter(GetTempDir) +
      'LetsAssistUnifiedSettings-' + GUIDToString(ID) + DirectorySeparator;
    ForceDirectories(Dir);
    Store := TFileDeviceIdentityStore.Create(Dir + 'identity-v2.txt');
    NetBird := TWindowsNetBirdSettings.Create(Dir + 'netbird-v1.txt');
    Items := TStringList.Create;
    try
      Identity := Default(TDeviceIdentity);
      Identity.RendezvousLocator := '123 456 789';
      Identity.KeyIdentity := '0123456789abcdef0123456789abcdef';
      Identity.SigningSecret := 'protected-key-test-marker';
      Store.Save(Identity);
      Values := Default(TNetBirdSettings);
      Values.PersonalAccessToken := 'migration-token-test-only';
      Values.SetupKey := 'migration-setup-test-only';
      Values.ManagementUrl := 'https://example.invalid';
      Values.Preferred := ncPersonalAccessToken;
      NetBird.Save(Values);
      SaveListeningPort(Dir + 'listening-port.txt', 45821);
      SaveDiagnosticSharing(Dir + 'diagnostics-v1.txt', True);
      Items.Add('123456789'); Items.Add('remote.example');
      SaveRecentTargets(Dir + 'recent-targets.txt', Items);
      Put(Dir + 'display-v1.txt', 'display-selection-test');
      Put(Dir + 'identity-v1.txt', 'LETSASSIST-IDENTITY-1' + LineEnding + '123 456 789');
      Put(Dir + 'netbird-config.json', '{"sdkOwned":"must remain identical"}');
      Before := ReadRaw(Dir + 'netbird-config.json');
      ProtectedNetBird := ReadRaw(Dir + 'netbird-v1.txt');
      ProtectedIdentity := ReadRaw(Dir + 'identity-v2.txt');
      EnableUnifiedSettings(Dir);
      Check(FindFirst(Dir + '*.txt', faAnyFile, Search) <> 0, 'Legacy TXT files remain in root');
      Check(ReadRaw(Dir + 'netbird-config.json') = Before, 'SDK configuration changed');
      Check(ReadRaw(Dir + 'settings-migration-backup/netbird-v1.txt.bak') = ProtectedNetBird,
        'Original NetBird backup changed');
      Check(ReadRaw(Dir + 'settings-migration-backup/identity-v2.txt.bak') = ProtectedIdentity,
        'Original identity backup changed');
      Check(Store.Load(Loaded) and (Loaded.RendezvousLocator = Identity.RendezvousLocator) and
        (Loaded.KeyIdentity = Identity.KeyIdentity) and (Loaded.SigningSecret = Identity.SigningSecret),
        'Migration changed device identity');
      Check(NetBird.Load(Recovered) and (Recovered.PersonalAccessToken = Values.PersonalAccessToken) and
        (Recovered.SetupKey = Values.SetupKey) and (Recovered.Preferred = ncPersonalAccessToken),
        'Protected credentials did not survive migration');
      Check(Pos(Values.PersonalAccessToken, ReadRaw(Dir + 'settings.json')) = 0,
        'NetBird credentials are plaintext');
      Check(LoadListeningPort(Dir + 'listening-port.txt') = 45821, 'Listening port changed');
      Check(LoadDiagnosticSharing(Dir + 'diagnostics-v1.txt'), 'Consent changed');
      LoadRecentTargets(Dir + 'recent-targets.txt', Items);
      Check((Items.Count = 2) and (Items[0] = '123456789'), 'Recent targets changed');
      ReadSettings(Dir + 'display-v1.txt', Items);
      Check(Items[0] = 'display-selection-test', 'Display selection changed');
      EnableUnifiedSettings(Dir);
      Check(Store.Load(Loaded) and (Loaded.SigningSecret = Identity.SigningSecret), 'Restart lost identity');
      Rejected := False;
      try Store.Save(Identity); except on E: Exception do Rejected := True; end;
      Check(Rejected, 'Existing identity overwritten');
      Identity.RendezvousLocator := '987 654 321'; Store.Update(Identity);
      Check(Store.Load(Loaded) and (Loaded.RendezvousLocator = Identity.RendezvousLocator), 'Locator update failed');
      Store.RewrapSigningSecret('rewrapped-same-key-test-marker');
      Check(Store.Load(Loaded) and (Loaded.SigningSecret = 'rewrapped-same-key-test-marker'), 'Key rewrap failed');
      D := GetJSON(ReadRaw(Dir + 'settings.json'));
      try TJSONObject(D).Add('futureSetting', 'retain'); Put(Dir + 'settings.json', D.AsJSON);
      finally D.Free; end;
      Items.Clear; Items.Add('True');
      WriteSettings(Dir + 'administrator-v1.txt', Items);
      A := TWriter.Create(True); B := TWriter.Create(True);
      try
        A.Dir := Dir; A.Kind := 0; B.Dir := Dir; B.Kind := 1;
        A.Start; B.Start; A.WaitFor; B.WaitFor;
        Check((A.Error = '') and (B.Error = ''), 'Concurrent write failed');
      finally A.Free; B.Free; end;
      Check(LoadDiagnosticSharing(Dir + 'diagnostics-v1.txt') and
        (LoadListeningPort(Dir + 'listening-port.txt') = 45999), 'Concurrent update lost settings');
      Check(Pos('futureSetting', ReadRaw(Dir + 'settings.json')) > 0, 'Unknown setting lost');
      ReadSettings(Dir + 'administrator-v1.txt', Items);
      Check((Items.Count = 1) and (Items[0] = 'True'), 'Concurrent update lost administrator preference');
      Check(not FileExists(Dir + 'administrator-v1.txt'), 'Administrator preference created a legacy TXT file');
      Check(NetBird.Load(Recovered) and (Recovered.SetupKey = Values.SetupKey), 'Unrelated write lost credentials');
      Before := ReadRaw(Dir + 'settings.json');
      Put(Dir + 'settings.json', '{invalid');
      Rejected := False;
      try Store.Load(Loaded); except on E: Exception do Rejected := True; end;
      Check(Rejected, 'Corrupt JSON treated as missing identity');
      Rejected := False;
      try SaveDiagnosticSharing(Dir + 'diagnostics-v1.txt', True); except on E: Exception do Rejected := True; end;
      Check(Rejected and (Trim(ReadRaw(Dir + 'settings.json')) = '{invalid'), 'Corrupt JSON overwritten');
      Put(Dir + 'settings.json', Before);
      SysUtils.RenameFile(Dir + 'settings.json', Dir + 'settings.saved');
      ForceDirectories(Dir + 'settings.json');
      Rejected := False;
      try SaveListeningPort(Dir + 'listening-port.txt', 1234); except on E: Exception do Rejected := True; end;
      Check(Rejected, 'Failed atomic replace reported success');
      RemoveDir(Dir + 'settings.json');
      SysUtils.RenameFile(Dir + 'settings.saved', Dir + 'settings.json');
      Check(LoadListeningPort(Dir + 'listening-port.txt') = 45999, 'Failed write lost prior settings');
      Check(not FileExists(Dir + 'diagnostics-v1.txt'), 'Save recreated TXT file');
    finally Items.Free; NetBird.Free; Store.Free; end;
    WriteLn('Unified JSON settings: full migration, backup, identity, DPAPI, SDK isolation, restart, concurrent writes, corruption and write failure: OK');
  except on E: Exception do begin WriteLn(StdErr, E.ClassName, ': ', E.Message); Halt(1); end; end;
end.
