unit LetsAssistProcessMetrics;

{$mode objfpc}{$H+}

interface

type
  TProcessResourceSnapshot = record
    TimestampMilliseconds: QWord;
    ProcessorTime100Nanoseconds: QWord;
    ProcessorCount: Cardinal;
    WorkingSetBytes: QWord;
    PrivateBytes: QWord;
  end;

  TProcessResourceStatistics = record
    IntervalMilliseconds: QWord;
    CpuPercentTenths: QWord;
    WorkingSetBytes: QWord;
    PrivateBytes: QWord;
  end;

function CalculateProcessResourceStatistics(const APrevious, ACurrent:
  TProcessResourceSnapshot; out AStatistics:
  TProcessResourceStatistics): Boolean;

implementation

function CalculateProcessResourceStatistics(const APrevious, ACurrent:
  TProcessResourceSnapshot; out AStatistics:
  TProcessResourceStatistics): Boolean;
var
  Denominator: QWord;
  ProcessorTimeDelta: QWord;
begin
  AStatistics := Default(TProcessResourceStatistics);
  Result := (ACurrent.TimestampMilliseconds >
    APrevious.TimestampMilliseconds) and
    (ACurrent.ProcessorTime100Nanoseconds >=
    APrevious.ProcessorTime100Nanoseconds) and
    (ACurrent.ProcessorCount > 0) and
    (ACurrent.ProcessorCount = APrevious.ProcessorCount);
  if not Result then
    Exit;
  AStatistics.IntervalMilliseconds := ACurrent.TimestampMilliseconds -
    APrevious.TimestampMilliseconds;
  Denominator := QWord(10) * QWord(ACurrent.ProcessorCount);
  if AStatistics.IntervalMilliseconds >
    High(QWord) div Denominator then
    Exit(False);
  Denominator := AStatistics.IntervalMilliseconds * Denominator;
  ProcessorTimeDelta := ACurrent.ProcessorTime100Nanoseconds -
    APrevious.ProcessorTime100Nanoseconds;
  AStatistics.CpuPercentTenths := ProcessorTimeDelta div Denominator;
  if AStatistics.CpuPercentTenths > 1000 then
    AStatistics.CpuPercentTenths := 1000;
  AStatistics.WorkingSetBytes := ACurrent.WorkingSetBytes;
  AStatistics.PrivateBytes := ACurrent.PrivateBytes;
end;

end.
