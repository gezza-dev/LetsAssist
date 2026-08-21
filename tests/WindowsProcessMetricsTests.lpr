program WindowsProcessMetricsTests;

{$mode objfpc}{$H+}

uses
  LetsAssistProcessMetrics,
  SysUtils,
  WindowsProcessMetrics;

var
  Current: TProcessResourceSnapshot;
  Previous: TProcessResourceSnapshot;
  Statistics: TProcessResourceStatistics;
begin
  try
    if not CaptureCurrentProcessResourceSnapshot(Previous) then
      raise Exception.Create('Initial Windows process resource capture failed');
    Sleep(50);
    if not CaptureCurrentProcessResourceSnapshot(Current) then
      raise Exception.Create('Second Windows process resource capture failed');
    if (Previous.ProcessorCount = 0) or (Current.WorkingSetBytes = 0) or
      (Current.PrivateBytes = 0) then
      raise Exception.Create('Windows process resource snapshot is empty');
    if not CalculateProcessResourceStatistics(Previous, Current,
      Statistics) then
      raise Exception.Create('Windows process resource sample is invalid');
    WriteLn('LetsAssist Windows process resource metrics: OK (CPU ',
      Statistics.CpuPercentTenths div 10, '.',
      Statistics.CpuPercentTenths mod 10, '%, working set ',
      Statistics.WorkingSetBytes div 1024, ' KiB, private ',
      Statistics.PrivateBytes div 1024, ' KiB)');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
