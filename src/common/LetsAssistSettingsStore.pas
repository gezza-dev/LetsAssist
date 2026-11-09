unit LetsAssistSettingsStore;

{$mode objfpc}{$H+}
{$if defined(DARWIN) or defined(LINUX)}{$define LETSASSIST_POSIX_SETTINGS}{$endif}

interface

uses Classes, SysUtils;

{ Existing component parsers retain their validation and secret protection.
  Legacy paths identify sections; the application enables one shared store. }
procedure EnableUnifiedSettings(const Directory: string);
function UnifiedSettings(const LegacyPath: string): Boolean;
function SettingsExist(const LegacyPath: string): Boolean;
procedure ReadSettings(const LegacyPath: string; Lines: TStrings);
procedure WriteSettings(const LegacyPath: string; Lines: TStrings;
  CreateOnly: Boolean = False);

implementation

uses fpjson, jsonparser {$IFDEF WINDOWS}, Windows{$ENDIF}
  {$IFDEF LINUX}, Linux,LetsAssistLinuxFileFlags{$ENDIF}
  {$IFDEF LETSASSIST_POSIX_SETTINGS}, BaseUnix, Unix{$ENDIF};

const
  Names: array[0..15] of string = ('identity-v2.txt', 'identity-v1.txt',
    'netbird-v1.txt', 'display-v1.txt', 'listening-port.txt',
    'recent-targets.txt', 'diagnostics-v1.txt', 'wallpaper-recovery.txt', 'theme-v1.txt', 'quality-monitor-v1.txt', 'proxy-v1.txt', 'nostr-relays-v1.txt', 'screen-sharing-v1.txt', 'font-smoothing-recovery.txt', 'administrator-v1.txt', 'linux-wallpaper-recovery-v1.txt');
  Sections: array[0..15] of string = ('identity', 'legacyIdentity', 'netbird',
    'display', 'listeningPort', 'recentTargets', 'diagnosticLogs', 'wallpaperRecovery', 'theme', 'qualityMonitor', 'proxy', 'nostrRelays', 'screenSharing', 'fontSmoothingRecovery', 'administrator', 'linuxWallpaperRecovery');
  Fields: array[0..15] of string = (
    'format|locator|keyIdentity|signingSecret', 'format|locator',
    'format|personalAccessTokenProtected|setupKeyProtected|managementUrl|preferred',
    'selection', 'port', '', 'sharing', 'restoreEnabled', 'mode', 'enabled', 'mode|host|port|authenticate|username|passwordProtected|type|verifyCertificate|systemCredentialProxy|systemUsername|systemPasswordProtected|manualProfiles', '', 'grayscaleFontSmoothing', 'pending|originalEnabled|originalType|logonScope', 'alwaysElevate', 'state');
var Root: string; Lock: TRTLCriticalSection;

{ The native macOS credential backend updates the same JSON document. Keep
  read/modify/rename under the same process-shared lock, preserving its section. }
{$IFDEF LETSASSIST_POSIX_SETTINGS}
const
  {$IFDEF DARWIN}StoreNoFollow = $100; StoreCloseOnExec = $1000000;{$ELSE}
  StoreNoFollow = LINUX_OPEN_NOFOLLOW; StoreCloseOnExec = O_CLOEXEC;{$ENDIF}
function StoreFChmod(FD: LongInt; Mode: Cardinal): LongInt; cdecl; external 'c' name 'fchmod';
function StoreFlock(FD, Operation: LongInt): LongInt; cdecl; external 'c' name 'flock';
{$IFDEF DARWIN}
function StoreACL(FD, Kind: LongInt): Pointer; cdecl; external 'c' name 'acl_get_fd_np';
function StoreACLEntry(ACL: Pointer; Which: LongInt; var Entry: Pointer): LongInt; cdecl; external 'c' name 'acl_get_entry';
function StoreACLFree(ACL: Pointer): LongInt; cdecl; external 'c' name 'acl_free';
{$ENDIF}
procedure CheckStoreFD(FD: LongInt; Directory, PrivateMode: Boolean);
var Info: Stat; {$IFDEF DARWIN}ACL, Entry: Pointer;{$ENDIF}
begin
  if (fpFStat(FD, Info) <> 0) or (Info.st_uid <> fpGetEUid) or
    (Directory and not FPS_ISDIR(Info.st_mode)) or
    ((not Directory) and ((not FPS_ISREG(Info.st_mode)) or (Info.st_nlink <> 1))) or
    (PrivateMode and ((Info.st_mode and &77) <> 0)) then
    raise EInOutError.Create('Unsafe settings file permissions or type');
  {$IFDEF DARWIN}
  ACL := StoreACL(FD, $100);
  if ACL = nil then begin
    if fpGetErrNo = ESysENOENT then Exit;
    raise EInOutError.Create('Cannot verify settings access list');
  end;
  try
    Entry := nil;
    if StoreACLEntry(ACL, 0, Entry) <> -1 then
      raise EInOutError.Create('Settings must not have an extended access list');
  finally StoreACLFree(ACL); end;
  {$ENDIF}
