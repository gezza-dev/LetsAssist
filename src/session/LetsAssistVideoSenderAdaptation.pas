unit LetsAssistVideoSenderAdaptation;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistLog, LetsAssistSession, LetsAssistCaptureWorker,
 LetsAssistCaptureIntf, LetsAssistProtocol, LetsAssistVideoEncodingPipeline,
 LetsAssistLatestFrameVideoEncoder, LetsAssistVideoSenderPressure,
 LetsAssistStaticVideoRecovery, LetsAssistCaptureActivity, LetsAssistProcessMetrics,
 LetsAssistTransportIntf;
const
 VIDEO_TELEMETRY_INTERVAL_MS=5000;
 VIDEO_FLOW_TELEMETRY_INTERVAL_MS=1000;
 VIDEO_FEEDBACK_INTERVAL_MS=1000;
 VIDEO_RECOVERY_STALL_TIMEOUT_MS=6000;
 VIDEO_RECOVERY_COOLDOWN_MS=10000;
 VIDEO_RECOVERY_MAXIMUM_CONSECUTIVE_REQUESTS=3;
type
 TVideoAdaptationLog=procedure(Level:TLogLevel;const Text:string) of object;
 TVideoSenderParts=record
  Session:TSessionController;
  Worker:TCaptureWorker;
  Pipeline:TAdaptiveVideoEncodingPipeline;
  Latest:TLatestFrameVideoEncoder;
  Pressure:TBackpressureVideoFrameSink;
  Changes:TDesktopChangeVideoFrameSink;
  Rate:TVideoBitrateAdaptationController;
  Resolution:TVideoResolutionAdaptationController;
 end;
 TVideoSenderAdaptationState=record
    LastBackpressureDropped: QWord;
    LastEncoderFramesReplaced: QWord;
    LastNativeEncoderDropped: QWord;
    HealthySamples: Cardinal;
    RateSnapshot: TVideoRateSnapshot;
    RateSnapshotValid: Boolean;
    FlowRateSnapshot: TVideoRateSnapshot;
    FlowRateSnapshotValid: Boolean;
    FlowTransportSnapshot: TVideoTransportSendStatistics;
    FlowTransportSnapshotValid: Boolean;
    LastSenderCongestionLevel: TVideoCongestionLevel;
    LastSenderBitrateCongestionLevel: TVideoCongestionLevel;
    EncoderPacingState: TSenderEncoderPacingState;
    LastReceiverCongestionLevel: TVideoCongestionLevel;
    LastPressureFramesEncoded: QWord;
    BitratePressureState: TSenderBitratePressureState;
    StaticRecoveryState: TStaticVideoRecoveryState;
    InitialRefinementState: TInitialVideoRefinementState;
    RemoteVideoFeedbackReceivedTick: QWord;
    RemoteVideoFeedback: TVideoReceiverFeedback;
    RemoteVideoFeedbackAvailable: Boolean;
    LastCaptureActivity: TCaptureActivityStatistics;
    TransitionPacingUntil, TransitionReplacements, TransitionNativeDrops: QWord;
    LastCpuPercentTenths: QWord;
 end;
{ Original Windows receiver-pressure diagnostic, also used by native senders. }
function VideoReceiverPressureDiagnosticText(ALevel: TVideoCongestionLevel;
  AReason: TVideoReceiverCongestionReason;
  const AFeedback: TVideoReceiverFeedback): string;
function ReceiverFeedbackCongestionLevel(const AFeedback:TVideoReceiverFeedback):TVideoCongestionLevel;
function MaximumCongestionLevel(ALeft,ARight:TVideoCongestionLevel):TVideoCongestionLevel;
procedure ApplyVideoSenderFeedback(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;const Feedback:TVideoReceiverFeedback;NowTick,ReceivedTick:QWord);
procedure ObserveVideoSenderFlow(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;Log:TVideoAdaptationLog);
procedure ObserveVideoSenderSample(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;
 const ProcessResourceStatistics:TProcessResourceStatistics;const SessionKind:string;Log:TVideoAdaptationLog);
{ Preserve the established rate/profile. Measurements from the old capture
  geometry cannot describe the restarted stream. Fast observations apply only
  to local pacing; bitrate growth/reduction retains its existing cadence. }
procedure ResetVideoSenderAfterCaptureRestart(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick:QWord);
implementation
uses LetsAssistTransportPressure, LetsAssistTransportQueueEstimate, LetsAssistVideoFramePreparation,
 LetsAssistVideoRecovery;
