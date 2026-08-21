unit WindowsProcessMetrics;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistProcessMetrics;

function CaptureCurrentProcessResourceSnapshot(out ASnapshot:
  TProcessResourceSnapshot): Boolean;

implementation

uses
  Windows;

type
  TProcessMemoryCountersEx = record
    Cb: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: PtrUInt;
    WorkingSetSize: PtrUInt;
    QuotaPeakPagedPoolUsage: PtrUInt;
    QuotaPagedPoolUsage: PtrUInt;
    QuotaPeakNonPagedPoolUsage: PtrUInt;
    QuotaNonPagedPoolUsage: PtrUInt;
    PagefileUsage: PtrUInt;
    PeakPagefileUsage: PtrUInt;
    PrivateUsage: PtrUInt;
  end;

function GetProcessMemoryInfo(AProcess: THandle;
  var ACounters: TProcessMemoryCountersEx; ASize: DWORD): BOOL; stdcall;
  external 'psapi.dll' name 'GetProcessMemoryInfo';

function FileTimeToQWord(const AValue: TFileTime): QWord;
begin
  Result := QWord(AValue.dwLowDateTime) or
    (QWord(AValue.dwHighDateTime) shl 32);
end;

function CaptureCurrentProcessResourceSnapshot(out ASnapshot:
  TProcessResourceSnapshot): Boolean;
var
  CreationTime: TFileTime;
  ExitTime: TFileTime;
  KernelTime: TFileTime;
  MemoryCounters: TProcessMemoryCountersEx;
  ProcessHandle: THandle;
  SystemInfo: TSystemInfo;
  UserTime: TFileTime;
begin
  ASnapshot := Default(TProcessResourceSnapshot);
  CreationTime := Default(TFileTime);
  ExitTime := Default(TFileTime);
  KernelTime := Default(TFileTime);
  UserTime := Default(TFileTime);
  SystemInfo := Default(TSystemInfo);
  MemoryCounters := Default(TProcessMemoryCountersEx);
  MemoryCounters.Cb := SizeOf(MemoryCounters);
  ProcessHandle := GetCurrentProcess;
  Result := GetProcessTimes(ProcessHandle, CreationTime, ExitTime, KernelTime,
    UserTime) and GetProcessMemoryInfo(ProcessHandle, MemoryCounters,
    SizeOf(MemoryCounters));
  if not Result then
    Exit;
  GetSystemInfo(SystemInfo);
  if SystemInfo.dwNumberOfProcessors = 0 then
    Exit(False);
  ASnapshot.TimestampMilliseconds := GetTickCount64;
  ASnapshot.ProcessorTime100Nanoseconds := FileTimeToQWord(KernelTime) +
    FileTimeToQWord(UserTime);
  ASnapshot.ProcessorCount := SystemInfo.dwNumberOfProcessors;
  ASnapshot.WorkingSetBytes := MemoryCounters.WorkingSetSize;
  ASnapshot.PrivateBytes := MemoryCounters.PrivateUsage;
end;

end.
