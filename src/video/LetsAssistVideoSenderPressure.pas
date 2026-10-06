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
  TSenderEncoderPacingState = record
    Generation, LastObservationTick, LastFrames, LastCallMilliseconds: QWord;
    AverageCallMilliseconds: QWord;
    IntervalMilliseconds: Cardinal;
    OutputBaselineValid: Boolean;
    LastOutputPictures, OutputPicturesSinceLastSample: QWord;
    OutputIntervalMilliseconds: Cardinal;
  end;

{ Mean completed-frame service cost +15%, maintained until fresh faster work
  permits recovery. Replacements/native drops affect pacing, never bitrate.
  No receiver/network classification enters this local floor. }
function ObserveSenderEncoderPacing(var State: TSenderEncoderPacingState;
  const Stats: TLatestFrameVideoEncoderStatistics; NowTick, Replacements,
  NativeDrops, CpuPercentTenths: QWord; ThroughputLimited: Boolean;
  ProfileInterval: Cardinal; OutputPictures: QWord = 0;
  OutputValid: Boolean = False; ActiveMotion: Boolean = False): Cardinal;
function SenderBitrateRecoveryHealthy(RateValid: Boolean;
  const Rate: TVideoRateStatistics; Sender, Network, Receiver: TVideoCongestionLevel;
  ReceiverFresh: Boolean; TransportDrops: QWord): Boolean;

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

function SenderBitrateRecoveryHealthy(RateValid: Boolean;
  const Rate: TVideoRateStatistics; Sender, Network, Receiver: TVideoCongestionLevel;
  ReceiverFresh: Boolean; TransportDrops: QWord): Boolean;
begin
  Result := RateValid and (Rate.InputFramesPerSecondTenths > 0) and
    (Rate.OutputFramesPerSecondTenths > 0) and (Sender = vclClear) and
    (Network = vclClear) and (Receiver = vclClear) and ReceiverFresh and
    (TransportDrops = 0);
end;

function ObserveSenderEncoderPacing(var State: TSenderEncoderPacingState;
  const Stats: TLatestFrameVideoEncoderStatistics; NowTick, Replacements,
  NativeDrops, CpuPercentTenths: QWord; ThroughputLimited: Boolean;
  ProfileInterval: Cardinal; OutputPictures: QWord;
  OutputValid, ActiveMotion: Boolean): Cardinal;
var Frames, Cost, UsefulFrames, Floor, Running, OutputFloor, BaseInterval: QWord;
  Fresh, Overloaded, FreshOutput: Boolean;