procedure ResetVideoSenderAfterCaptureRestart(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick:QWord);
var Stats:TLatestFrameVideoEncoderStatistics;Encoding:TVideoEncodingStatistics;Cpu:QWord;
begin
 Cpu:=State.LastCpuPercentTenths;
 State:=Default(TVideoSenderAdaptationState);
 State.LastCpuPercentTenths:=Cpu;
 State.TransitionPacingUntil:=NowTick+5000;
 State.RateSnapshot.TimestampMilliseconds:=NowTick;
 if Assigned(Parts.Worker) then State.RateSnapshot.InputFrames:=Parts.Worker.Statistics.FramesCaptured;
 if Assigned(Parts.Pipeline) then begin
  Encoding:=Parts.Pipeline.Statistics;
  State.RateSnapshot.OutputFrames:=Encoding.PicturesProduced;
  State.RateSnapshot.PayloadBytes:=Encoding.BytesProduced;
 end;
 State.RateSnapshotValid:=True;
 State.FlowRateSnapshot:=State.RateSnapshot;State.FlowRateSnapshotValid:=True;
 if Assigned(Parts.Session) then begin
  State.FlowTransportSnapshot:=Parts.Session.VideoTransportSendStatistics;
  State.FlowTransportSnapshotValid:=True;
 end;
 if Assigned(Parts.Pressure) then State.LastBackpressureDropped:=Parts.Pressure.Statistics.FramesDropped;
 if Assigned(Parts.Latest) then begin
  Stats:=Parts.Latest.Statistics;
  State.LastEncoderFramesReplaced:=Stats.CumulativeFramesReplaced;
  State.LastNativeEncoderDropped:=Stats.CumulativeNativeDroppedFrames;
  State.LastPressureFramesEncoded:=Stats.CumulativeFramesEncoded;
  State.TransitionReplacements:=Stats.CumulativeFramesReplaced;
  State.TransitionNativeDrops:=Stats.CumulativeNativeDroppedFrames;
  State.EncoderPacingState.Generation:=Stats.Generation;
  State.EncoderPacingState.LastFrames:=Stats.FramesEncoded;
  State.EncoderPacingState.LastCallMilliseconds:=Stats.EncoderCallMilliseconds;
 end;
 State.EncoderPacingState.LastObservationTick:=NowTick;
 State.EncoderPacingState.LastOutputPictures:=State.RateSnapshot.OutputFrames;
 State.EncoderPacingState.OutputBaselineValid:=Assigned(Parts.Pipeline);
 if Assigned(Parts.Changes) then Parts.Changes.SetEncoderFrameIntervalMilliseconds(0);
end;
function VideoReceiverPressureDiagnosticText(ALevel: TVideoCongestionLevel;
  AReason: TVideoReceiverCongestionReason;
  const AFeedback: TVideoReceiverFeedback): string;
begin
  Result := Format('Receiver pressure %s (%s): display queue %d ms, ' +
    'decoded/displayed %d.%d/%d.%d FPS, frames lost %d, CPU %d.%d%%',
    [VideoCongestionLevelName(ALevel),
    VideoReceiverCongestionReasonName(AReason),
    AFeedback.DisplayQueueMilliseconds,
    AFeedback.DecodedFramesPerSecondTenths div 10,
    AFeedback.DecodedFramesPerSecondTenths mod 10,
    AFeedback.DisplayedFramesPerSecondTenths div 10,
    AFeedback.DisplayedFramesPerSecondTenths mod 10,
    AFeedback.StaleFramesReplacedSinceLastReport,
    AFeedback.CpuPercentTenths div 10,
    AFeedback.CpuPercentTenths mod 10]);
end;

function ReceiverFeedbackCongestionLevel(
  const AFeedback: TVideoReceiverFeedback): TVideoCongestionLevel;
begin
  Result := VideoReceiverCongestionLevel(
    AFeedback.DisplayQueueMilliseconds,
    AFeedback.DecodedFramesPerSecondTenths,
    AFeedback.DisplayedFramesPerSecondTenths,
    AFeedback.StaleFramesReplacedSinceLastReport,
    AFeedback.CpuPercentTenths);
end;

function MaximumCongestionLevel(ALeft, ARight: TVideoCongestionLevel):
  TVideoCongestionLevel;
begin
  if Ord(ALeft) >= Ord(ARight) then
    Result := ALeft
  else
    Result := ARight;
end;

procedure ApplyVideoSenderFeedback(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;const Feedback:TVideoReceiverFeedback;NowTick,ReceivedTick:QWord);
begin
 State.RemoteVideoFeedback:=Feedback;State.RemoteVideoFeedbackAvailable:=True;
 State.RemoteVideoFeedbackReceivedTick:=ReceivedTick;
 if not Assigned(Parts.Changes) then Exit;
 State.LastReceiverCongestionLevel:=ReceiverFeedbackCongestionLevel(Feedback);
 if Assigned(Parts.Rate) then Parts.Rate.NoteStartupReceiverFeedback(NowTick,
  ReceivedTick,State.LastReceiverCongestionLevel=vclClear);
 Parts.Changes.SetExternalCongestionLevel(State.LastReceiverCongestionLevel);
end;
procedure ObserveVideoSenderFlow(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;Log:TVideoAdaptationLog);
var
  AdaptationStatistics: TVideoBitrateAdaptationStatistics;
  BackpressureStatistics: TVideoBackpressureStatistics;
  ChangeStatistics: TVideoChangeStatistics;
  EncodingStatistics: TVideoEncodingStatistics;
  LatestEncoderStatistics: TLatestFrameVideoEncoderStatistics;
  NewTargetBitrate: Cardinal;
  FlowCompletedBytes: QWord;
  FlowSubmittedBytes: QWord;
  FlowRateSnapshot: TVideoRateSnapshot;
  FlowRateStatistics: TVideoRateStatistics;
  TransportStatistics: TVideoTransportSendStatistics;
  VideoStatistics: TCaptureWorkerStatistics;
  RateStatisticsValid: Boolean;
  InitialActivity: TVideoSenderActivity;
  TransitionReplaced,TransitionDropped:QWord;
  TransitionInterval:Cardinal;
  TransitionLimited:Boolean;
