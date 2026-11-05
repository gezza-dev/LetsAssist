program LinuxProcessMetricsTests;
{$mode objfpc}{$H+}
uses cthreads,SysUtils,LinuxProcessMetrics,LetsAssistProcessMetrics;
var A,B:TProcessResourceSnapshot;Stats:TProcessResourceStatistics;UntilTick,N:QWord;
begin
 try
  if not CaptureLinuxProcessResourceSnapshot(A) then raise Exception.Create('Initial process counters unavailable');
  UntilTick:=GetTickCount64+150;N:=0;
  repeat Inc(N);until GetTickCount64>=UntilTick;
  if not CaptureLinuxProcessResourceSnapshot(B) or not CalculateProcessResourceStatistics(A,B,Stats) then
    raise Exception.Create('Process clocks/CPU units incompatible');
  if (N=0) or (Stats.CpuPercentTenths=0) or (Stats.CpuPercentTenths>1000) or
    (B.ProcessorCount=0) or (B.WorkingSetBytes=0) or (B.PrivateBytes=0) then
    raise Exception.Create('Missing or invalid measured process resources');
  WriteLn('PASS Linux process metrics: monotonic CPU time, whole-machine CPU normalization, actual resident/private memory');
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
