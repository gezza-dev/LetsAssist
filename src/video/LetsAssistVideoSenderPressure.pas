unit LetsAssistVideoSenderPressure;

{$mode objfpc}{$H+}

interface

uses LetsAssistLatestFrameVideoEncoder, LetsAssistVideoEncodingPipeline;

type
  TSenderBitratePressureReason = (sbprClear, sbprTransient, sbprPersistent,
    sbprCpu, sbprReplacements, sbprRunningStall);
  TSenderBitratePressureState = record
    Generation, LastObservationTick, LastCompletedCount: QWord;
    ConsecutiveSamples: Cardinal;
    PreviousCostLevel: TVideoCongestionLevel;
    Reason: TSenderBitratePressureReason;
  end;

{ Filter completed-call cost for bitrate only. Raw pacing, transport pressure
  and backpressure drops retain their own immediate response. }
function ObserveSenderBitratePressure(var AState: TSenderBitratePressureState;
  const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick, AFramesReplacedSinceLastSample,
  ACpuPercentTenths: QWord): TVideoCongestionLevel;
function SenderBitratePressureReasonText(AReason: TSenderBitratePressureReason): string;

function EncoderPressureSampleFresh(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick: QWord): Boolean;
function LocalSenderCongestionLevel(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick, AFramesReplacedSinceLastSample,
  ACpuPercentTenths: QWord): TVideoCongestionLevel;

implementation

function SenderBitratePressureReasonText(AReason: TSenderBitratePressureReason): string;
begin
  case AReason of
    sbprClear: Result := 'clear';
    sbprTransient: Result := 'unconfirmed call cost';
    sbprPersistent: Result := 'repeated call cost';
    sbprCpu: Result := 'CPU';
    sbprReplacements: Result := 'new replacements';
    sbprRunningStall: Result := 'running call >= 2000 ms';
  end;
end;

function ObserveSenderBitratePressure(var AState: TSenderBitratePressureState;
  const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick, AFramesReplacedSinceLastSample,
  ACpuPercentTenths: QWord): TVideoCongestionLevel;
var
  Fresh: Boolean;
  CostLevel: TVideoCongestionLevel;
begin
  if (AState.Generation <> AStatistics.Generation) or
    (ANowTick < AState.LastObservationTick) or
    (ANowTick - AState.LastObservationTick > 7500) then
    AState := Default(TSenderBitratePressureState);
  Fresh := EncoderPressureSampleFresh(AStatistics, APreviouslyObservedFrames,
    ANowTick) and (AStatistics.CumulativeFramesEncoded > AState.LastCompletedCount);
  AState.Generation := AStatistics.Generation;
  AState.LastObservationTick := ANowTick;
  AState.LastCompletedCount := AStatistics.CumulativeFramesEncoded;
  AState.Reason := sbprClear;
  Result := vclClear;
  { Independent current signals are never excused as startup/rebuild cost. }
  if ACpuPercentTenths >= 950 then Result := vclSevere
  else if ACpuPercentTenths >= 850 then Result := vclElevated;
  if Result <> vclClear then AState.Reason := sbprCpu;
  if (AFramesReplacedSinceLastSample >= 10) or
    ((AFramesReplacedSinceLastSample >= 3) and (Result = vclClear)) then
  begin
    if AFramesReplacedSinceLastSample >= 10 then Result := vclSevere
    else Result := vclElevated;
    AState.Reason := sbprReplacements;
  end;
  if AStatistics.EncoderCallInProgress and
    (AStatistics.EncoderCallStartedTick > 0) and
    (ANowTick >= AStatistics.EncoderCallStartedTick) and
    (ANowTick - AStatistics.EncoderCallStartedTick >= 2000) then
  begin
    Result := vclSevere;
    AState.Reason := sbprRunningStall;
  end;
  if Result <> vclClear then
  begin
    AState.ConsecutiveSamples := 0;
    AState.PreviousCostLevel := vclClear;
    Exit;
  end;
  CostLevel := vclClear;
  if Fresh then
  begin
    if (AStatistics.LastEncoderCallMilliseconds >= 500) or
      (AStatistics.LastQueueAgeMilliseconds >= 500) then CostLevel := vclSevere
    else if (AStatistics.LastEncoderCallMilliseconds >= 200) or
      (AStatistics.LastQueueAgeMilliseconds >= 200) then CostLevel := vclElevated;
  end;
  if CostLevel = vclClear then
  begin
    AState.ConsecutiveSamples := 0;
    AState.PreviousCostLevel := vclClear;
    Exit;
  end;
  if AState.ConsecutiveSamples < 2 then Inc(AState.ConsecutiveSamples);
  AState.Reason := sbprTransient;
  if AState.ConsecutiveSamples >= 2 then
  begin
    { A single severe spike among merely elevated samples is not confirmed
      severe pressure. Keep the bitrate controller's existing hysteresis. }
    Result := CostLevel;
    if Ord(AState.PreviousCostLevel) < Ord(Result) then
      Result := AState.PreviousCostLevel;
    AState.Reason := sbprPersistent;
  end;
  AState.PreviousCostLevel := CostLevel;
end;

function EncoderPressureSampleFresh(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick: QWord): Boolean;
begin
  Result := (AStatistics.CumulativeFramesEncoded > APreviouslyObservedFrames) and
    (AStatistics.LastEncoderCompletionTick > 0) and
    (ANowTick >= AStatistics.LastEncoderCompletionTick) and
    (ANowTick - AStatistics.LastEncoderCompletionTick <= 5000);
end;

function LocalSenderCongestionLevel(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick, AFramesReplacedSinceLastSample,
  ACpuPercentTenths: QWord): TVideoCongestionLevel;
var
  CallMilliseconds, QueueMilliseconds, InFlightMilliseconds: QWord;
begin
  CallMilliseconds := 0;
  QueueMilliseconds := 0;
  if EncoderPressureSampleFresh(AStatistics, APreviouslyObservedFrames, ANowTick) then
  begin
    CallMilliseconds := AStatistics.LastEncoderCallMilliseconds;
    QueueMilliseconds := AStatistics.LastQueueAgeMilliseconds;
  end;
  { Lack of completed samples must not hide an encoder currently stuck in a
    call. CPU pressure and new replacements also remain independent signals. }
  InFlightMilliseconds := 0;
  if AStatistics.EncoderCallInProgress and
    (AStatistics.EncoderCallStartedTick > 0) and
    (ANowTick >= AStatistics.EncoderCallStartedTick) then
    InFlightMilliseconds := ANowTick - AStatistics.EncoderCallStartedTick;
  if (CallMilliseconds >= 500) or (QueueMilliseconds >= 500) or
    (InFlightMilliseconds >= 500) or (AFramesReplacedSinceLastSample >= 10) or
    (ACpuPercentTenths >= 950) then Result := vclSevere
  else if (CallMilliseconds >= 200) or (QueueMilliseconds >= 200) or
    (InFlightMilliseconds >= 200) or (AFramesReplacedSinceLastSample >= 3) or
    (ACpuPercentTenths >= 850) then Result := vclElevated
  else Result := vclClear;
end;

end.
