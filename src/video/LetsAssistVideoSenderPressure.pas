unit LetsAssistVideoSenderPressure;

{$mode objfpc}{$H+}

interface

uses LetsAssistLatestFrameVideoEncoder, LetsAssistVideoEncodingPipeline;

function EncoderPressureSampleFresh(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick: QWord): Boolean;
function LocalSenderCongestionLevel(const AStatistics: TLatestFrameVideoEncoderStatistics;
  APreviouslyObservedFrames, ANowTick, AFramesReplacedSinceLastSample,
  ACpuPercentTenths: QWord): TVideoCongestionLevel;

implementation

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