begin
 VideoStatistics:=Parts.Worker.Statistics;
    EncodingStatistics := Parts.Pipeline.Statistics;
    LatestEncoderStatistics := Parts.Latest.Statistics;
    ChangeStatistics := Parts.Changes.Statistics;
    if Assigned(Parts.Pressure) then
      BackpressureStatistics := Parts.Pressure.Statistics
    else
      BackpressureStatistics := Default(TVideoBackpressureStatistics);
    TransportStatistics := Parts.Session.VideoTransportSendStatistics;
    FlowRateSnapshot := Default(TVideoRateSnapshot);
    FlowRateSnapshot.TimestampMilliseconds := NowTick;
    FlowRateSnapshot.InputFrames := VideoStatistics.FramesCaptured;
    FlowRateSnapshot.OutputFrames := EncodingStatistics.PicturesProduced;
    FlowRateSnapshot.PayloadBytes := EncodingStatistics.BytesProduced;
    FlowSubmittedBytes := 0;
    FlowCompletedBytes := 0;
    if State.FlowTransportSnapshotValid and
      (TransportStatistics.SubmittedBytes >=
      State.FlowTransportSnapshot.SubmittedBytes) and
      (TransportStatistics.CompletedBytes >=
      State.FlowTransportSnapshot.CompletedBytes) then
    begin
      FlowSubmittedBytes := TransportStatistics.SubmittedBytes -
        State.FlowTransportSnapshot.SubmittedBytes;
      FlowCompletedBytes := TransportStatistics.CompletedBytes -
        State.FlowTransportSnapshot.CompletedBytes;
    end;
    if State.FlowRateSnapshotValid and CalculateVideoRateStatistics(
      State.FlowRateSnapshot, FlowRateSnapshot, FlowRateStatistics) then
      Log(llInfo, Format('Video flow 1s: capture/encoded %d.%d/%d.%d FPS, ' +
        'transport submitted/completed %d/%d KiB, canceled %d, pending %d bytes ' +
        '(%d sends, ideal %d, peak %d), completion window %d kbit/s, queue estimate %s ' +
        '(max %d ms), budget clear/elevated/severe/drop %d/%d/%d/%d bytes, ' +
        'pacing %d -> %d ms, estimate window %d bytes/%d ms, no progress %d ms; network/external %s/%s, encoder floor %d ms',
        [FlowRateStatistics.InputFramesPerSecondTenths div 10,
        FlowRateStatistics.InputFramesPerSecondTenths mod 10,
        FlowRateStatistics.OutputFramesPerSecondTenths div 10,
        FlowRateStatistics.OutputFramesPerSecondTenths mod 10,
        FlowSubmittedBytes div 1024, FlowCompletedBytes div 1024,
        TransportStatistics.CanceledSends,
        TransportStatistics.PendingBytes,
        TransportStatistics.PendingSends,
        TransportStatistics.IdealSendBufferBytes,
        TransportStatistics.MaximumPendingBytes,
        ChangeStatistics.QueueEstimate.CompletionBytesPerSecond * 8 div 1000,
        TransportQueueEstimateText(ChangeStatistics.QueueEstimate),
        ChangeStatistics.MaximumEstimatedTransportQueueDelayMilliseconds,
        ChangeStatistics.QueueBudget.ClearBytes,
        ChangeStatistics.QueueBudget.ElevatedBytes,
        ChangeStatistics.QueueBudget.SevereBytes,
        BackpressureStatistics.PendingBytesBudget,
        ChangeStatistics.RecommendedFrameIntervalMilliseconds,
        ChangeStatistics.TargetFrameIntervalMilliseconds,
        ChangeStatistics.QueueEstimate.WindowBytes,
        ChangeStatistics.QueueEstimate.WindowMilliseconds,
        ChangeStatistics.QueueEstimate.NoProgressMilliseconds,
        VideoCongestionLevelName(ChangeStatistics.CongestionLevel),
        VideoCongestionLevelName(ChangeStatistics.ExternalCongestionLevel),
        ChangeStatistics.EncoderFrameIntervalMilliseconds]));
    if (State.TransitionPacingUntil>0) and (NowTick<=State.TransitionPacingUntil) then begin
      TransitionReplaced:=0;TransitionDropped:=0;
      if LatestEncoderStatistics.CumulativeFramesReplaced>=State.TransitionReplacements then
        TransitionReplaced:=LatestEncoderStatistics.CumulativeFramesReplaced-State.TransitionReplacements;
      if LatestEncoderStatistics.CumulativeNativeDroppedFrames>=State.TransitionNativeDrops then
        TransitionDropped:=LatestEncoderStatistics.CumulativeNativeDroppedFrames-State.TransitionNativeDrops;
      State.TransitionReplacements:=LatestEncoderStatistics.CumulativeFramesReplaced;
      State.TransitionNativeDrops:=LatestEncoderStatistics.CumulativeNativeDroppedFrames;
      TransitionLimited:=State.FlowRateSnapshotValid and
        CalculateVideoRateStatistics(State.FlowRateSnapshot,FlowRateSnapshot,FlowRateStatistics) and
        (FlowRateStatistics.InputFramesPerSecondTenths>0) and
        (QWord(FlowRateStatistics.OutputFramesPerSecondTenths)*100<
          QWord(FlowRateStatistics.InputFramesPerSecondTenths)*85);
      TransitionInterval:=ObserveSenderEncoderPacing(State.EncoderPacingState,
        LatestEncoderStatistics,NowTick,TransitionReplaced,TransitionDropped,State.LastCpuPercentTenths,
        TransitionLimited,ChangeStatistics.ActiveFrameIntervalMilliseconds,
        EncodingStatistics.PicturesProduced,True,not ChangeStatistics.IdlePacingActive);
      Parts.Changes.SetEncoderFrameIntervalMilliseconds(TransitionInterval);
      Log(llInfo,Format('Video display transition pacing: generation %d, mean service %d ms, floor %d ms, replacements/native drops %d/%d',
        [LatestEncoderStatistics.Generation,State.EncoderPacingState.AverageCallMilliseconds,
         TransitionInterval,TransitionReplaced,TransitionDropped]));
    end;
    State.FlowRateSnapshot := FlowRateSnapshot;
    State.FlowRateSnapshotValid := True;
    State.FlowTransportSnapshot := TransportStatistics;
    State.FlowTransportSnapshotValid := True;
    Log(llInfo, Format('Video startup admission: active %s, budget %d bytes, '
      + 'additional frame drops %d',
      [BoolToStr(BackpressureStatistics.StartupAdmissionActive, True),
      BackpressureStatistics.StartupAdmissionBudget,
      BackpressureStatistics.StartupAdmissionDrops]));
    { Refine the first static desktop too: waiting for real movement otherwise
      leaves its first low-rate image on screen indefinitely. Use the same
      bounded three-image mechanism, without fabricating bandwidth evidence. }
    InitialActivity := BuildVideoSenderActivity(NowTick, VideoStatistics,
      ChangeStatistics, EncodingStatistics, TransportStatistics.PendingBytes);
    if ObserveInitialVideoRefinement(State.InitialRefinementState, NowTick,
      EncodingStatistics.PicturesProduced, State.RemoteVideoFeedbackReceivedTick,
      InitialActivity.Idle,
      Parts.Pipeline.ReadyForStaticRefresh and
        (TransportStatistics.PendingBytes = 0) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ChangeStatistics.ExternalCongestionLevel = vclClear) and
        (State.LastSenderBitrateCongestionLevel = vclClear) and
        not ChangeStatistics.ReceiverStarvedPacingActive,
      State.RemoteVideoFeedbackAvailable and
        (ReceiverFeedbackCongestionLevel(State.RemoteVideoFeedback) = vclClear)) then
    begin
      Parts.Changes.RequestQualityRefresh;
      Log(llInfo, 'Initial video quality refinement: one train, at most three '
        + 'frames within five seconds at the existing bitrate; no motion required');
    end;
    if EncodingStatistics.InputCompletionKnown and
      (ChangeStatistics.QualityRefreshRemaining > 0) then
      Log(llInfo, Format('Initial refinement completion: submitted/completed/packet %d/%d/%d; accepted refresh inputs %d, remaining %d; drop completion is not a displayed picture',
        [EncodingStatistics.LastFrameTimestampMilliseconds,
         EncodingStatistics.LastCompletedInputTimestamp,
         EncodingStatistics.LastPacketTimestampMilliseconds,
         ChangeStatistics.QualityRefreshFrames, ChangeStatistics.QualityRefreshRemaining]));
    { React while the paired transport evidence is still fresh. Ordinary
      adaptation/recovery keeps its five-second cadence below. }
    if Assigned(Parts.Rate) and
      (EncodingStatistics.FramesSubmitted > 0) then
    begin
      AdaptationStatistics := Parts.Rate.Statistics;
      if Parts.Rate.ObserveStartupFlow(TransportStatistics,
        VideoStatistics.FramesCaptured, EncodingStatistics.PicturesProduced,
        ChangeStatistics.IdlePacingActive,
        Parts.Rate.StartupReceiverReady(NowTick) and
        (State.LastSenderBitrateCongestionLevel = vclClear) and
        not ChangeStatistics.ReceiverStarvedPacingActive and
        ((ChangeStatistics.QueueEstimate.Kind <> tqeMeasured) or
        (ChangeStatistics.QueueEstimate.DelayMilliseconds <= 150)),
        (TransportStatistics.PendingBytes > 0) and
        (ChangeStatistics.QueueEstimate.Kind = tqeNoProgress),
        NowTick, StartTick, NewTargetBitrate) then
      begin
        Parts.Pipeline.RequestTargetBitrate(NewTargetBitrate);
        Parts.Changes.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
        if Assigned(Parts.Pressure) then
          Parts.Pressure.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
        Log(llInfo, Format('Progressive video startup: %d -> %d bit/s, '
          + 'elapsed %d ms; queue budgets updated',
          [AdaptationStatistics.CurrentBitrateBitsPerSecond, NewTargetBitrate,
          NowTick - StartTick]));
      end;
      AdaptationStatistics := Parts.Rate.Statistics;
      Log(llInfo, Format('Video startup exploration: active %s, completion %d bit/s, '
        + 'healthy/bad windows %d/%d, increases/rollbacks %d/%d, '
        + 'receiver ready %s, distinct/healthy reports %d/%d',
        [BoolToStr(not AdaptationStatistics.ProgressiveStartup.Finished, True),
        AdaptationStatistics.ProgressiveStartup.CompletionBitsPerSecond,
        AdaptationStatistics.ProgressiveStartup.HealthyWindows,
        AdaptationStatistics.ProgressiveStartup.BadWindows,
        AdaptationStatistics.ProgressiveStartup.Increases,
        AdaptationStatistics.ProgressiveStartup.Rollbacks,
        BoolToStr(Parts.Rate.StartupReceiverReady(NowTick), True),
        AdaptationStatistics.ProgressiveStartup.ReceiverReports,
        AdaptationStatistics.ProgressiveStartup.ReceiverHealthyReports]));
    end;

