program ProcessMetricsTests;

{$mode objfpc}{$H+}

uses
  LetsAssistProcessMetrics,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TestNormalizedCpuAndMemory;
var
  Current: TProcessResourceSnapshot;
  Previous: TProcessResourceSnapshot;
  Statistics: TProcessResourceStatistics;
begin
  Previous := Default(TProcessResourceSnapshot);
  Previous.TimestampMilliseconds := 1000;
  Previous.ProcessorTime100Nanoseconds := 20000000;
  Previous.ProcessorCount := 4;
  Current := Previous;
  Current.TimestampMilliseconds := 6000;
  Current.ProcessorTime100Nanoseconds := 70000000;
  Current.WorkingSetBytes := 128 * 1024 * 1024;
  Current.PrivateBytes := 96 * 1024 * 1024;
  Check(CalculateProcessResourceStatistics(Previous, Current, Statistics),
    'Valid process resource sample was rejected');
  Check((Statistics.IntervalMilliseconds = 5000) and
    (Statistics.CpuPercentTenths = 250) and
    (Statistics.WorkingSetBytes = Current.WorkingSetBytes) and
    (Statistics.PrivateBytes = Current.PrivateBytes),
    'Process resource statistics are invalid');
end;

procedure TestInvalidSamples;
var
  Current: TProcessResourceSnapshot;
  Previous: TProcessResourceSnapshot;
  Statistics: TProcessResourceStatistics;
begin
  Previous := Default(TProcessResourceSnapshot);
  Previous.TimestampMilliseconds := 1000;
  Previous.ProcessorTime100Nanoseconds := 1000;
  Previous.ProcessorCount := 4;
  Current := Previous;
  Check(not CalculateProcessResourceStatistics(Previous, Current,
    Statistics), 'Empty process resource interval was accepted');
  Current.TimestampMilliseconds := 2000;
  Current.ProcessorCount := 0;
  Check(not CalculateProcessResourceStatistics(Previous, Current,
    Statistics), 'Zero processor count was accepted');
  Current.ProcessorCount := 2;
  Check(not CalculateProcessResourceStatistics(Previous, Current,
    Statistics), 'Changed processor count was accepted');
  Current.ProcessorCount := 4;
  Current.ProcessorTime100Nanoseconds := 999;
  Check(not CalculateProcessResourceStatistics(Previous, Current,
    Statistics), 'Regressing processor time was accepted');
end;

begin
  try
    TestNormalizedCpuAndMemory;
    TestInvalidSamples;
    WriteLn('LetsAssist process resource metric tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
