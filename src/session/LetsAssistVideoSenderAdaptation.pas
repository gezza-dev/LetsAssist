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
    LastReceiverCongestionLevel: TVideoCongestionLevel;
    LastPressureFramesEncoded: QWord;
    BitratePressureState: TSenderBitratePressureState;
    StaticRecoveryState: TStaticVideoRecoveryState;
    RemoteVideoFeedbackReceivedTick: QWord;
    RemoteVideoFeedback: TVideoReceiverFeedback;
    RemoteVideoFeedbackAvailable: Boolean;
    LastCaptureActivity: TCaptureActivityStatistics;
 end;
function ReceiverFeedbackCongestionLevel(const AFeedback:TVideoReceiverFeedback):TVideoCongestionLevel;
function MaximumCongestionLevel(ALeft,ARight:TVideoCongestionLevel):TVideoCongestionLevel;
procedure ApplyVideoSenderFeedback(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;const Feedback:TVideoReceiverFeedback;NowTick,ReceivedTick:QWord);
procedure ObserveVideoSenderFlow(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;Log:TVideoAdaptationLog);
procedure ObserveVideoSenderSample(var State:TVideoSenderAdaptationState;
 const Parts:TVideoSenderParts;NowTick,StartTick:QWord;
 const ProcessResourceStatistics:TProcessResourceStatistics;const SessionKind:string;Log:TVideoAdaptationLog);