end;
{$ENDIF}
function AcquireStore(const Directory: string): LongInt;
{$IFDEF LETSASSIST_POSIX_SETTINGS}var FD: LongInt;{$ENDIF}
begin
  Result := -1;
  {$IFDEF LETSASSIST_POSIX_SETTINGS}
  if not ForceDirectories(Directory) then raise EInOutError.Create('Cannot create settings directory');
  FD := fpOpen(ExcludeTrailingPathDelimiter(Directory), O_RDONLY or StoreNoFollow or StoreCloseOnExec);
  if FD < 0 then RaiseLastOSError;
  try
    CheckStoreFD(FD, True, False);
    if StoreFChmod(FD, &700) <> 0 then RaiseLastOSError;
  finally fpClose(FD); end;
  Result := fpOpen(Directory + '.settings.lock', O_RDWR or O_CREAT or O_NONBLOCK or StoreNoFollow or StoreCloseOnExec, &600);
  if Result < 0 then RaiseLastOSError;
  try
    CheckStoreFD(Result, False, True);
    if StoreFlock(Result, 2) <> 0 then RaiseLastOSError;
  except fpClose(Result); Result := -1; raise; end;
  {$ENDIF}
end;
procedure ReleaseStore(FD: LongInt);
begin
  {$IFDEF LETSASSIST_POSIX_SETTINGS}
  if FD >= 0 then begin StoreFlock(FD, 8); fpClose(FD); end;
  {$ENDIF}
end;

function SectionIndex(const Path: string): Integer;
var I: Integer;
begin
  Result := -1;
  for I := Low(Names) to High(Names) do
    if SameText(ExtractFileName(Path), Names[I]) then Exit(I);
end;

function UnifiedSettings(const LegacyPath: string): Boolean;
begin
  Result := (Root <> '') and (SectionIndex(LegacyPath) >= 0) and
    SameFileName(IncludeTrailingPathDelimiter(ExpandFileName(ExtractFileDir(LegacyPath))), Root);
end;

function LoadDocument(const Directory: string): TJSONObject;
var S: THandleStream; D: TJSONData; {$IFDEF LETSASSIST_POSIX_SETTINGS}FD: LongInt;{$ENDIF}
begin
  {$IFDEF LETSASSIST_POSIX_SETTINGS}
  FD := fpOpen(Directory + 'settings.json', O_RDONLY or O_NONBLOCK or StoreNoFollow or StoreCloseOnExec);
  if (FD < 0) and (fpGetErrNo <> ESysENOENT) then RaiseLastOSError;
  if FD < 0 then
  {$ELSE}
  if not FileExists(Directory + 'settings.json') then
  {$ENDIF}
  begin
    Result := TJSONObject.Create;
    Result.Add('schemaVersion', 1);
    Exit;
  end;
  {$IFDEF LETSASSIST_POSIX_SETTINGS}
  try CheckStoreFD(FD, False, False); except fpClose(FD); raise; end;
  S := THandleStream.Create(FD);
  {$ELSE}
  S := TFileStream.Create(Directory + 'settings.json', fmOpenRead or fmShareDenyWrite);
  {$ENDIF}
  try
    if S.Size > 1024 * 1024 then raise EInOutError.Create('Settings file exceeds the size limit');
    D := GetJSON(S);
  finally S.Free; {$IFDEF LETSASSIST_POSIX_SETTINGS}fpClose(FD);{$ENDIF} end;
  if not (D is TJSONObject) then
  begin D.Free; raise EInOutError.Create('Settings must be a JSON object'); end;
  Result := TJSONObject(D);
  if Result.Get('schemaVersion', 0) <> 1 then
  begin Result.Free; raise EInOutError.Create('Unsupported settings schema'); end;
end;

procedure Commit(const Directory: string; D: TJSONObject);
var Temp: string; ID: TGUID; S: THandleStream; Data: UTF8String;
  {$IFDEF LETSASSIST_POSIX_SETTINGS}FD: LongInt;{$ENDIF}
