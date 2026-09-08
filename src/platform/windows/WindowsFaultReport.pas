unit WindowsFaultReport;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistLog;

{ Records a fault that ends the process without any Pascal code seeing it.

  Three layers already report faults, and the assisted peer has now died three
  times past all of them: Application.OnException covers the main thread's
  message loop, the MsQuic callbacks guard themselves, and ExceptProc and
  ErrorProc catch what escapes a thread or a runtime check. None of them saw
  it, so it is not a Pascal exception and not a runtime error.

  What is left is a structured exception that no handler claimed - an access
  violation inside a library during teardown, for instance. Windows offers
  exactly one place to observe that before the process ends, and this is it.

  The single most useful thing it can report is which module the fault address
  belongs to. Our own code, msquic.dll, a Media Foundation transform and a
  display driver are four very different investigations, and the address alone
  does not distinguish them.

  Nothing is handled here. The filter writes what it knows and returns
  EXCEPTION_CONTINUE_SEARCH, so the process ends exactly as it would have. }
procedure InstallWindowsFaultReport(ALogger: ILogger);

{ The address, and the module it falls inside if it falls inside one. }
function DescribeFaultLocation(AAddress: Pointer): string;
function DescribeExceptionCode(ACode: Cardinal): string;

{ True when another copy of this application is already running for this
  logged-on user.

  Two copies is never right: they fight over the listening port, and a stale
  one keeps its own "remote control active" strip on screen, which is
  indistinguishable from the live one failing to take it down. That confusion
  has already cost a test round, so it is reported at startup rather than
  worked out afterwards from what is on screen. }
function AnotherInstanceIsRunning: Boolean;

implementation

uses
  SysUtils,
  Windows;

const
  EXCEPTION_CONTINUE_SEARCH = 0;
  GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT = 2;
  GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS = 4;

type
  PExceptionPointers = PEXCEPTION_POINTERS;
  TTopLevelExceptionFilter = function(AInfo: PExceptionPointers): LONG; stdcall;

function SetUnhandledExceptionFilter(AFilter: TTopLevelExceptionFilter):
  TTopLevelExceptionFilter; stdcall; external 'kernel32'
  name 'SetUnhandledExceptionFilter';

function GetModuleHandleExW(AFlags: DWORD; AModuleName: LPCWSTR;
  out AModule: HMODULE): BOOL; stdcall; external 'kernel32'
  name 'GetModuleHandleExW';

function CreateMutexW(AAttributes: Pointer; AInitialOwner: BOOL;
  AName: LPCWSTR): HANDLE; stdcall; external 'kernel32' name 'CreateMutexW';

var
  InstanceMutex: HANDLE = 0;
  FaultLogger: ILogger = nil;
  PreviousFilter: TTopLevelExceptionFilter = nil;
  FilterInstalled: Boolean = False;

function DescribeExceptionCode(ACode: Cardinal): string;
begin
  { Named where a name exists, because the number alone sends the reader to a
    search engine at the one moment the log is being read in a hurry. }
  case ACode of
    $C0000005: Result := 'access violation';
    $C000001D: Result := 'illegal instruction';
    $C0000025: Result := 'noncontinuable exception';
    $C000008C: Result := 'array bounds exceeded';
    $C0000090: Result := 'float invalid operation';
    $C0000094: Result := 'integer divide by zero';
    $C0000096: Result := 'privileged instruction';
    $C00000FD: Result := 'stack overflow';
    $C0000374: Result := 'heap corruption';
    $C0000409: Result := 'stack buffer overrun';
    $C0000420: Result := 'assertion failure';
    $E06D7363: Result := 'C++ exception';
  else
    Result := 'unnamed';
  end;
  Result := Result + ' (0x' + HexStr(ACode, 8) + ')';
end;

function DescribeFaultLocation(AAddress: Pointer): string;
var
  Buffer: array[0..MAX_PATH] of WideChar;
  Module: HMODULE;
begin
  Result := '0x' + HexStr(PtrUInt(AAddress), 16);
  Module := 0;
  if not GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS or
    GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, LPCWSTR(AAddress),
    Module) then
    Exit;
  if Module = 0 then
    Exit;
  FillChar(Buffer, SizeOf(Buffer), 0);
  if GetModuleFileNameW(Module, @Buffer[0], Length(Buffer)) = 0 then
    Exit;
  Result := Result + ' in ' + UTF8Encode(WideString(Buffer)) +
    ' +0x' + HexStr(PtrUInt(AAddress) - PtrUInt(Module), 16);
end;

function FaultFilter(AInfo: PExceptionPointers): LONG; stdcall;
var
  Target: ILogger;
  I: Cardinal;
begin
  Result := EXCEPTION_CONTINUE_SEARCH;
  Target := FaultLogger;
  try
    if Assigned(Target) and Assigned(AInfo) and
      Assigned(AInfo^.ExceptionRecord) then
    begin
      Target.Log(llError, 'Unhandled Windows exception: ' +
        DescribeExceptionCode(AInfo^.ExceptionRecord^.ExceptionCode) +
        ' at ' + DescribeFaultLocation(
          AInfo^.ExceptionRecord^.ExceptionAddress) +
        '; thread ' + IntToStr(GetCurrentThreadId) +
        ', flags 0x' + HexStr(AInfo^.ExceptionRecord^.ExceptionFlags, 8) +
        '; the process is ending');
      { Record raw exception arguments, never dereference addresses supplied
        by a damaged process. The module-relative offset survives ASLR. }
      if AInfo^.ExceptionRecord^.NumberParameters > 0 then
        for I := 0 to AInfo^.ExceptionRecord^.NumberParameters - 1 do
        begin
          if I > High(AInfo^.ExceptionRecord^.ExceptionInformation) then Break;
          Target.Log(llError, 'Windows exception parameter ' + IntToStr(I) +
            ': 0x' + HexStr(AInfo^.ExceptionRecord^.ExceptionInformation[I], 16));
        end;
    end;
  except
    { The process is already lost. Nothing raised here may make it worse. }
  end;
  if Assigned(PreviousFilter) then
    Result := PreviousFilter(AInfo);
end;

function AnotherInstanceIsRunning: Boolean;
const
  { Local to the logon session: two users each running their own copy is
    normal, two copies for one user is not. }
  INSTANCE_MUTEX_NAME = 'Local\LetsAssist-single-instance';
begin
  Result := False;
  if InstanceMutex <> 0 then
    Exit;
  InstanceMutex := CreateMutexW(nil, False,
    PWideChar(WideString(INSTANCE_MUTEX_NAME)));
  if InstanceMutex = 0 then
    Exit;
  Result := GetLastError = ERROR_ALREADY_EXISTS;
end;

procedure InstallWindowsFaultReport(ALogger: ILogger);
begin
  FaultLogger := ALogger;
  if not Assigned(ALogger) then
    Exit;
  if FilterInstalled then
    Exit;
  FilterInstalled := True;
  PreviousFilter := SetUnhandledExceptionFilter(@FaultFilter);
end;

end.