implementation
uses LetsAssistTransportPressure, LetsAssistTransportQueueEstimate, LetsAssistVideoFramePreparation,
 LetsAssistVideoRecovery;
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
 Parts.Changes.SetExternalCongestionLevel(MaximumCongestionLevel(
  State.LastReceiverCongestionLevel,State.LastSenderCongestionLevel));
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
    FlowRateSnapshot.OutputFrames :=
      LatestEncoderStatistics.CumulativeFramesEncoded;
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
        'pacing %d -> %d ms, estimate window %d bytes/%d ms, no progress %d ms',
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
        ChangeStatistics.QueueEstimate.NoProgressMilliseconds]));
    State.FlowRateSnapshot := FlowRateSnapshot;
    State.FlowRateSnapshotValid := True;
    State.FlowTransportSnapshot := TransportStatistics;
    State.FlowTransportSnapshotValid := True;
    Log(llInfo, Format('Video startup admission: active %s, budget %d bytes, '
      + 'additional frame drops %d',
      [BoolToStr(BackpressureStatistics.StartupAdmissionActive, True),
      BackpressureStatistics.StartupAdmissionBudget,
      BackpressureStatistics.StartupAdmissionDrops]));
    { React while the paired transport evidence is still fresh. Ordinary
      adaptation/recovery keeps its five-second cadence below. }
    if Assigned(Parts.Rate) and
      (EncodingStatistics.FramesSubmitted > 0) then
    begin
      AdaptationStatistics := Parts.Rate.Statistics;
      if Parts.Rate.ObserveStartupFlow(TransportStatistics,
        VideoStatistics.FramesCaptured, LatestEncoderStatistics.CumulativeFramesEncoded,
        ChangeStatistics.IdlePacingActive,
        Parts.Rate.StartupReceiverReady(NowTick) and
        (State.LastSenderCongestionLevel = vclClear) and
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
  SenderCongestionLevel: TVideoCongestionLevel;
  BitrateSenderCongestionLevel: TVideoCongestionLevel;
  AdaptationCongestionLevel: TVideoCongestionLevel;
  BackpressureDroppedSinceLastSample: QWord;
  EncoderFramesReplacedSinceLastSample: QWord;
  NativeEncoderDroppedSinceLastSample: QWord;
  ResolutionStatistics: TVideoResolutionAdaptationStatistics;
  VideoStatistics: TCaptureWorkerStatistics;
  RateStatisticsValid: Boolean;
begin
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
      { Feed actual codec drops into the existing encoder pressure policy. }
      Inc(EncoderFramesReplacedSinceLastSample, NativeEncoderDroppedSinceLastSample);
      ReceiverCongestionLevel := vclClear;
      if State.RemoteVideoFeedbackAvailable then
        ReceiverCongestionLevel := ReceiverFeedbackCongestionLevel(
          State.RemoteVideoFeedback);
      State.LastReceiverCongestionLevel := ReceiverCongestionLevel;
      SenderCongestionLevel := LocalSenderCongestionLevel(
        LatestEncoderStatistics, State.LastPressureFramesEncoded, NowTick,
        EncoderFramesReplacedSinceLastSample,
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
      { Sender pressure is a local measurement tied to this sample, so it is
        carried forward for the faster receiver-report path to combine with. }
      State.LastSenderCongestionLevel := SenderCongestionLevel;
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
      Parts.Changes.SetExternalCongestionLevel(MaximumCongestionLevel(
        ReceiverCongestionLevel, SenderCongestionLevel));
      ChangeStatistics := Parts.Changes.Statistics;
      if ChangeStatistics.IdlePacingActive then
        PacingState := 'idle'
      else
        PacingState := 'active';
      { Calculate the current sender rate before applying a new adaptive
        target. The previous implementation decided recovery first and only
        then sampled the rate, allowing an encoder that had just slowed down
        to increase its bitrate again. }
      RateSnapshot := Default(TVideoRateSnapshot);
      RateSnapshot.TimestampMilliseconds := NowTick;
      RateSnapshot.InputFrames := VideoStatistics.FramesCaptured;
      RateSnapshot.OutputFrames :=
        LatestEncoderStatistics.CumulativeFramesEncoded;
      RateSnapshot.PayloadBytes := EncodingStatistics.BytesProduced;
      RateStatisticsValid := State.RateSnapshotValid and
        CalculateVideoRateStatistics(State.RateSnapshot, RateSnapshot,
        RateStatistics);
      if RateStatisticsValid and
        (RateStatistics.InputFramesPerSecondTenths > 0) and
        (RateStatistics.OutputFramesPerSecondTenths * 100 >=
        RateStatistics.InputFramesPerSecondTenths * 85) and
        (BackpressureDroppedSinceLastSample = 0) and
        (EncoderFramesReplacedSinceLastSample = 0) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ReceiverCongestionLevel = vclClear) and
        (SenderCongestionLevel = vclClear) then
      begin
        if State.HealthySamples < 6 then
          Inc(State.HealthySamples);
      end
      else
        State.HealthySamples := 0;
      AllowStaticRecovery := ObserveStaticVideoRecovery(State.StaticRecoveryState,
        NowTick, LatestEncoderStatistics.CumulativeFramesEncoded,
        ChangeStatistics.LastChangedTick, SenderActivity.Idle,
        (SenderCongestionLevel = vclClear) and (ReceiverCongestionLevel = vclClear) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ChangeStatistics.ExternalCongestionLevel = vclClear) and
        (BackpressureDroppedSinceLastSample = 0) and
        (EncoderFramesReplacedSinceLastSample = 0) and
        (Parts.Session.PendingVideoBytes = 0) and State.RemoteVideoFeedbackAvailable and
        (State.RemoteVideoFeedbackReceivedTick > 0) and
        (NowTick >= State.RemoteVideoFeedbackReceivedTick) and
        (NowTick-State.RemoteVideoFeedbackReceivedTick <= 3000));
      { A rate interval may still contain motion although the final image is
        already delivered and idle. Do not inherit that active recovery streak. }
      AllowBitrateRecovery := ((State.HealthySamples >= 1) and not SenderActivity.Idle)
        or AllowStaticRecovery;
      Log(llInfo, Format('Video static refinement: armed %s, idle samples %d, '
        + 'eligible %s, refresh frames %d, remaining %d',
        [BoolToStr(State.StaticRecoveryState.Armed, True),
        State.StaticRecoveryState.IdleSamples, BoolToStr(AllowStaticRecovery, True),
        ChangeStatistics.QualityRefreshFrames, ChangeStatistics.QualityRefreshRemaining]));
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