begin
  if not ForceDirectories(Directory) then raise EInOutError.Create('Cannot create settings directory');
  CreateGUID(ID); Temp := Directory + 'settings.json.' + GUIDToString(ID) + '.tmp';
  try
    Data := D.FormatJSON;
    if Length(Data) > 1024 * 1024 then raise EInOutError.Create('Settings file exceeds the size limit');
    {$IFDEF LETSASSIST_POSIX_SETTINGS}
    FD := fpOpen(Temp, O_WRONLY or O_CREAT or O_EXCL or StoreNoFollow or StoreCloseOnExec, &600);
    if FD < 0 then RaiseLastOSError;
    try CheckStoreFD(FD, False, True); except fpClose(FD); raise; end;
    S := THandleStream.Create(FD);
    {$ELSE}
    S := TFileStream.Create(Temp, fmCreate);
    {$ENDIF}
    try
      if Length(Data) > 0 then S.WriteBuffer(Data[1], Length(Data));
      {$IFDEF WINDOWS}if not FlushFileBuffers(S.Handle) then RaiseLastOSError;{$ENDIF}
      {$IFDEF LETSASSIST_POSIX_SETTINGS}if fpFsync(S.Handle) <> 0 then RaiseLastOSError;{$ENDIF}
    finally S.Free; {$IFDEF LETSASSIST_POSIX_SETTINGS}fpClose(FD);{$ENDIF} end;
    {$IFDEF WINDOWS}
    if not MoveFileExW(PWideChar(UTF8Decode(Temp)),
      PWideChar(UTF8Decode(Directory + 'settings.json')),
      MOVEFILE_REPLACE_EXISTING or $00000008) then RaiseLastOSError;
    {$ELSE}
    if not RenameFile(Temp, Directory + 'settings.json') then RaiseLastOSError;
    {$IFDEF LETSASSIST_POSIX_SETTINGS}
    FD := fpOpen(ExcludeTrailingPathDelimiter(Directory), O_RDONLY or StoreNoFollow or StoreCloseOnExec);
    if FD < 0 then RaiseLastOSError;
    try if fpFsync(FD) <> 0 then RaiseLastOSError; finally fpClose(FD); end;
    {$ENDIF}
    {$ENDIF}
  finally if FileExists(Temp) then SysUtils.DeleteFile(Temp); end;
end;

function EncodeSection(Index: Integer; Lines: TStrings): TJSONData;
var Keys: TStringList; O: TJSONObject; A: TJSONArray; I: Integer;
begin
  if (Index = 5) or (Index = 11) then
  begin
    A := TJSONArray.Create;
    for I := 0 to Lines.Count - 1 do A.Add(Lines[I]);
    Exit(A);
  end;
  Keys := TStringList.Create;
  O := TJSONObject.Create;
  try
    Keys.Delimiter := '|'; Keys.StrictDelimiter := True; Keys.DelimitedText := Fields[Index];
    if Lines.Count > Keys.Count then raise EInOutError.Create('Unsupported legacy settings format');
    for I := 0 to Lines.Count - 1 do
      if (Index=10) and (Keys[I]='manualProfiles') then O.Add(Keys[I],GetJSON(Lines[I]))
      else O.Add(Keys[I], Lines[I]);
    Result := O; O := nil;
  finally O.Free; Keys.Free; end;
end;

procedure DecodeSection(Index: Integer; D: TJSONData; Lines: TStrings);
var Keys: TStringList; I: Integer; V: TJSONData;
begin
  Lines.Clear;
  if D = nil then Exit;
  if (Index = 5) or (Index = 11) then
  begin
    if not (D is TJSONArray) then raise EInOutError.Create('Invalid recent targets settings');
    for I := 0 to D.Count - 1 do
    begin
      if D.Items[I].JSONType <> jtString then raise EInOutError.Create('Invalid target value');
      Lines.Add(D.Items[I].AsString);
    end;
    Exit;
  end;
  if not (D is TJSONObject) then raise EInOutError.Create('Invalid settings section');
  Keys := TStringList.Create;
  try
    Keys.Delimiter := '|'; Keys.StrictDelimiter := True; Keys.DelimitedText := Fields[Index];
    for I := 0 to Keys.Count - 1 do
    begin
      V := TJSONObject(D).Find(Keys[I]);
      if V = nil then Break;
      if (Index=10) and (Keys[I]='manualProfiles') then begin
        if not(V is TJSONObject) then raise EInOutError.Create('Invalid manual proxy profiles');
        Lines.Add(V.AsJSON);Continue;
      end;
      if V.JSONType <> jtString then raise EInOutError.Create('Invalid settings value');
      Lines.Add(V.AsString);
    end;
  finally Keys.Free; end;