end;
procedure ObserveVideoSenderSample(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;
 const ProcessResourceStatistics:TProcessResourceStatistics;const SessionKind:string;Log:TVideoAdaptationLog);
var
  AdaptationStatistics: TVideoBitrateAdaptationStatistics;
  BackpressureStatistics: TVideoBackpressureStatistics;
  CaptureStatistics: TCaptureWorkerStatistics;
  ChangeStatistics: TVideoChangeStatistics;
  EncodingStatistics: TVideoEncodingStatistics;
  AllowBitrateRecovery: Boolean;
  AllowStaticRecovery: Boolean;
  BitrateNetworkCongestionLevel: TVideoCongestionLevel;
  LatestEncoderStatistics: TLatestFrameVideoEncoderStatistics;
  NewTargetBitrate: Cardinal;
  NewMaximumHeight: Cardinal;
  NewMaximumWidth: Cardinal;
  PacingState: string;
  RateSnapshot: TVideoRateSnapshot;
  RateStatistics: TVideoRateStatistics;
  SenderActivity: TVideoSenderActivity;
  ReceiverCongestionLevel: TVideoCongestionLevel;
  ReceiverReason: TVideoReceiverCongestionReason;
  FeedbackAge: QWord;
  SenderCongestionLevel: TVideoCongestionLevel;
  BitrateSenderCongestionLevel: TVideoCongestionLevel;
  AdaptationCongestionLevel: TVideoCongestionLevel;
  BackpressureDroppedSinceLastSample: QWord;
  EncoderFramesReplacedSinceLastSample: QWord;
  NativeEncoderDroppedSinceLastSample: QWord;
  ResolutionStatistics: TVideoResolutionAdaptationStatistics;
  VideoStatistics: TCaptureWorkerStatistics;
  RateStatisticsValid: Boolean;
  ReceiverFresh, ThroughputLimited: Boolean;
  EncoderInterval: Cardinal;
