unit LetsAssistTransportQueueEstimate;

{$mode objfpc}{$H+}

interface

type
  TTransportQueueEstimateKind = (tqeWarming, tqeEmpty, tqeMeasured, tqeNoProgress);
  TTransportQueueEstimateStatistics = record
    Kind: TTransportQueueEstimateKind;
    CompletionBytesPerSecond, DelayMilliseconds: QWord;
    WindowBytes, WindowMilliseconds, NoProgressMilliseconds: QWord;
  end;
  TTransportQueueEstimateState = record
    Initialized: Boolean;
    LastTick, LastCompleted, LastProgressTick: QWord;
    WindowStart, WindowCompleted: QWord;
    Statistics: TTransportQueueEstimateStatistics;
  end;

procedure ObserveTransportQueueEstimate(var AState: TTransportQueueEstimateState;
  ANow, APendingBytes, ACompletedBytes: QWord);
function TransportQueueEstimateText(const AStatistics: TTransportQueueEstimateStatistics): string;

implementation

uses SysUtils;

const
  QUEUE_WINDOW_MS = 250;
  QUEUE_MIN_COMPLETED_BYTES = 16384;
  QUEUE_MAX_OBSERVATION_GAP_MS = 1500;
  QUEUE_NO_PROGRESS_MS = 1000;

function TransportQueueEstimateText(const AStatistics: TTransportQueueEstimateStatistics): string;
begin
  case AStatistics.Kind of
    tqeEmpty: Result := '0 ms (empty)';
    tqeWarming: Result := 'unknown (insufficient samples)';
    tqeMeasured: Result := UIntToStr(AStatistics.DelayMilliseconds) + ' ms (measured rate)';
    tqeNoProgress: Result := 'unknown (no completion progress)';
  end;
end;

procedure ObserveTransportQueueEstimate(var AState: TTransportQueueEstimateState;
  ANow, APendingBytes, ACompletedBytes: QWord);
var
  Elapsed, Completed: QWord;
begin
  { A drained queue ends the measurement epoch immediately. Its small final
    packet and subsequent quiet time must not become the denominator of a
    future keyframe. Empty is known zero; a new nonempty epoch is unknown. }
  if APendingBytes = 0 then
  begin
    AState := Default(TTransportQueueEstimateState);
    AState.Statistics.Kind := tqeEmpty;
    Exit;
  end;
  if not AState.Initialized or (ANow < AState.LastTick) or
    (ANow - AState.LastTick > QUEUE_MAX_OBSERVATION_GAP_MS) or
    (ACompletedBytes < AState.LastCompleted) then
  begin
    AState := Default(TTransportQueueEstimateState);
    AState.Initialized := True;
    AState.LastTick := ANow;
    AState.LastCompleted := ACompletedBytes;
    AState.LastProgressTick := ANow;
    AState.WindowStart := ANow;
    AState.WindowCompleted := ACompletedBytes;
    AState.Statistics.Kind := tqeWarming;
    Exit;
  end;
  if ANow = AState.LastTick then Exit;
  if ACompletedBytes > AState.LastCompleted then
  begin
    AState.LastProgressTick := ANow;
    if AState.Statistics.Kind = tqeNoProgress then
      AState.Statistics.Kind := tqeWarming;
  end;
  AState.Statistics.NoProgressMilliseconds := ANow - AState.LastProgressTick;
  Elapsed := ANow - AState.WindowStart;
  if Elapsed >= QUEUE_WINDOW_MS then
  begin
    Completed := ACompletedBytes - AState.WindowCompleted;
    AState.Statistics.WindowBytes := Completed;
    AState.Statistics.WindowMilliseconds := Elapsed;
    AState.Statistics.CompletionBytesPerSecond := 0;
    AState.Statistics.Kind := tqeWarming;
    { Time and byte minimums reject tiny startup completions and per-poll
      bursts. An undersampled/zero-progress window invalidates the old rate;
      it is never filled with a target bitrate or claimed available capacity. }
    if (Completed >= QUEUE_MIN_COMPLETED_BYTES) and
      (Completed <= High(QWord) div 1000) then
    begin
      AState.Statistics.CompletionBytesPerSecond := Completed * 1000 div Elapsed;
      AState.Statistics.Kind := tqeMeasured;
    end;
    AState.WindowStart := ANow;
    AState.WindowCompleted := ACompletedBytes;
  end;
  if AState.Statistics.NoProgressMilliseconds >= QUEUE_NO_PROGRESS_MS then
  begin
    AState.Statistics.Kind := tqeNoProgress;
    AState.Statistics.CompletionBytesPerSecond := 0;
  end;
  AState.Statistics.DelayMilliseconds := 0;
  if AState.Statistics.Kind = tqeMeasured then
  begin
    if APendingBytes <= High(QWord) div 1000 then
      AState.Statistics.DelayMilliseconds := APendingBytes * 1000 div
        AState.Statistics.CompletionBytesPerSecond
    else
    begin
      AState.Statistics.Kind := tqeWarming;
      AState.Statistics.CompletionBytesPerSecond := 0;
    end;
  end;
  AState.LastTick := ANow;
  AState.LastCompleted := ACompletedBytes;
end;

end.