end;

procedure EnableUnifiedSettings(const Directory: string);
var D: TJSONObject; L: TStringList; I: Integer; Dir, Backup, Path: string;
  Changed: Boolean; S: TFileStream; StoreFD: LongInt;
begin
  EnterCriticalSection(Lock);
  StoreFD := -1;
  try
    Dir := IncludeTrailingPathDelimiter(ExpandFileName(Directory));
    StoreFD := AcquireStore(Dir);
    D := LoadDocument(Dir);
    L := TStringList.Create;
    try
      Changed := not FileExists(Dir + 'settings.json');
      if D.Find('rendezvous')<>nil then begin D.Delete('rendezvous');Changed:=True;end;
      for I := Low(Names) to High(Names) do
        if (D.Find(Sections[I]) = nil) and FileExists(Dir + Names[I]) then
        begin
          S := TFileStream.Create(Dir + Names[I], fmOpenRead or fmShareDenyWrite);
          try
            if S.Size > 65536 then raise EInOutError.Create('Legacy settings exceed the size limit');
            L.LoadFromStream(S);
          finally S.Free; end;
          D.Add(Sections[I], EncodeSection(I, L)); Changed := True;
        end;
      if Changed then Commit(Dir, D);
      { Commit every section before moving any original. Restarting after an
        interrupted migration always prefers the committed JSON. Backups are
        local and retain the original protected bytes for a manual rollback. }
      Backup := Dir + 'settings-migration-backup' + DirectorySeparator;
      for I := Low(Names) to High(Names) do
      begin
        Path := Dir + Names[I];
        if not FileExists(Path) then Continue;
        if not ForceDirectories(Backup) then raise EInOutError.Create('Cannot back up legacy settings');
        if FileExists(Backup + Names[I] + '.bak') then
          raise EInOutError.Create('Legacy settings reappeared after migration; backup retained');
        if not RenameFile(Path, Backup + Names[I] + '.bak') then RaiseLastOSError;
      end;
      Root := Dir;
    finally L.Free; D.Free; end;
  finally ReleaseStore(StoreFD); LeaveCriticalSection(Lock); end;
end;

function SettingsExist(const LegacyPath: string): Boolean;
var D: TJSONObject; StoreFD: LongInt;
begin
  if not UnifiedSettings(LegacyPath) then Exit(FileExists(LegacyPath));
  EnterCriticalSection(Lock);
  StoreFD := -1;
  try
    StoreFD := AcquireStore(Root);
    D := LoadDocument(Root);
    try Result := D.Find(Sections[SectionIndex(LegacyPath)]) <> nil;
    finally D.Free; end;
  finally ReleaseStore(StoreFD); LeaveCriticalSection(Lock); end;
end;

procedure ReadSettings(const LegacyPath: string; Lines: TStrings);
var D: TJSONObject; StoreFD: LongInt;
begin
  if not UnifiedSettings(LegacyPath) then begin Lines.LoadFromFile(LegacyPath); Exit; end;
  EnterCriticalSection(Lock);
  StoreFD := -1;
  try
    StoreFD := AcquireStore(Root);
    D := LoadDocument(Root);
    try DecodeSection(SectionIndex(LegacyPath), D.Find(Sections[SectionIndex(LegacyPath)]), Lines);
    finally D.Free; end;
  finally ReleaseStore(StoreFD); LeaveCriticalSection(Lock); end;
end;

procedure WriteSettings(const LegacyPath: string; Lines: TStrings; CreateOnly: Boolean);
var D: TJSONObject; Index: Integer; Value: TJSONData; StoreFD: LongInt;
begin
  if not UnifiedSettings(LegacyPath) then
  begin
    if CreateOnly and FileExists(LegacyPath) then raise EInOutError.Create('Settings already exist');
    Lines.SaveToFile(LegacyPath); Exit;
  end;
  EnterCriticalSection(Lock);
  StoreFD := -1;
  try
    StoreFD := AcquireStore(Root);
    D := LoadDocument(Root);
    try
      Index := SectionIndex(LegacyPath);
      if CreateOnly and (D.Find(Sections[Index]) <> nil) then
        raise EInOutError.Create('Settings already exist');
      Value := EncodeSection(Index, Lines);
      D.Delete(Sections[Index]); D.Add(Sections[Index], Value);
      Commit(Root, D);
    finally D.Free; end;
  finally ReleaseStore(StoreFD); LeaveCriticalSection(Lock); end;
end;

initialization
  InitCriticalSection(Lock);
finalization
  DoneCriticalSection(Lock);
end.