begin
  if State.Generation <> Stats.Generation then
    State := Default(TSenderEncoderPacingState)
  else if (NowTick < State.LastObservationTick) or
    ((State.LastObservationTick > 0) and (NowTick-State.LastObservationTick > 7500)) or
    (Stats.FramesEncoded < State.LastFrames) or
    (Stats.EncoderCallMilliseconds < State.LastCallMilliseconds) then
  begin
    State := Default(TSenderEncoderPacingState);
    { A gap cannot attribute historical work to the new observation window. }
    State.LastFrames := Stats.FramesEncoded;
    State.LastCallMilliseconds := Stats.EncoderCallMilliseconds;
  end;
  if not OutputValid or (State.OutputBaselineValid and
    (OutputPictures < State.LastOutputPictures)) then
    State.OutputIntervalMilliseconds := 0;
  FreshOutput := OutputValid and State.OutputBaselineValid and
    (OutputPictures >= State.LastOutputPictures);
  State.OutputPicturesSinceLastSample := 0;
  if FreshOutput then
    State.OutputPicturesSinceLastSample := OutputPictures-State.LastOutputPictures;
  State.LastOutputPictures := OutputPictures;
  State.OutputBaselineValid := OutputValid;
  State.Generation := Stats.Generation;
  State.LastObservationTick := NowTick;
  Fresh := (Stats.FramesEncoded > State.LastFrames) and
    (Stats.LastEncoderCompletionTick > 0) and
    (NowTick >= Stats.LastEncoderCompletionTick) and
    (NowTick-Stats.LastEncoderCompletionTick <= 5000);
  Frames := Stats.FramesEncoded-State.LastFrames;
  Cost := Stats.EncoderCallMilliseconds-State.LastCallMilliseconds;
  State.LastFrames := Stats.FramesEncoded;
  State.LastCallMilliseconds := Stats.EncoderCallMilliseconds;
  if Fresh then
  begin
    UsefulFrames := Frames;
    if FreshOutput then
    begin
      if (State.OutputPicturesSinceLastSample > 0) and
        (State.OutputPicturesSinceLastSample < UsefulFrames) then
        UsefulFrames := State.OutputPicturesSinceLastSample;
    end
    else if NativeDrops < Frames then Dec(UsefulFrames, NativeDrops)
    else UsefulFrames := 1;
    State.AverageCallMilliseconds := Cost div UsefulFrames;
    if Cost mod UsefulFrames <> 0 then Inc(State.AverageCallMilliseconds);
  end;
  { Fast dropped calls cannot prove useful output capacity. Learn a local
    interval from the emitted/accepted ratio only when native drops actually
    occur. Neither network queue delay nor idle time enters this estimate. }
  if Fresh and FreshOutput and ActiveMotion and (Frames >= 8) and
    (CpuPercentTenths < 850) then
  begin
    if (NativeDrops > 0) and (State.OutputPicturesSinceLastSample < Frames) then
    begin
      { Do not inherit a transient CPU/running-call safety floor as
        permanent native capacity: those signals have separate recovery. }
      BaseInterval := ProfileInterval;
      if BaseInterval < State.OutputIntervalMilliseconds then
        BaseInterval := State.OutputIntervalMilliseconds;
      if State.OutputPicturesSinceLastSample = 0 then
        OutputFloor := (BaseInterval*3+1) div 2
      else
      begin
        OutputFloor := (BaseInterval*Frames+
          State.OutputPicturesSinceLastSample-1) div State.OutputPicturesSinceLastSample;
        if OutputFloor < BaseInterval then OutputFloor := BaseInterval;
      end;
      OutputFloor := (OutputFloor*115+99) div 100;
      if OutputFloor > 1000 then OutputFloor := 1000;
      State.OutputIntervalMilliseconds := Cardinal(OutputFloor);
    end
    else if (State.OutputPicturesSinceLastSample >= 8) and
      (State.OutputPicturesSinceLastSample*100 >= Frames*95) and
      (Replacements = 0) and (CpuPercentTenths < 850) and
      (State.OutputIntervalMilliseconds > ProfileInterval) then
    begin
      { One small probe per fresh telemetry window, not per capture callback.
        A new drop backs off promptly; a pause cannot prove faster capacity. }
      Dec(State.OutputIntervalMilliseconds);
      if State.OutputIntervalMilliseconds < ProfileInterval then
        State.OutputIntervalMilliseconds := ProfileInterval;
    end;
  end;
  Overloaded := (Replacements > 0) or (NativeDrops > 0) or ThroughputLimited or
    (CpuPercentTenths >= 850) or (State.AverageCallMilliseconds >= 200);
  Running := 0;
  if Stats.EncoderCallInProgress and (Stats.EncoderCallStartedTick > 0) and
    (NowTick >= Stats.EncoderCallStartedTick) then
    Running := NowTick-Stats.EncoderCallStartedTick;
  { Clamp only this pacing safety floor; do not infer a bitrate benefit from it. }
  Floor := State.AverageCallMilliseconds;
  if Running >= 200 then
  begin
    Overloaded := True;
    if Running > Floor then Floor := Running;
  end;
  if Floor > 1000 then Floor := 1000;
  Floor := (Floor*115+99) div 100;
  if Floor < ProfileInterval then Floor := ProfileInterval;
  if State.OutputIntervalMilliseconds > Floor then
    Floor := State.OutputIntervalMilliseconds;
  if CpuPercentTenths >= 950 then Floor := Floor*2
  else if CpuPercentTenths >= 850 then Floor := (Floor*3+1) div 2;
  if Floor > 1000 then Floor := 1000;
  if Fresh or Overloaded then
  begin
    if Overloaded or (State.IntervalMilliseconds > 0) then
      State.IntervalMilliseconds := Cardinal(Floor);
  end;
  Result := State.IntervalMilliseconds;
end;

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
  { Critical CPU/running stalls remain independent safeguards. Replacements
    are a pacing signal, not proof that lowering bitrate will help. }
  if ACpuPercentTenths >= 950 then Result := vclSevere
  else if ACpuPercentTenths >= 850 then Result := vclElevated;
  if Result <> vclClear then AState.Reason := sbprCpu;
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
    if AStatistics.LastEncoderCallMilliseconds >= 500 then CostLevel := vclSevere
    else if AStatistics.LastEncoderCallMilliseconds >= 200 then CostLevel := vclElevated;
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
