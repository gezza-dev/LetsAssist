unit WindowsElevation;
{$mode objfpc}{$H+}
interface
uses Windows, SysUtils;

const ELEVATION_OTHER_USER = 83;
  ELEVATION_STARTUP_FAILED = 84;
  ELEVATION_WAIT_TIMEOUT = 85;
type
  TElevationRestart = class
  private
    FReady, FCancel, FProcess: THandle;
    FAccepted: Boolean;
  public
    destructor Destroy; override;
    function Request(Owner: HWND; out ErrorText: string): Boolean;
    procedure Accept;
  end;

function ProcessIsElevated: Boolean;
function SameProcessUser(A, B: THandle): Boolean;
{ Invoked before creating forms, loading identity or opening transports. }
function PrepareElevatedStartup: Integer;
function LoadAlwaysAdministrator(const Directory: string): Boolean;
procedure SaveAlwaysAdministrator(const Directory: string; Enabled: Boolean);

implementation
uses ShellApi, Classes, LetsAssistSettingsStore;

function LoadAlwaysAdministrator(const Directory: string): Boolean;
var Lines: TStringList; Path: string;
begin
  Result := False;
  Path := IncludeTrailingPathDelimiter(Directory) + 'administrator-v1.txt';
  if not SettingsExist(Path) then Exit;
  Lines := TStringList.Create;
  try
    ReadSettings(Path, Lines);
    if Lines.Count = 0 then Exit;
    if (Lines.Count <> 1) or not TryStrToBool(Lines[0], Result) then
      raise EConvertError.Create('Invalid administrator startup preference');
  finally Lines.Free; end;
end;

procedure SaveAlwaysAdministrator(const Directory: string; Enabled: Boolean);
var Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.Add(BoolToStr(Enabled, True));
    WriteSettings(IncludeTrailingPathDelimiter(Directory) + 'administrator-v1.txt', Lines);
  finally Lines.Free; end;
end;

function ProcessIsElevated: Boolean;
var Token: THandle; Value: TTokenElevation; Size: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then RaiseLastOSError;
  try
    if not GetTokenInformation(Token, TokenElevation, @Value, SizeOf(Value), Size) then RaiseLastOSError;
    Result := Value.TokenIsElevated <> 0;
  finally CloseHandle(Token); end;
end;

function UserToken(Process: THandle): TBytes;
var Token: THandle; Size: DWORD;
begin
  Result := nil;
  if not OpenProcessToken(Process, TOKEN_QUERY, Token) then RaiseLastOSError;
  try
    Size := 0;
    GetTokenInformation(Token, TokenUser, nil, 0, Size);
    if (Size = 0) or (Size > 65536) then raise Exception.Create('Cannot read the Windows account');
    SetLength(Result, Size);
    if not GetTokenInformation(Token, TokenUser, @Result[0], Size, Size) then RaiseLastOSError;
  finally CloseHandle(Token); end;
end;

function SameProcessUser(A, B: THandle): Boolean;
var UA, UB: TBytes;
begin
  UA := UserToken(A); UB := UserToken(B);
  Result := EqualSid(PTOKENUSER(@UA[0])^.User.Sid, PTOKENUSER(@UB[0])^.User.Sid);
end;

function ProcessImage(Process: THandle): UnicodeString;
var Size: DWORD;
begin
  Size := 32768; SetLength(Result, Size);
  if not QueryFullProcessImageNameW(Process, 0, PWideChar(Result), @Size) then RaiseLastOSError;
  SetLength(Result, Size);
end;

function ValidNonce(const Value: string): Boolean;
var C: Char;
begin
  Result := Length(Value) = 32;
  if not Result then Exit;
  for C in Value do if not (C in ['0'..'9', 'A'..'F']) then Exit(False);
end;

function EventName(const Nonce, Kind: string): UnicodeString;
begin Result := UTF8Decode('Local\LetsAssist.Elevation.' + Nonce + '.' + Kind); end;

function PrepareElevatedStartup: Integer;
var PID: QWord; Parent, Ready, Cancel: THandle;
  Handles: array[0..1] of THandle; Nonce: string; Status: DWORD;
