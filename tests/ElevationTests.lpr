program ElevationTests;
{$mode objfpc}{$H+}
uses Windows, SysUtils, Classes, WindowsElevation, LetsAssistSettingsStore;

procedure Check(Condition: Boolean; const Message: string);
begin if not Condition then raise Exception.Create(Message); end;

function Nonce: string;
var ID: TGUID;
begin
  CreateGUID(ID);
  Result := StringReplace(StringReplace(StringReplace(GUIDToString(ID), '{', '', []), '}', '', []), '-', '', [rfReplaceAll]);
end;

function Marker(const ID: string): string;
begin Result := IncludeTrailingPathDelimiter(GetTempDir) + 'LetsAssist-elevation-' + ID + '.marker'; end;

function Launch(const Arguments: string): THandle;
var Info: TStartupInfoW; Process: TProcessInformation; Command: UnicodeString;
begin
  FillChar(Info, SizeOf(Info), 0); Info.cb := SizeOf(Info);
  Command := UTF8Decode('"' + ParamStr(0) + '" ' + Arguments);
  if not CreateProcessW(nil, PWideChar(Command), nil, nil, False,
    $08000000 { CREATE_NO_WINDOW }, nil, nil, Info, Process) then RaiseLastOSError;
  CloseHandle(Process.hThread); Result := Process.hProcess;
end;

procedure MakeEvents(const ID: string; out Ready, Cancel: THandle);
begin
  Ready := CreateEventW(nil, True, False, PWideChar(UTF8Decode('Local\LetsAssist.Elevation.' + ID + '.ready')));
  Cancel := CreateEventW(nil, True, False, PWideChar(UTF8Decode('Local\LetsAssist.Elevation.' + ID + '.cancel')));
  Check((Ready <> 0) and (Cancel <> 0), 'Cannot create fixture events');
end;

procedure ParentFixture(const ID: string; CancelRestart: Boolean);
var Ready, Cancel, Child: THandle; Code: DWORD;
begin
  MakeEvents(ID, Ready, Cancel);
  Child := Launch('--elevation-restart ' + IntToStr(GetCurrentProcessId) + ' ' + ID);
  try
    Check(WaitForSingleObject(Ready, 10000) = WAIT_OBJECT_0, 'Child did not validate parent and signal readiness');
    Check(WaitForSingleObject(Child, 0) = WAIT_TIMEOUT, 'Child exited before parent');
    Check(not FileExists(Marker(ID)), 'Child initialized while parent was alive');
    if CancelRestart then
    begin
      SetEvent(Cancel);
      Check(WaitForSingleObject(Child, 10000) = WAIT_OBJECT_0, 'Cancelled child remained running');
      GetExitCodeProcess(Child, Code);
      Check(Code = ELEVATION_STARTUP_FAILED, 'Cancelled child started the application');
      Check(not FileExists(Marker(ID)), 'Cancelled child wrote startup marker');
    end;
  finally CloseHandle(Child); CloseHandle(Ready); CloseHandle(Cancel); end;
end;

procedure TestPreference;
var Directory: string; Lines: TStringList; Rejected: Boolean;
begin
  Directory := IncludeTrailingPathDelimiter(GetTempDir) + 'LetsAssist-admin-' + Nonce + DirectorySeparator;
  EnableUnifiedSettings(Directory);
  Check(not LoadAlwaysAdministrator(Directory), 'Administrator startup must default to off');
  SaveAlwaysAdministrator(Directory, True);
  EnableUnifiedSettings(Directory);
  Check(LoadAlwaysAdministrator(Directory), 'Administrator preference lost after settings reload');
  Check(not FileExists(Directory + 'administrator-v1.txt'), 'Administrator preference created a TXT file');
  SaveAlwaysAdministrator(Directory, False);
  Check(not LoadAlwaysAdministrator(Directory), 'Disabling administrator startup was not saved');
  Lines := TStringList.Create;
  try
    Lines.Add('invalid'); WriteSettings(Directory + 'administrator-v1.txt', Lines);
    Rejected := False;
    try LoadAlwaysAdministrator(Directory); except on E: EConvertError do Rejected := True; end;
    Check(Rejected, 'Malformed administrator preference was accepted');
  finally Lines.Free; end;
  SysUtils.DeleteFile(Directory + 'settings.json'); RemoveDir(ExcludeTrailingPathDelimiter(Directory));
end;

var ID: string; Child: THandle; Code: DWORD; Deadline: QWord; Lines: TStringList;
begin
  if ParamStr(1) = '--elevation-restart' then
  begin
    Code := PrepareElevatedStartup;
    if Code = 0 then
    begin
      Lines := TStringList.Create;
      try Lines.Text := 'started after parent exit'; Lines.SaveToFile(Marker(ParamStr(3)));
      finally Lines.Free; end;
    end;
    Halt(Code);
  end;
  try
    if ParamStr(1) = '--parent-exit' then
    begin ParentFixture(ParamStr(2), False); Halt(0); end;
    TestPreference;
    Check(SameProcessUser(GetCurrentProcess, GetCurrentProcess), 'Same-account token comparison failed');
    ID := Nonce;
    ParentFixture(ID, True);
    Child := Launch('--elevation-restart 0 bad-nonce');
    try
      Check(WaitForSingleObject(Child, 10000) = WAIT_OBJECT_0, 'Invalid child did not exit');
      GetExitCodeProcess(Child, Code);
      Check(Code = ELEVATION_STARTUP_FAILED, 'Invalid startup arguments accepted');
    finally CloseHandle(Child); end;
    ID := Nonce;
    Child := Launch('--parent-exit ' + ID);
    try
      Check(WaitForSingleObject(Child, 10000) = WAIT_OBJECT_0, 'Parent fixture did not exit');
      GetExitCodeProcess(Child, Code); Check(Code = 0, 'Parent fixture failed');
      Deadline := GetTickCount64 + 10000;
      while not FileExists(Marker(ID)) and (GetTickCount64 < Deadline) do Sleep(10);
      Check(FileExists(Marker(ID)), 'Child did not start after parent exit');
      SysUtils.DeleteFile(Marker(ID));
    finally CloseHandle(Child); end;
    WriteLn('Administrator preference: default off, JSON persistence, reload, disable, invalid value: OK');
    WriteLn('Elevation handoff: same account, no startup before parent exit, cancellation, invalid arguments, orderly restart: OK (no UAC invoked)');
  except on E: Exception do begin WriteLn(StdErr, E.Message); Halt(1); end; end;
end.