begin
 State.LastCpuPercentTenths:=ProcessResourceStatistics.CpuPercentTenths;
 VideoStatistics:=Parts.Worker.Statistics;
      EncodingStatistics := Parts.Pipeline.Statistics;
      LatestEncoderStatistics := Parts.Latest.Statistics;
      BackpressureStatistics := Parts.Pressure.Statistics;
      ChangeStatistics := Parts.Changes.Statistics;
      SenderActivity := Default(TVideoSenderActivity);
      if Assigned(Parts.Worker) then
      begin
        CaptureStatistics := Parts.Worker.Statistics;
        Log(llInfo, CaptureActivityStatisticsText(CaptureStatistics.Activity,
          State.LastCaptureActivity, 'interval'));
        State.LastCaptureActivity := CaptureStatistics.Activity;
        SenderActivity := BuildVideoSenderActivity(NowTick,
          Parts.Worker.Statistics, ChangeStatistics, EncodingStatistics,
          Parts.Session.PendingVideoBytes);
        Log(llInfo, Format('Video sender activity: idle %s, last frame timestamp %d, '
          + 'negotiated %s', [BoolToStr(SenderActivity.Idle, True),
          SenderActivity.LastFrameTimestampMilliseconds,
          BoolToStr(Parts.Session.CanSendVideoSenderActivity, True)]));
      end;
      if BackpressureStatistics.FramesDropped >=
        State.LastBackpressureDropped then
        BackpressureDroppedSinceLastSample :=
          BackpressureStatistics.FramesDropped -
          State.LastBackpressureDropped
      else
        BackpressureDroppedSinceLastSample := 0;
      State.LastBackpressureDropped := BackpressureStatistics.FramesDropped;
      if LatestEncoderStatistics.CumulativeFramesReplaced >=
        State.LastEncoderFramesReplaced then
        EncoderFramesReplacedSinceLastSample :=
          LatestEncoderStatistics.CumulativeFramesReplaced -
          State.LastEncoderFramesReplaced
      else
        EncoderFramesReplacedSinceLastSample := 0;
      State.LastEncoderFramesReplaced :=
        LatestEncoderStatistics.CumulativeFramesReplaced;
      NativeEncoderDroppedSinceLastSample := 0;
      if LatestEncoderStatistics.CumulativeNativeDroppedFrames >= State.LastNativeEncoderDropped then
        NativeEncoderDroppedSinceLastSample := LatestEncoderStatistics.CumulativeNativeDroppedFrames - State.LastNativeEncoderDropped;
      State.LastNativeEncoderDropped := LatestEncoderStatistics.CumulativeNativeDroppedFrames;
      if NativeEncoderDroppedSinceLastSample > 0 then
        Log(llInfo, Format('Video native encoder drops: interval=%d total=%d (distinct from latest-frame replacement)',
          [NativeEncoderDroppedSinceLastSample, State.LastNativeEncoderDropped]));
      { Drops remain a local pacing signal; retain distinct telemetry counts. }
      ReceiverCongestionLevel := vclClear;
      if State.RemoteVideoFeedbackAvailable then
      begin
        ReceiverCongestionLevel := VideoReceiverCongestionLevelWithReason(
          State.RemoteVideoFeedback.DisplayQueueMilliseconds,
          State.RemoteVideoFeedback.DecodedFramesPerSecondTenths,
          State.RemoteVideoFeedback.DisplayedFramesPerSecondTenths,
          State.RemoteVideoFeedback.StaleFramesReplacedSinceLastReport,
          State.RemoteVideoFeedback.CpuPercentTenths, ReceiverReason);
        Log(llInfo, VideoReceiverPressureDiagnosticText(ReceiverCongestionLevel,
          ReceiverReason, State.RemoteVideoFeedback));
      end;
      State.LastReceiverCongestionLevel := ReceiverCongestionLevel;
      ReceiverFresh := State.RemoteVideoFeedbackAvailable and
        (State.RemoteVideoFeedbackReceivedTick > 0) and
        (NowTick >= State.RemoteVideoFeedbackReceivedTick) and
        (NowTick-State.RemoteVideoFeedbackReceivedTick <= 3000);
      RateSnapshot := Default(TVideoRateSnapshot);
      RateSnapshot.TimestampMilliseconds := NowTick;
      RateSnapshot.InputFrames := VideoStatistics.FramesCaptured;
      RateSnapshot.OutputFrames := EncodingStatistics.PicturesProduced;
      RateSnapshot.PayloadBytes := EncodingStatistics.BytesProduced;
      RateStatistics := Default(TVideoRateStatistics);
      RateStatisticsValid := State.RateSnapshotValid and
        CalculateVideoRateStatistics(State.RateSnapshot, RateSnapshot, RateStatistics);
      ThroughputLimited := RateStatisticsValid and
        (RateStatistics.InputFramesPerSecondTenths > 0) and
        (QWord(RateStatistics.OutputFramesPerSecondTenths)*100 <
        QWord(RateStatistics.InputFramesPerSecondTenths)*85);
      SenderCongestionLevel := LocalSenderCongestionLevel(
        LatestEncoderStatistics, State.LastPressureFramesEncoded, NowTick,
        EncoderFramesReplacedSinceLastSample + NativeEncoderDroppedSinceLastSample,
        ProcessResourceStatistics.CpuPercentTenths);
      BitrateSenderCongestionLevel := ObserveSenderBitratePressure(
        State.BitratePressureState, LatestEncoderStatistics,
        State.LastPressureFramesEncoded, NowTick, EncoderFramesReplacedSinceLastSample,
        ProcessResourceStatistics.CpuPercentTenths);
      Log(llInfo, Format('Video sender pressure: pacing %s, bitrate %s, reason %s, '
        + 'cost samples %d, encoder generation %d',
        [VideoCongestionLevelName(SenderCongestionLevel),
        VideoCongestionLevelName(BitrateSenderCongestionLevel),
        SenderBitratePressureReasonText(State.BitratePressureState.Reason),
        State.BitratePressureState.ConsecutiveSamples, LatestEncoderStatistics.Generation]));
      Log(llInfo, Format('Video encoder activity: completed calls %d, completion tick %d, '
        + 'fresh pressure sample %s, call in progress %s, output pump calls %d, '
        + 'submitted/packet timestamp %d/%d',
        [LatestEncoderStatistics.CumulativeFramesEncoded,
        LatestEncoderStatistics.LastEncoderCompletionTick,
        BoolToStr(EncoderPressureSampleFresh(LatestEncoderStatistics,
          State.LastPressureFramesEncoded, NowTick), True),
        BoolToStr(LatestEncoderStatistics.EncoderCallInProgress, True),
        LatestEncoderStatistics.OutputPumpCalls,
        EncodingStatistics.LastFrameTimestampMilliseconds,
        EncodingStatistics.LastPacketTimestampMilliseconds]));
      State.LastPressureFramesEncoded := LatestEncoderStatistics.CumulativeFramesEncoded;
      { Local pacing is independent of the receiver and of bitrate pressure. }
      State.LastSenderCongestionLevel := SenderCongestionLevel;
      State.LastSenderBitrateCongestionLevel := BitrateSenderCongestionLevel;
      if (State.TransitionPacingUntil>0) and (NowTick<=State.TransitionPacingUntil) then
        EncoderInterval:=State.EncoderPacingState.IntervalMilliseconds
      else EncoderInterval := ObserveSenderEncoderPacing(State.EncoderPacingState,
        LatestEncoderStatistics, NowTick, EncoderFramesReplacedSinceLastSample,
        NativeEncoderDroppedSinceLastSample, ProcessResourceStatistics.CpuPercentTenths,
        ThroughputLimited, ChangeStatistics.ActiveFrameIntervalMilliseconds,
        EncodingStatistics.PicturesProduced, True, not SenderActivity.Idle);
      Parts.Changes.SetEncoderFrameIntervalMilliseconds(EncoderInterval);
      Log(llInfo, Format('Video local encoder pacing: mean service %d ms, floor %d ms (+15%%), replacements/native drops %d/%d, throughput limited %s; receiver pacing independent',
        [State.EncoderPacingState.AverageCallMilliseconds, EncoderInterval,
         EncoderFramesReplacedSinceLastSample, NativeEncoderDroppedSinceLastSample,
         BoolToStr(ThroughputLimited,True)]));
      Log(llInfo, Format('Video output capacity: emitted pictures %d, window pictures %d, '
        + 'learned interval %d ms, completed calls %d; actual output drives FPS and startup',
        [EncodingStatistics.PicturesProduced,
         State.EncoderPacingState.OutputPicturesSinceLastSample,
         State.EncoderPacingState.OutputIntervalMilliseconds,
         LatestEncoderStatistics.CumulativeFramesEncoded]));
      { Feed the bitrate controller with transport and sender pressure. The
        receiver queue remains a pacing signal: it must not trigger a
        synchronous encoder reconfiguration while the sender is already
        draining a frame backlog. }
      { Raw queue watermarks and discarded inputs control fast pacing. Only
        fresh, sustained completion/queue evidence reduces the network target. }
      BitrateNetworkCongestionLevel := vclClear;
      if TransportPressureConfirmed(ChangeStatistics.TransportPressure, NowTick) then
        BitrateNetworkCongestionLevel := vclSevere;
      Log(llInfo, Format('Video transport pressure: bitrate %s, reason %s, '
        + 'window completion %d bit/s, queue residence %d ms, pending %d permille, '
        + 'bad windows %d, no progress %d ms',
        [VideoCongestionLevelName(BitrateNetworkCongestionLevel),
        TransportPressureReasonText(ChangeStatistics.TransportPressure.Reason),
        ChangeStatistics.TransportPressure.CompletionBitsPerSecond,
        ChangeStatistics.TransportPressure.QueueResidenceMilliseconds,
        ChangeStatistics.TransportPressure.PendingPermille,
        ChangeStatistics.TransportPressure.BadWindows,
        ChangeStatistics.TransportPressure.NoProgressMilliseconds]));
      AdaptationCongestionLevel := VideoBitrateCongestionLevel(
        BitrateNetworkCongestionLevel, BitrateSenderCongestionLevel);
      Parts.Changes.SetExternalCongestionLevel(ReceiverCongestionLevel);
      ChangeStatistics := Parts.Changes.Statistics;
      if ChangeStatistics.IdlePacingActive then
        PacingState := 'idle'
      else
        PacingState := 'active';
      if SenderBitrateRecoveryHealthy(RateStatisticsValid, RateStatistics,
        BitrateSenderCongestionLevel, BitrateNetworkCongestionLevel,
        ReceiverCongestionLevel, ReceiverFresh, BackpressureDroppedSinceLastSample) then
      begin
        if State.HealthySamples < 6 then
          Inc(State.HealthySamples);
      end
      else
        State.HealthySamples := 0;
      AllowStaticRecovery := ObserveStaticVideoRecovery(State.StaticRecoveryState,
        NowTick, EncodingStatistics.PicturesProduced,
        ChangeStatistics.LastChangedTick, SenderActivity.Idle,
        (SenderCongestionLevel = vclClear) and (ReceiverCongestionLevel = vclClear) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ChangeStatistics.ExternalCongestionLevel = vclClear) and
        (BackpressureDroppedSinceLastSample = 0) and
        (EncoderFramesReplacedSinceLastSample = 0) and
        (NativeEncoderDroppedSinceLastSample = 0) and
        (Parts.Session.PendingVideoBytes = 0) and State.RemoteVideoFeedbackAvailable and
        (State.RemoteVideoFeedbackReceivedTick > 0) and
        (NowTick >= State.RemoteVideoFeedbackReceivedTick) and
        (NowTick-State.RemoteVideoFeedbackReceivedTick <= 3000));
      { A rate interval may still contain motion although the final image is
        already delivered and idle. Do not inherit that active recovery streak. }
      AllowBitrateRecovery := ((State.HealthySamples >= 1) and not SenderActivity.Idle)
        or AllowStaticRecovery;
      Log(llInfo, Format('Video static refinement: armed %s, idle samples %d, '
        + 'eligible %s, refresh frames %d, remaining %d; one step after two healthy idle samples',
        [BoolToStr(State.StaticRecoveryState.Armed, True),
        State.StaticRecoveryState.IdleSamples, BoolToStr(AllowStaticRecovery, True),
        ChangeStatistics.QualityRefreshFrames, ChangeStatistics.QualityRefreshRemaining]));
      FeedbackAge := 0;
      if State.RemoteVideoFeedbackAvailable and
        (NowTick >= State.RemoteVideoFeedbackReceivedTick) then
        FeedbackAge := NowTick-State.RemoteVideoFeedbackReceivedTick;
      Log(llInfo, Format('Video quality eligibility: feedback available %s, age %d ms, '
        + 'last desktop change tick %d, observation tick %d, pending delivery %s, '
        + 'submitted/packet timestamp %d/%d, healthy motion samples %d',
        [BoolToStr(State.RemoteVideoFeedbackAvailable,True), FeedbackAge,
        ChangeStatistics.LastChangedTick,
        NowTick, BoolToStr(ChangeStatistics.DeliveryPending,True),
        EncodingStatistics.LastFrameTimestampMilliseconds,
        EncodingStatistics.LastPacketTimestampMilliseconds, State.HealthySamples]));
      Log(llInfo, FramePreparationStatisticsText(EncodingStatistics.Preparation));
      Log(llInfo, Format('Video latency: capture-to-output %d ms (max %d), ' +
        'capture call %d ms (max %d, backend %s, %d changes), ' +
        'encoder call %d ms (max %d), encoder queue age %d ms (max %d), ' +
        'QUIC pending %d bytes, transport completion window %d kbit/s, ' +
        'estimated queue %s (max %d ms), target %d bit/s (%d changes), ' +
        'resolution %dx%d (%d changes), capture pacing %d ms (%s), ' +
        'network/external pacing %s/%s, duplicate/backpressure/stale-encoder drops %d/%d/%d, ' +
        'key frames dynamic/rebuild %d/%d, ' +
        'bitrate dynamic/rebuild %d/%d, receiver-starved pacing %s',
        [EncodingStatistics.LastEncodeLatencyMilliseconds,
        EncodingStatistics.MaximumEncodeLatencyMilliseconds,
        VideoStatistics.LastCaptureCallMilliseconds,
        VideoStatistics.MaximumCaptureCallMilliseconds,
        VideoStatistics.BackendName,
        VideoStatistics.BackendChanges,
        LatestEncoderStatistics.LastEncoderCallMilliseconds,
        LatestEncoderStatistics.MaximumEncoderCallMilliseconds,
        LatestEncoderStatistics.LastQueueAgeMilliseconds,
        LatestEncoderStatistics.MaximumQueueAgeMilliseconds,
        Parts.Session.PendingVideoBytes,
        ChangeStatistics.QueueEstimate.CompletionBytesPerSecond * 8 div 1000,
        TransportQueueEstimateText(ChangeStatistics.QueueEstimate),
        ChangeStatistics.MaximumEstimatedTransportQueueDelayMilliseconds,
        EncodingStatistics.TargetBitrateBitsPerSecond,
        EncodingStatistics.BitrateReconfigurations,
        EncodingStatistics.ConfiguredWidth,
        EncodingStatistics.ConfiguredHeight,
        EncodingStatistics.ResolutionReconfigurations,
        VideoStatistics.CurrentFrameIntervalMilliseconds,
        PacingState,
        VideoCongestionLevelName(ChangeStatistics.CongestionLevel),
        VideoCongestionLevelName(ChangeStatistics.ExternalCongestionLevel),
        ChangeStatistics.DuplicateFramesDropped,
        BackpressureStatistics.FramesDropped,
        LatestEncoderStatistics.FramesReplaced,
        EncodingStatistics.DynamicKeyFrames,
        EncodingStatistics.KeyFrameReconfigurations,
        EncodingStatistics.DynamicBitrateChanges,
        EncodingStatistics.BitrateReconfigurations,
        BoolToStr(ChangeStatistics.ReceiverStarvedPacingActive, True)]));
      if Assigned(Parts.Rate) then
      begin
        AdaptationStatistics := Parts.Rate.Statistics;
        { Consult startup eligibility here too: the five-second deadline can
          precede the next flow tick while paired evidence is available. }
        Log(llInfo, Format('Video initial bitrate convergence: '
          + 'paired completion %d bit/s, qualifying windows %d, fast reductions %d',
          [ChangeStatistics.TransportPressure.ConvergenceCompletionBitsPerSecond,
          ChangeStatistics.TransportPressure.ConvergenceWindows,
          AdaptationStatistics.InitialConvergenceReductions]));
        if Parts.Rate.ObserveSessionAt(
          AdaptationCongestionLevel, BackpressureDroppedSinceLastSample,
          AllowBitrateRecovery, NowTick, StartTick,
          ChangeStatistics.TransportPressure, SenderActivity.Idle and AllowStaticRecovery,
          NewTargetBitrate) then
        begin
          Parts.Pipeline.RequestTargetBitrate(NewTargetBitrate);
          if Parts.Rate.Statistics.InitialConvergenceReductions >
            AdaptationStatistics.InitialConvergenceReductions then
            Log(llInfo, Format('Adaptive video startup: %d -> %d bit/s, '
              + 'elapsed %d ms, paired completion %d bit/s, qualifying windows %d; '
              + 'priority over ordinary reduction',
              [AdaptationStatistics.CurrentBitrateBitsPerSecond, NewTargetBitrate,
              NowTick - StartTick,
              ChangeStatistics.TransportPressure.ConvergenceCompletionBitsPerSecond,
              ChangeStatistics.TransportPressure.ConvergenceWindows]));
          if NewTargetBitrate > AdaptationStatistics.CurrentBitrateBitsPerSecond then
          begin
            ConsumeStaticVideoRecovery(State.StaticRecoveryState);
            if SenderActivity.Idle then
            begin
              Parts.Changes.RequestQualityRefresh;
              Log(llInfo, 'Static video quality recovery: one higher bitrate step, '
                + 'at most three refresh frames within five seconds');
            end;
          end;
          { The queue watermarks are a latency budget, so they follow the new
            drain rate. Leaving them at the previous byte sizes would let the
            standing queue grow in time exactly when the bitrate drops. }
          Parts.Changes.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
          if Assigned(Parts.Pressure) then
            Parts.Pressure.SetTargetBitrateBitsPerSecond(
              NewTargetBitrate);
          Log(llInfo, Format('Video bitrate adapted: %d -> %d bit/s ' +
            '(network %s, receiver %s, sender %s, bitrate sender %s, bitrate network %s)',
            [AdaptationStatistics.CurrentBitrateBitsPerSecond,
            NewTargetBitrate,
            VideoCongestionLevelName(ChangeStatistics.CongestionLevel),
            VideoCongestionLevelName(ReceiverCongestionLevel),
            VideoCongestionLevelName(SenderCongestionLevel),
            VideoCongestionLevelName(BitrateSenderCongestionLevel),
            VideoCongestionLevelName(BitrateNetworkCongestionLevel)]));
          if Assigned(Parts.Resolution) then
          begin
            ResolutionStatistics := Parts.Resolution.Statistics;
            if Parts.Resolution.Observe(NewTargetBitrate,
              ShouldReduceVideoResolution(ChangeStatistics.CongestionLevel,
              ReceiverCongestionLevel),
              NewMaximumWidth, NewMaximumHeight) then
            begin
              Parts.Pipeline.RequestMaximumDimensions(
                NewMaximumWidth, NewMaximumHeight);
              Log(llInfo, Format('Video resolution limit adapted: %dx%d -> '
                + '%dx%d (%s)',
                [ResolutionStatistics.CurrentMaximumWidth,
                ResolutionStatistics.CurrentMaximumHeight,
                NewMaximumWidth, NewMaximumHeight,
                VideoResolutionAdaptationLevelName(
                Parts.Resolution.Statistics.CurrentLevel)]));
            end;
          end;
        end;
      end;
      if Assigned(Parts.Rate) then
      begin
        if Parts.Rate.Statistics.SameRateRefinements >
          AdaptationStatistics.SameRateRefinements then
        begin
          ConsumeStaticVideoRecovery(State.StaticRecoveryState);
          Parts.Changes.RequestQualityRefresh;
          Log(llInfo, 'Static video quality recovery: same bitrate, '
            + 'at most three refresh frames; previous idle boost was followed by pressure');
        end;
        AdaptationStatistics := Parts.Rate.Statistics;
        Log(llInfo, Format('Video motion quality memory: static ceiling %d bit/s, '
          + 'pending boost base %d bit/s, rollbacks %d, same-rate refinements %d',
          [AdaptationStatistics.StaticBitrateCeiling, AdaptationStatistics.StaticBoostBase,
          AdaptationStatistics.StaticRollbacks, AdaptationStatistics.SameRateRefinements]));
      end;
      if RateStatisticsValid then
        Log(llInfo, Format('Video rate: capture %d.%d FPS, encoded ' +
          '%d.%d FPS, %s payload %d kbit/s, capture session %s',
          [RateStatistics.InputFramesPerSecondTenths div 10,
          RateStatistics.InputFramesPerSecondTenths mod 10,
          RateStatistics.OutputFramesPerSecondTenths div 10,
          RateStatistics.OutputFramesPerSecondTenths mod 10,
          NegotiatedVideoCodecName(Parts.Session.NegotiatedVideoCodec),
          RateStatistics.PayloadBitrateBitsPerSecond div 1000,
          SessionKind]));
      State.RateSnapshot := RateSnapshot;
      State.RateSnapshotValid := True;
end;
end.