begin
  Result := 0;
  if (ParamCount = 0) or (ParamStr(1) <> '--elevation-restart') then Exit;
  Result := ELEVATION_STARTUP_FAILED;
  Parent := 0; Ready := 0; Cancel := 0;
  try
    try
      if (ParamCount <> 3) or not TryStrToQWord(ParamStr(2), PID) or
        (PID = 0) or (PID > High(DWORD)) or (PID = GetCurrentProcessId) then Exit;
      Nonce := ParamStr(3);
      if not ValidNonce(Nonce) then Exit;
      {$IFNDEF LETSASSIST_ELEVATION_TEST}
      if not ProcessIsElevated then Exit;
      {$ENDIF}
      Parent := OpenProcess(SYNCHRONIZE or $1000 { QUERY_LIMITED_INFORMATION }, False, DWORD(PID));
      if Parent = 0 then Exit;
      if not SameProcessUser(Parent, GetCurrentProcess) then Exit(ELEVATION_OTHER_USER);
      if ProcessImage(Parent) <> ProcessImage(GetCurrentProcess) then Exit;
      Ready := OpenEventW(EVENT_MODIFY_STATE, False, PWideChar(EventName(Nonce, 'ready')));
      Cancel := OpenEventW(SYNCHRONIZE, False, PWideChar(EventName(Nonce, 'cancel')));
      if (Ready = 0) or (Cancel = 0) then Exit;
      if not SetEvent(Ready) then Exit;
      { The old process must have exited, not merely hidden its main window. }
      Handles[0] := Cancel; Handles[1] := Parent;
      Status := WaitForMultipleObjects(2, @Handles[0], False, 120000);
      if Status = WAIT_OBJECT_0 + 1 then Result := 0
      else if Status = WAIT_TIMEOUT then Result := ELEVATION_WAIT_TIMEOUT;
    except Result := ELEVATION_STARTUP_FAILED; end;
  finally
    if Cancel <> 0 then CloseHandle(Cancel);
    if Ready <> 0 then CloseHandle(Ready);
    if Parent <> 0 then CloseHandle(Parent);
  end;
end;

destructor TElevationRestart.Destroy;
begin
  if (FCancel <> 0) and not FAccepted then SetEvent(FCancel);
  if FCancel <> 0 then CloseHandle(FCancel);
  if FReady <> 0 then CloseHandle(FReady);
  if FProcess <> 0 then CloseHandle(FProcess);
  inherited Destroy;
end;

procedure TElevationRestart.Accept;
begin FAccepted := True; end;

function TElevationRestart.Request(Owner: HWND; out ErrorText: string): Boolean;
var Info: TShellExecuteInfoW; ID: TGUID; Nonce: string;
  Exe, Directory, Arguments: UnicodeString;
  Handles: array[0..1] of THandle; Status, Code: DWORD;
begin
  Result := False; ErrorText := '';
  if FProcess <> 0 then raise Exception.Create('An administrator restart is already pending');
  CreateGUID(ID);
  Nonce := StringReplace(StringReplace(StringReplace(GUIDToString(ID), '{', '', []), '}', '', []), '-', '', [rfReplaceAll]);
  FReady := CreateEventW(nil, True, False, PWideChar(EventName(Nonce, 'ready')));
  if (FReady = 0) or (GetLastError = ERROR_ALREADY_EXISTS) then RaiseLastOSError;
  FCancel := CreateEventW(nil, True, False, PWideChar(EventName(Nonce, 'cancel')));
  if (FCancel = 0) or (GetLastError = ERROR_ALREADY_EXISTS) then RaiseLastOSError;
  Exe := ProcessImage(GetCurrentProcess);
  Directory := ExtractFilePath(Exe);
  Arguments := UTF8Decode('--elevation-restart ' + IntToStr(GetCurrentProcessId) + ' ' + Nonce);
  FillChar(Info, SizeOf(Info), 0);
  Info.cbSize := SizeOf(Info); Info.fMask := SEE_MASK_NOCLOSEPROCESS or SEE_MASK_FLAG_NO_UI;
  Info.Wnd := Owner; Info.lpVerb := 'runas'; Info.lpFile := PWideChar(Exe);
  Info.lpParameters := PWideChar(Arguments); Info.lpDirectory := PWideChar(Directory);
  Info.nShow := SW_SHOWNORMAL;
  if not ShellExecuteExW(@Info) then
  begin
    Code := GetLastError;
    if Code <> ERROR_CANCELLED then ErrorText := 'Could not request administrator privileges: ' + SysErrorMessage(Code);
    Exit;
  end;
  FProcess := Info.hProcess;
  if FProcess = 0 then
  begin ErrorText := 'Windows did not return the new process handle.'; Exit; end;
  Handles[0] := FProcess; Handles[1] := FReady;
  Status := WaitForMultipleObjects(2, @Handles[0], False, 10000);
  if Status = WAIT_OBJECT_0 + 1 then Exit(True);
  Code := 0; GetExitCodeProcess(FProcess, Code);
  if Code = ELEVATION_OTHER_USER then
    ErrorText := 'Restart using the same Windows account. Another account cannot use this account''s protected LetsAssist identity and credentials.'
  else ErrorText := 'The administrator instance could not prepare the restart.';
end;
end.
