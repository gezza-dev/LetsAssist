unit LetsAssistVideoEncodingPipeline;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistTransportIntf,
  LetsAssistTransportPressure,
  LetsAssistTransportQueueEstimate,
  LetsAssistVideoStartupAdmission,
  LetsAssistVideoProgressiveStartup,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoFramePreparation,
  SysUtils, Math;

const
  VIDEO_INITIAL_TARGET_BITRATE = 6000000;

type
  TVideoPendingBytesFunction = function: QWord of object;
  TVideoStaticRefreshReadyFunction = function: Boolean of object;
  TVideoTransportStatisticsFunction = function:
    TVideoTransportSendStatistics of object;

  TVideoQualityProfile = (
    vqpQuality,
    vqpBalanced,
    vqpDataSaver
  );

  TVideoProfileConfiguration = record
    MaxWidth: Cardinal;
    MaxHeight: Cardinal;
    FramesPerSecond: Cardinal;
    IdleFramesPerSecond: Cardinal;
    TargetBitrateBitsPerSecond: Cardinal;
  end;

  TVideoCongestionLevel = (
    vclClear,
    vclElevated,
    vclSevere
  );

  { Which rule decided that the machine being helped is under pressure.

    Named after what it observed rather than after the numbers it compared,
    because the numbers are what may have to change and a name that carries
    one of them would be wrong the moment it did. }
  TVideoReceiverCongestionReason = (
    { Nothing tripped. }
    vrcrClear,
    { Decoding almost nothing while frames die by the dozen. The one reading
      that means the decoder has stopped rather than that the desktop is
      still. }
    vrcrDecoderStalled,
    { Half a second of pictures waiting to be shown. }
    vrcrDisplayQueueSevere,
    { The machine has no processor left for anything. }
    vrcrProcessorSevere,
    { A third of what was decoded never reached the screen. }
    vrcrDisplayedFarBehindDecoded,
    { A quarter of a second queued, and half of it never shown. }
    vrcrQueueAndDisplayedBehind,
    { A quarter of a second of pictures waiting. }
    vrcrDisplayQueueElevated,
    { Little processor left. }
    vrcrProcessorElevated,
    { Frames dying steadily while most still arrive. }
    vrcrStaleFramesWhileKeepingUp,
    { A queue building and some of it never shown. }
    vrcrQueueWithFramesLost,
    { Frames dying with a queue behind them. }
    vrcrStaleFramesWithQueue,
    { The beginning of a stalled decoder, before enough frames have died to
      be certain. }
    vrcrStarvationOnset
  );

  { Queue watermarks expressed in bytes are only meaningful together with the
    rate that drains them. A fixed byte budget silently becomes a much longer
    stall once bitrate adaptation lowers the send rate, so the watermarks are
    derived from the current target bitrate and a latency budget instead. }
  TVideoQueueBudget = record
    ClearBytes: QWord;
    ElevatedBytes: QWord;
    SevereBytes: QWord;
    BackpressureBytes: QWord;
  end;

  TVideoRateSnapshot = record
    TimestampMilliseconds: QWord;
    InputFrames: QWord;
    OutputFrames: QWord;
    PayloadBytes: QWord;
  end;

  TVideoRateStatistics = record
    IntervalMilliseconds: QWord;
    InputFramesPerSecondTenths: QWord;
    OutputFramesPerSecondTenths: QWord;
    PayloadBitrateBitsPerSecond: QWord;
  end;

  TVideoBackpressureStatistics = record
    FramesForwarded: QWord;
    FramesDropped: QWord;
    MaximumPendingBytes: QWord;
    PendingBytesBudget: QWord;
    StartupAdmissionActive: Boolean;
    StartupAdmissionBudget, StartupAdmissionDrops: QWord;
    { What a drop looked like, rather than only how many there were.

      A count says frames were lost; it does not say whether they went one at
      a time over a long session or six together while one large frame drained
      off the wire. Those are different faults with different answers, and the
      0.3.180 session could not be told which it had. The longest run is the
      length of the worst obstruction, in frames; the pending bytes at a drop
      say by how much the queue was over its budget when it happened. }
    LongestDropRun: QWord;
    MaximumPendingBytesAtDrop: QWord;
  end;

  TVideoChangeStatistics = record
    TransportPressure: TTransportPressureStatistics;
    QueueEstimate: TTransportQueueEstimateStatistics;
    DeliveryPending: Boolean;
    LastChangedTick: QWord;
    FramesForwarded: QWord;
    DuplicateFramesDropped: QWord;
    PeriodicRefreshFrames: QWord;
    ForcedRefreshFrames: QWord;
    QualityRefreshFrames: QWord;
    QualityRefreshRemaining: Cardinal;
    PacingTransitions: QWord;
    IdlePacingActive: Boolean;
    RecommendedFrameIntervalMilliseconds: Cardinal;
    CongestionLevel: TVideoCongestionLevel;
    ExternalCongestionLevel: TVideoCongestionLevel;
    EncoderFrameIntervalMilliseconds: Cardinal;
    ActiveFrameIntervalMilliseconds: Cardinal;
    ReceiverStarvedPacingActive: Boolean;
    CongestionTransitions: QWord;
    MaximumPendingBytes: QWord;
    EstimatedTransportQueueDelayMilliseconds: QWord;
    MaximumEstimatedTransportQueueDelayMilliseconds: QWord;
    TargetFrameIntervalMilliseconds: Cardinal;
    QueueBudget: TVideoQueueBudget;
  end;

  TVideoBitrateAdaptationStatistics = record
    ProgressiveStartup: TProgressiveVideoStartup;
    CurrentBitrateBitsPerSecond: Cardinal;
    MinimumBitrateBitsPerSecond: Cardinal;
    MaximumBitrateBitsPerSecond: Cardinal;
    Reductions: QWord;
    Recoveries: QWord;
    CooldownSuppressions: QWord;
    InitialConvergenceReductions: QWord;
    StaticBitrateCeiling: Cardinal;
    StaticBoostBase: Cardinal;
    StaticRollbacks: QWord;
    SameRateRefinements: QWord;
    LastChangeTimestampMilliseconds: QWord;
  end;

  TVideoBitrateAdaptationController = class
  private
    FProgressiveStartup: TProgressiveVideoStartup;
    FClearSamples: Cardinal;
    FCurrentBitrateBitsPerSecond: Cardinal;
    FElevatedSamples: Cardinal;
    FDropSamples: Cardinal;
    FCooldownMilliseconds: QWord;
    FReductionCooldownMilliseconds: QWord;
    FCooldownSuppressions: QWord;
    FInitialConvergenceReductions: QWord;
    FStaticBitrateCeiling, FStaticBoostBase: Cardinal;
    FStaticRollbacks, FSameRateRefinements: QWord;
    FRecoveryWasStatic: Boolean;
    FHasChanged: Boolean;
    FLastChangeTimestampMilliseconds: QWord;
    FMinimumBitrateBitsPerSecond: Cardinal;
    FMaximumBitrateBitsPerSecond: Cardinal;
    FReductions: QWord;
    FRecoveries: QWord;
    function StartupTarget(const APressure: TTransportPressureStatistics;
      ANow, AStartTick: QWord): Cardinal;
  public
    constructor Create(AMaximumBitrateBitsPerSecond: Cardinal;
      AMinimumBitrateBitsPerSecond: Cardinal = 0;
      ACooldownMilliseconds: QWord = 20000;
      AProgressiveStartup: Boolean = False;
      AInitialBitrateBitsPerSecond: Cardinal = 0);
    function SetProfileLimits(AMaximum, AMinimum: Cardinal): Cardinal;
    function ObserveStartupFlow(const ATransport: TVideoTransportSendStatistics;
      ACaptured, AEncoded: QWord; AIdle, AHealthy, ABlocked: Boolean;
      ANow, AStart: QWord; out ANewBitrate: Cardinal): Boolean;
    procedure NoteStartupReceiverFeedback(ANow, AReceivedTick: QWord;
      AHealthy: Boolean);
    function StartupReceiverReady(ANow: QWord): Boolean;
    function Observe(ALevel: TVideoCongestionLevel;
      ADroppedFramesSinceLastSample: QWord; out ANewBitrateBitsPerSecond:
      Cardinal): Boolean; overload;
    function Observe(ALevel: TVideoCongestionLevel;
      ADroppedFramesSinceLastSample: QWord; AAllowRecovery: Boolean;
      out ANewBitrateBitsPerSecond: Cardinal): Boolean; overload;
    function ObserveAt(ALevel: TVideoCongestionLevel;
      ADroppedFramesSinceLastSample: QWord; AAllowRecovery: Boolean;
      ANowMilliseconds: QWord; out ANewBitrateBitsPerSecond: Cardinal;
      AAllowDropReduction: Boolean = True;
      AInitialNetworkTargetBitsPerSecond: Cardinal = 0;
      AStaticRecovery: Boolean = False): Boolean;
    function TryStartupConvergence(const APressure: TTransportPressureStatistics;
      ANow, AStartTick: QWord; out ANewBitrateBitsPerSecond: Cardinal): Boolean;
    function ObserveSessionAt(ALevel: TVideoCongestionLevel;
      ADroppedFrames: QWord; AAllowRecovery: Boolean; ANow, AStartTick: QWord;
      const APressure: TTransportPressureStatistics; AStaticRecovery: Boolean;
      out ANewBitrateBitsPerSecond: Cardinal): Boolean;
    function Statistics: TVideoBitrateAdaptationStatistics;
  end;

  TVideoResolutionAdaptationLevel = (
    vralFull,
    vralReduced,
    vralMinimum
  );

  TVideoResolutionAdaptationStatistics = record
    CurrentLevel: TVideoResolutionAdaptationLevel;
    CurrentMaximumWidth: Cardinal;
    CurrentMaximumHeight: Cardinal;
    Reductions: QWord;
    Recoveries: QWord;
  end;

  TVideoResolutionAdaptationController = class
  private
    FCurrentLevel: TVideoResolutionAdaptationLevel;
    FMaximumBitrateBitsPerSecond: Cardinal;
    FMaximumHeight: Cardinal;
    FMaximumWidth: Cardinal;
    FRecoveries: QWord;
    FReductions: QWord;
    procedure DimensionsForLevel(ALevel: TVideoResolutionAdaptationLevel;
      out AMaximumWidth, AMaximumHeight: Cardinal);
  public
    constructor Create(AMaximumWidth, AMaximumHeight,
      AMaximumBitrateBitsPerSecond: Cardinal);
    function Observe(ACurrentBitrateBitsPerSecond: Cardinal;
      out AMaximumWidth, AMaximumHeight: Cardinal): Boolean; overload;
    function Observe(ACurrentBitrateBitsPerSecond: Cardinal;
      AAllowReduction: Boolean; out AMaximumWidth,
      AMaximumHeight: Cardinal): Boolean; overload;
    function Statistics: TVideoResolutionAdaptationStatistics;
  end;

  TDesktopChangeVideoFrameSink = class(TInterfacedObject,
    ICaptureFrameSink, ICaptureFrameSinkLifecycle, ICapturePacingPolicy,
    ICaptureFrameSinkMaintenance)
  private
    FActiveFrameIntervalMilliseconds: Cardinal;
    FForceNextFrame: Boolean;
    FQualityRefreshRemaining: Cardinal;
    FQualityRefreshDue, FQualityRefreshExpiry: QWord;
    FStaticRefreshReady: TVideoStaticRefreshReadyFunction;
    FTransportPressure: TTransportPressureState;
    FPressureTargetBitrate: Cardinal;
    FHasPreviousFrame: Boolean;
    { One owned CPU copy or one immutable GPU snapshot, shared by duplicate
      detection, deferred admission and explicit refresh. Only the capture
      thread consumes/replaces it; request flags are protected by FLock. }
    FLatestFrame: TCaptureFrame;
    FDeliveryPending: Boolean;
    FDeliveryInProgress: Boolean;
    FIdleAfterMilliseconds: Cardinal;
    FIdleFrameIntervalMilliseconds: Cardinal;
    FIdlePacingActive: Boolean;
    FLastChangedTick: QWord;
    FLastForwardedTimestampMilliseconds: QWord;
    FLock: TRTLCriticalSection;
    FMaximumSilenceMilliseconds: Cardinal;
    FOutput: ICaptureFrameSink;
    FPendingBytes: TVideoPendingBytesFunction;
    FTransportStatistics: TVideoTransportStatisticsFunction;
    FQueueEstimate: TTransportQueueEstimateState;
    FCongestionCandidateLevel: TVideoCongestionLevel;
    FCongestionCandidateSinceTick: QWord;
    FCurrentPacingIntervalMilliseconds: Cardinal;
    FCongestionLevel: TVideoCongestionLevel;
    FExternalCongestionLevel: TVideoCongestionLevel;
    FEncoderFrameIntervalMilliseconds: Cardinal;
    FCurrentEncoderPacingIntervalMilliseconds: Cardinal;
    FExternalClearSamples: Cardinal;
    FExternalSevereSamples: Cardinal;
    FCongestionClearPendingBytes: QWord;
    FCongestionElevatedPendingBytes: QWord;
    FCongestionSeverePendingBytes: QWord;
    FStatistics: TVideoChangeStatistics;
    function FrameMatchesPrevious(const AFrame: TCaptureFrame): Boolean;
    procedure RememberFrame(const AFrame: TCaptureFrame);
    procedure DeliverLatestFrame(ATimestampMilliseconds: QWord);
  public
    constructor Create(const AOutput: ICaptureFrameSink;
      AMaximumSilenceMilliseconds: Cardinal;
      AActiveFramesPerSecond: Cardinal = 10;
      AIdleFramesPerSecond: Cardinal = 2;
      AIdleAfterMilliseconds: Cardinal = 1000;
      APendingBytes: TVideoPendingBytesFunction = nil;
      ACongestionClearPendingBytes: QWord = 32768;
      ACongestionElevatedPendingBytes: QWord = 65536;
      ACongestionSeverePendingBytes: QWord = 114688;
      ATransportStatistics: TVideoTransportStatisticsFunction = nil;
      AStaticRefreshReady: TVideoStaticRefreshReadyFunction = nil);
    destructor Destroy; override;
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure CaptureUnavailable;
    procedure ReleaseCaptureFrames;
    procedure SetProfileFrameRates(AActive, AIdle: Cardinal);
    procedure RequestRefreshFrame;
    procedure RequestQualityRefresh;
    procedure SetExternalCongestionLevel(ALevel: TVideoCongestionLevel);
    { Independent local service-cost floor; external means receiver only. }
    procedure SetEncoderFrameIntervalMilliseconds(AInterval: Cardinal);
    { Rescales the congestion watermarks to the latency budget of the current
      target bitrate. Without this the watermarks keep the byte size they had
      at the original bitrate and tolerate progressively longer queues. }
    procedure SetTargetBitrateBitsPerSecond(ABitrateBitsPerSecond: Cardinal);
    function RecommendedFrameIntervalMilliseconds: Cardinal;
    function Statistics: TVideoChangeStatistics;
  end;

  TVideoEncodingStatistics = record
    Preparation: TVideoFramePreparationStatistics;
    ConfiguredHeight: Cardinal;
    ConfiguredWidth: Cardinal;
    FramesSubmitted: QWord;
    PacketsProduced: QWord;
    { Encoded pictures only; codec configuration/EOS are not images. }
    PicturesProduced: QWord;
    BytesProduced: QWord;
    { How big the packets actually are, which nothing recorded until now.

      The queue that decides whether a captured frame is dropped is sized in
      bytes, and its floor at low bitrates carries a promise: that a single
      large key frame still fits. Whether it does was never measured - the
      totals above give an average over every packet, which is the one figure
      that cannot answer it. A key frame is the largest thing this produces
      and the only one the floor was chosen for. }
    KeyFramesProduced: QWord;
    KeyFrameBytesProduced: QWord;
    LargestKeyFrameBytes: QWord;
    LargestPacketBytes: QWord;
    LastFrameTimestampMilliseconds: QWord;
    LastPacketTimestampMilliseconds: QWord;
    InputCompletionKnown: Boolean;
    LastCompletedInputTimestamp: QWord;
    LastEncodeLatencyMilliseconds: QWord;
    MaximumEncodeLatencyMilliseconds: QWord;
    TargetBitrateBitsPerSecond: Cardinal;
    BitrateReconfigurations: QWord;
    KeyFrameRequests: QWord;
    KeyFrameReconfigurations: QWord;
    DynamicKeyFrames: QWord;
    DynamicBitrateChanges: QWord;
    ResolutionReconfigurations: QWord;
  end;

  TBackpressureVideoFrameSink = class(TInterfacedObject,
    ICaptureFrameSink, ICaptureFrameSinkLifecycle, ICaptureFrameSinkAdmission)
  private
    { How many frames have been dropped without one getting through since.
      Reset by the first frame that does. }
    FCurrentDropRun: QWord;
    FLock: TRTLCriticalSection;
    FMaximumPendingBytes: QWord;
    FOutput: ICaptureFrameSink;
    FPendingBytes: TVideoPendingBytesFunction;
    FStatistics: TVideoBackpressureStatistics;
    FStartupTransport: TVideoTransportStatisticsFunction;
    FStartupAdmission: TVideoStartupAdmissionState;
  public
    constructor Create(const AOutput: ICaptureFrameSink;
      APendingBytes: TVideoPendingBytesFunction; AMaximumPendingBytes: QWord;
      AStartupTransport: TVideoTransportStatisticsFunction = nil);
    destructor Destroy; override;
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    function TryConsumeFrame(const AFrame: TCaptureFrame): Boolean;
    { See TDesktopChangeVideoFrameSink.SetTargetBitrateBitsPerSecond. }
    procedure SetTargetBitrateBitsPerSecond(ABitrateBitsPerSecond: Cardinal);
    function Statistics: TVideoBackpressureStatistics;
  end;

  TVideoEncodingPipeline = class(TInterfacedObject, ICaptureFrameSink,
    ICaptureFrameSinkLifecycle, IEncodedVideoPacketSink)
  private
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FEncoder: IVideoEncoder;
    FFinished: Boolean;
    FLock: TRTLCriticalSection;
    FOutput: IEncodedVideoPacketSink;
    FStatistics: TVideoEncodingStatistics;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      const AConfiguration: TVideoEncoderConfiguration;
      const AOutput: IEncodedVideoPacketSink);
    destructor Destroy; override;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure Finish;
    function Statistics: TVideoEncodingStatistics;
  end;

  TAdaptiveVideoEncodingPipeline = class(TInterfacedObject,
    ICaptureFrameSink, ICaptureFrameSinkLifecycle, IEncodedVideoPacketSink)
  private
    FConfigurationOutput: IVideoEncoderConfigurationSink;
    FConfigured: Boolean;
    FEncoder: IVideoEncoder;
    FFinished: Boolean;
    FFramesPerSecond: Cardinal;
    FRequestedFramesPerSecond: Cardinal;
    FLock: TRTLCriticalSection;
    FMaximumHeight: Cardinal;
    FMaximumWidth: Cardinal;
    FRequestedMaximumHeight: Cardinal;
    FRequestedMaximumWidth: Cardinal;
    FFrameScaler: IVideoFrameScaler;
    FCodec: TVideoCodec;
    FOutput: IEncodedVideoPacketSink;
    FStatistics: TVideoEncodingStatistics;
    FTargetBitrateBitsPerSecond: Cardinal;
    FRequestedTargetBitrateBitsPerSecond: Cardinal;
    FKeyFrameRequestPending: Boolean;
    FEncoderRestartPending: Boolean;
    FBitrateChangePending: Cardinal;
    FCaptureSize: ICaptureOutputSizeControl;
    FRequestedEncoder: IVideoEncoder;
    FRequestedCodec: TVideoCodec;
    FSelectionRevision, FEncodingRevision, FCompletedRevision: Cardinal;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      const AConfigurationOutput: IVideoEncoderConfigurationSink;
      const AOutput: IEncodedVideoPacketSink; AFramesPerSecond,
      ATargetBitrateBitsPerSecond: Cardinal; AMaximumWidth: Cardinal = 1280;
      AMaximumHeight: Cardinal = 720; const AFrameScaler: IVideoFrameScaler = nil;
      ACodec: TVideoCodec = vcH264);
    destructor Destroy; override;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure Finish;
    function IsConfigured: Boolean;
    procedure AttachCaptureSizeControl(const Capture: IScreenCapture);
    procedure RequestEncoder(const Encoder: IVideoEncoder; Codec: TVideoCodec; Revision: Cardinal);
    function EncoderSelectionResult(out Revision: Cardinal; out ErrorText: string): Boolean;
    procedure RequestKeyFrame;
    procedure RequestEncoderRestart;
    procedure RequestMaximumDimensions(AMaximumWidth,
      AMaximumHeight: Cardinal);
    procedure RequestProfile(const AProfile: TVideoProfileConfiguration; ABitrate: Cardinal);
    procedure RequestTargetBitrate(ATargetBitrateBitsPerSecond: Cardinal);
    function ReadyForStaticRefresh: Boolean;
    function Statistics: TVideoEncodingStatistics;
  end;

function CalculateVideoRateStatistics(const APrevious, ACurrent:
  TVideoRateSnapshot; out AStatistics: TVideoRateStatistics): Boolean;
function VideoCongestionLevelName(ALevel: TVideoCongestionLevel): string;
function VideoReceiverCongestionLevel(ADisplayQueueMilliseconds,
  ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
  AStaleFramesReplaced, ACpuPercentTenths: QWord): TVideoCongestionLevel;
{ The same decision, and which rule made it.

  Nine conditions over five measurements decide whether the machine being
  helped is struggling, and the log recorded only the answer. That was enough
  for as long as the answer was believed; it stopped being enough when the
  0.3.179 session showed the receiver reporting elevated pressure in ten
  samples out of thirteen while the sender's own network measurement stayed
  clear throughout, and the bitrate came down six times on the strength of it.
  Whether those thresholds are right for a screen with something moving on it
  cannot be argued from the answer alone - it needs to be known which of them
  is speaking.

  Several conditions can hold at once. What is reported is the first that
  matched, in the order they are tested, which is also the order that decides
  the level. }
function VideoReceiverCongestionLevelWithReason(ADisplayQueueMilliseconds,
  ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
  AStaleFramesReplaced, ACpuPercentTenths: QWord;
  out AReason: TVideoReceiverCongestionReason): TVideoCongestionLevel;
{ For the log: a few words rather than an identifier. }
function VideoReceiverCongestionReasonName(
  AReason: TVideoReceiverCongestionReason): string;
function VideoBitrateCongestionLevel(ANetworkLevel,
  ASenderLevel: TVideoCongestionLevel): TVideoCongestionLevel;
function ShouldReduceVideoResolution(ANetworkLevel,
  AReceiverLevel: TVideoCongestionLevel): Boolean;
function VideoResolutionAdaptationLevelName(
  ALevel: TVideoResolutionAdaptationLevel): string;
function VideoQualityProfileName(AProfile: TVideoQualityProfile): string;
function VideoQualityProfileConfiguration(AProfile: TVideoQualityProfile):
  TVideoProfileConfiguration;
function VideoQueueBudgetBytes(ABitrateBitsPerSecond: Cardinal;
  ABudgetMilliseconds, AMinimumBytes, AMaximumBytes: QWord): QWord;
function VideoQueueBudgetForBitrate(
  ABitrateBitsPerSecond: Cardinal): TVideoQueueBudget;

implementation

const
  VIDEO_DIMENSION_ALIGNMENT = 16;
  { Latency budgets, in milliseconds of queued video at the current target
    bitrate. The backpressure budget stays above the severe watermark so the
    severe level remains reachable before frames start being dropped. }
  VIDEO_QUEUE_CLEAR_BUDGET_MS = 60;
  VIDEO_QUEUE_ELEVATED_BUDGET_MS = 120;
  VIDEO_QUEUE_SEVERE_BUDGET_MS = 200;
  VIDEO_QUEUE_BACKPRESSURE_BUDGET_MS = 300;
  { Absolute guards. The minimums keep a single large key frame admissible at
    low bitrates; the maximums keep the queue bounded at high bitrates. }
  VIDEO_QUEUE_CLEAR_MINIMUM_BYTES = 16 * 1024;
  VIDEO_QUEUE_ELEVATED_MINIMUM_BYTES = 32 * 1024;
  VIDEO_QUEUE_SEVERE_MINIMUM_BYTES = 48 * 1024;
  VIDEO_QUEUE_BACKPRESSURE_MINIMUM_BYTES = 96 * 1024;
  VIDEO_QUEUE_CLEAR_MAXIMUM_BYTES = 96 * 1024;
  VIDEO_QUEUE_ELEVATED_MAXIMUM_BYTES = 192 * 1024;
  VIDEO_QUEUE_SEVERE_MAXIMUM_BYTES = 320 * 1024;
  VIDEO_QUEUE_BACKPRESSURE_MAXIMUM_BYTES = 512 * 1024;
  { A receiver that keeps losing frames cannot be rescued by the 55 ms cap:
    that is still about 18 FPS, and a machine falling back to software decode
    of a high-resolution desktop manages appreciably less. This deeper step is
    reserved for receiver pressure that persists, so a transient burst does
    not drag capture down. }
  VIDEO_RECEIVER_STARVED_INTERVAL_MS = 75;
  VIDEO_RECEIVER_STARVED_SAMPLES = 3;

function VideoQueueBudgetBytes(ABitrateBitsPerSecond: Cardinal;
  ABudgetMilliseconds, AMinimumBytes, AMaximumBytes: QWord): QWord;
begin
  { bytes = bits per second * milliseconds / (8 bits * 1000 milliseconds) }
  Result := (QWord(ABitrateBitsPerSecond) * ABudgetMilliseconds) div 8000;
  if Result < AMinimumBytes then
    Result := AMinimumBytes;
  if Result > AMaximumBytes then
    Result := AMaximumBytes;
end;

function VideoQueueBudgetForBitrate(
  ABitrateBitsPerSecond: Cardinal): TVideoQueueBudget;
begin
  Result.ClearBytes := VideoQueueBudgetBytes(ABitrateBitsPerSecond,
    VIDEO_QUEUE_CLEAR_BUDGET_MS, VIDEO_QUEUE_CLEAR_MINIMUM_BYTES,
    VIDEO_QUEUE_CLEAR_MAXIMUM_BYTES);
  Result.ElevatedBytes := VideoQueueBudgetBytes(ABitrateBitsPerSecond,
    VIDEO_QUEUE_ELEVATED_BUDGET_MS, VIDEO_QUEUE_ELEVATED_MINIMUM_BYTES,
    VIDEO_QUEUE_ELEVATED_MAXIMUM_BYTES);
  Result.SevereBytes := VideoQueueBudgetBytes(ABitrateBitsPerSecond,
    VIDEO_QUEUE_SEVERE_BUDGET_MS, VIDEO_QUEUE_SEVERE_MINIMUM_BYTES,
    VIDEO_QUEUE_SEVERE_MAXIMUM_BYTES);
  Result.BackpressureBytes := VideoQueueBudgetBytes(ABitrateBitsPerSecond,
    VIDEO_QUEUE_BACKPRESSURE_BUDGET_MS,
    VIDEO_QUEUE_BACKPRESSURE_MINIMUM_BYTES,
    VIDEO_QUEUE_BACKPRESSURE_MAXIMUM_BYTES);
  { The watermarks must stay strictly ordered whatever the clamps did. }
  if Result.ElevatedBytes <= Result.ClearBytes then
    Result.ElevatedBytes := Result.ClearBytes + 1;
  if Result.SevereBytes <= Result.ElevatedBytes then
    Result.SevereBytes := Result.ElevatedBytes + 1;
  if Result.BackpressureBytes <= Result.SevereBytes then
    Result.BackpressureBytes := Result.SevereBytes + 1;
end;

function ScaledRate(AValue, AScale, AIntervalMilliseconds: QWord): QWord;
begin
  if (AValue = 0) or (AIntervalMilliseconds = 0) then
    Exit(0);
  if AValue > High(QWord) div AScale then
    Exit(High(QWord));
  Result := (AValue * AScale) div AIntervalMilliseconds;
end;

function CalculateVideoRateStatistics(const APrevious, ACurrent:
  TVideoRateSnapshot; out AStatistics: TVideoRateStatistics): Boolean;
var
  InputDelta: QWord;
  OutputDelta: QWord;
  PayloadDelta: QWord;
begin
  AStatistics := Default(TVideoRateStatistics);
  Result := (ACurrent.TimestampMilliseconds >
    APrevious.TimestampMilliseconds) and
    (ACurrent.InputFrames >= APrevious.InputFrames) and
    (ACurrent.OutputFrames >= APrevious.OutputFrames) and
    (ACurrent.PayloadBytes >= APrevious.PayloadBytes);
  if not Result then
    Exit;
  AStatistics.IntervalMilliseconds := ACurrent.TimestampMilliseconds -
    APrevious.TimestampMilliseconds;
  InputDelta := ACurrent.InputFrames - APrevious.InputFrames;
  OutputDelta := ACurrent.OutputFrames - APrevious.OutputFrames;
  PayloadDelta := ACurrent.PayloadBytes - APrevious.PayloadBytes;
  AStatistics.InputFramesPerSecondTenths := ScaledRate(InputDelta, 10000,
    AStatistics.IntervalMilliseconds);
  AStatistics.OutputFramesPerSecondTenths := ScaledRate(OutputDelta, 10000,
    AStatistics.IntervalMilliseconds);
  AStatistics.PayloadBitrateBitsPerSecond := ScaledRate(PayloadDelta, 8000,
    AStatistics.IntervalMilliseconds);
end;

function VideoCongestionLevelName(ALevel: TVideoCongestionLevel): string;
begin
  case ALevel of
    vclClear: Result := 'clear';
    vclElevated: Result := 'elevated';
    vclSevere: Result := 'severe';
  else
    Result := 'unknown';
  end;
end;

function VideoReceiverCongestionLevel(ADisplayQueueMilliseconds,
  ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
  AStaleFramesReplaced, ACpuPercentTenths: QWord): TVideoCongestionLevel;
var
  Reason: TVideoReceiverCongestionReason;
begin
  { Kept as it was, and now a wrapper: every caller that needs only the answer
    takes it from the one place that decides, so the two cannot come to
    disagree. }
  Result := VideoReceiverCongestionLevelWithReason(ADisplayQueueMilliseconds,
    ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
    AStaleFramesReplaced, ACpuPercentTenths, Reason);
end;

function VideoReceiverCongestionReasonName(
  AReason: TVideoReceiverCongestionReason): string;
begin
  case AReason of
    vrcrDecoderStalled: Result := 'the decoder has stopped';
    vrcrDisplayQueueSevere: Result := 'half a second of pictures waiting';
    vrcrProcessorSevere: Result := 'no processor left';
    vrcrDisplayedFarBehindDecoded:
      Result := 'a third of the decoded frames never shown';
    vrcrQueueAndDisplayedBehind:
      Result := 'a queue building and half of it never shown';
    vrcrDisplayQueueElevated:
      Result := 'a quarter of a second of pictures waiting';
    vrcrProcessorElevated: Result := 'little processor left';
    vrcrStaleFramesWhileKeepingUp:
      Result := 'frames dying while most still arrive';
    vrcrQueueWithFramesLost:
      Result := 'a queue building with frames lost from it';
    vrcrStaleFramesWithQueue:
      Result := 'frames dying with a queue behind them';
    vrcrStarvationOnset: Result := 'the onset of a stalled decoder';
  else
    Result := 'nothing tripped';
  end;
end;

{ The same chain the level has always used, tested one condition at a time so
  that the one which decided can be named. The order is the order it was
  written in, and it has to stay so: the conditions overlap, and reordering
  them would change which is reported even where it could not change the
  level. }
function VideoReceiverCongestionLevelWithReason(ADisplayQueueMilliseconds,
  ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
  AStaleFramesReplaced, ACpuPercentTenths: QWord;
  out AReason: TVideoReceiverCongestionReason): TVideoCongestionLevel;

  function Severe(AReasonValue: TVideoReceiverCongestionReason):
    TVideoCongestionLevel;
  begin
    AReason := AReasonValue;
    Result := vclSevere;
  end;

  function Elevated(AReasonValue: TVideoReceiverCongestionReason):
    TVideoCongestionLevel;
  begin
    AReason := AReasonValue;
    Result := vclElevated;
  end;

begin
  AReason := vrcrClear;
  { A receiver whose decoder has stopped delivering is the most severe
    distress there is, and every rule below is blind to it: they all require a
    minimum decoded rate before any ratio can trip, so a report of zero
    decoded frames falls through all of them and reads as perfect health. The
    0.3.88 session showed the consequence - fourteen consecutive seconds of
    "0.0/0.0 FPS, stale 22" answered by no pacing and no bitrate change at all.

    The queue reading cannot rescue it either: it comes back at a healthy
    15 ms precisely *because* the decoder had just discarded its backlog, so
    the overflow handling erases the very evidence these rules look for.

    What distinguishes a stalled receiver from an idle one is not the decoded
    rate but whether frames are arriving and dying. On an idle desktop the
    sender drops duplicates, nothing arrives and nothing goes stale; a stalled
    decoder discards frames by the dozen while decoding none. }
  if (ADecodedFramesPerSecondTenths < 50) and
    (AStaleFramesReplaced >= 10) then
    Exit(Severe(vrcrDecoderStalled));
  if ADisplayQueueMilliseconds >= 500 then
    Exit(Severe(vrcrDisplayQueueSevere));
  if ACpuPercentTenths >= 950 then
    Exit(Severe(vrcrProcessorSevere));
  if (AStaleFramesReplaced >= 15) and
    (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayedFramesPerSecondTenths * 3 <
    ADecodedFramesPerSecondTenths * 2) then
    Exit(Severe(vrcrDisplayedFarBehindDecoded));
  if (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayQueueMilliseconds >= 250) and
    (ADisplayedFramesPerSecondTenths * 2 <
    ADecodedFramesPerSecondTenths) then
    Exit(Severe(vrcrQueueAndDisplayedBehind));

  if ADisplayQueueMilliseconds >= 250 then
    Exit(Elevated(vrcrDisplayQueueElevated));
  if ACpuPercentTenths >= 850 then
    Exit(Elevated(vrcrProcessorElevated));
  if (AStaleFramesReplaced >= 5) and
    (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayedFramesPerSecondTenths * 4 <
    ADecodedFramesPerSecondTenths * 3) then
    Exit(Elevated(vrcrStaleFramesWhileKeepingUp));
  if (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayQueueMilliseconds >= 150) and
    (ADisplayedFramesPerSecondTenths * 4 <
    ADecodedFramesPerSecondTenths * 3) then
    Exit(Elevated(vrcrQueueWithFramesLost));
  if (AStaleFramesReplaced >= 5) and
    (ADisplayQueueMilliseconds >= 100) then
    Exit(Elevated(vrcrStaleFramesWithQueue));
  { The onset of the same starvation, before enough frames have died to be
    unambiguous. }
  if (ADecodedFramesPerSecondTenths < 50) and
    (AStaleFramesReplaced >= 5) then
    Exit(Elevated(vrcrStarvationOnset));

  AReason := vrcrClear;
  Result := vclClear;
end;

function VideoBitrateCongestionLevel(ANetworkLevel,
  ASenderLevel: TVideoCongestionLevel): TVideoCongestionLevel;
begin
  if Ord(ANetworkLevel) >= Ord(ASenderLevel) then
    Result := ANetworkLevel
  else
    Result := ASenderLevel;
end;

function ShouldReduceVideoResolution(ANetworkLevel,
  AReceiverLevel: TVideoCongestionLevel): Boolean;
begin
  Result := (ANetworkLevel = vclSevere) and
    (AReceiverLevel = vclSevere);
end;

function VideoResolutionAdaptationLevelName(
  ALevel: TVideoResolutionAdaptationLevel): string;
begin
  case ALevel of
    vralFull: Result := 'full';
    vralReduced: Result := 'reduced';
    vralMinimum: Result := 'minimum';
  else
    Result := 'unknown';
  end;
end;

function VideoQualityProfileName(AProfile: TVideoQualityProfile): string;
begin
  case AProfile of
    vqpQuality: Result := 'Quality';
    vqpBalanced: Result := 'Balanced';
    vqpDataSaver: Result := 'Data saver';
  else
    Result := 'Balanced';
  end;
end;

function VideoQualityProfileConfiguration(AProfile: TVideoQualityProfile):
  TVideoProfileConfiguration;
begin
  Result := Default(TVideoProfileConfiguration);
  case AProfile of
    vqpQuality:
      begin
        Result.MaxWidth := 2560;
        Result.MaxHeight := 1440;
        Result.FramesPerSecond := 60;
        Result.IdleFramesPerSecond := 10;
        Result.TargetBitrateBitsPerSecond := 8000000;
      end;
    vqpDataSaver:
      begin
        Result.MaxWidth := 1280;
        Result.MaxHeight := 720;
        Result.FramesPerSecond := 12;
        Result.IdleFramesPerSecond := 5;
        Result.TargetBitrateBitsPerSecond := 2000000;
      end;
  else
    Result.MaxWidth := 1920;
    Result.MaxHeight := 1200;
    Result.FramesPerSecond := 30;
    Result.IdleFramesPerSecond := 8;
    Result.TargetBitrateBitsPerSecond := 5000000;
  end;
end;

constructor TVideoBitrateAdaptationController.Create(
  AMaximumBitrateBitsPerSecond: Cardinal;
  AMinimumBitrateBitsPerSecond: Cardinal; ACooldownMilliseconds: QWord;
  AProgressiveStartup: Boolean; AInitialBitrateBitsPerSecond: Cardinal);
begin
  inherited Create;
  if AMaximumBitrateBitsPerSecond = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Maximum adaptive video bitrate must be non-zero');
  if AMinimumBitrateBitsPerSecond = 0 then
    AMinimumBitrateBitsPerSecond := AMaximumBitrateBitsPerSecond div 4;
  if (AMinimumBitrateBitsPerSecond = 0) or
    (AMinimumBitrateBitsPerSecond > AMaximumBitrateBitsPerSecond) then
    raise EArgumentOutOfRangeException.Create(
      'Minimum adaptive video bitrate is invalid');
  FMaximumBitrateBitsPerSecond := AMaximumBitrateBitsPerSecond;
  FMinimumBitrateBitsPerSecond := AMinimumBitrateBitsPerSecond;
  FCurrentBitrateBitsPerSecond := AMaximumBitrateBitsPerSecond;
  FProgressiveStartup.Enabled := AProgressiveStartup;
  if AProgressiveStartup then
  begin
    FCurrentBitrateBitsPerSecond := AMinimumBitrateBitsPerSecond;
    { An explicit session target improves the first static picture, without
      changing the profile ceiling or the floor used under congestion. Zero
      retains floor-start behavior for callers exercising that policy. }
    if AInitialBitrateBitsPerSecond > 0 then
      FCurrentBitrateBitsPerSecond := Max(AMinimumBitrateBitsPerSecond,
        Min(AMaximumBitrateBitsPerSecond, AInitialBitrateBitsPerSecond));
  end;
  FCooldownMilliseconds := ACooldownMilliseconds;
  { Reductions must react to a sustained transport burst faster than the
    recovery path is allowed to climb again. Keep the public cooldown as the
    conservative recovery interval, while capping repeated reductions at
    five seconds so a prolonged queue can drain before the next sample. }
  if ACooldownMilliseconds > 5000 then
    FReductionCooldownMilliseconds := 5000
  else
    FReductionCooldownMilliseconds := ACooldownMilliseconds;
end;

function TVideoBitrateAdaptationController.SetProfileLimits(AMaximum, AMinimum: Cardinal): Cardinal;
begin
  if (AMinimum = 0) or (AMaximum < AMinimum) then
    raise EArgumentOutOfRangeException.Create('Invalid video profile bitrate limits');
  FMaximumBitrateBitsPerSecond := AMaximum;
  FMinimumBitrateBitsPerSecond := AMinimum;
  FCurrentBitrateBitsPerSecond := Min(FCurrentBitrateBitsPerSecond, AMaximum);
  { Do not force a bandwidth jump when the user raises the quality ceiling. }
  FMinimumBitrateBitsPerSecond := Min(AMinimum, FCurrentBitrateBitsPerSecond);
  FStaticBitrateCeiling := 0; FStaticBoostBase := 0; FRecoveryWasStatic := False;
  FClearSamples := 0; FElevatedSamples := 0; FDropSamples := 0;
  Result := FCurrentBitrateBitsPerSecond;
end;
function TVideoBitrateAdaptationController.ObserveStartupFlow(
  const ATransport: TVideoTransportSendStatistics; ACaptured, AEncoded: QWord;
  AIdle, AHealthy, ABlocked: Boolean; ANow, AStart: QWord;
  out ANewBitrate: Cardinal): Boolean;
begin
  ANewBitrate := ObserveProgressiveVideoStartup(FProgressiveStartup,
    ANow, AStart, ATransport.SubmittedBytes, ATransport.CompletedBytes,
    ACaptured, AEncoded, ATransport.PendingBytes, AIdle, AHealthy, ABlocked,
    FCurrentBitrateBitsPerSecond, FMinimumBitrateBitsPerSecond,
    FMaximumBitrateBitsPerSecond);
  Result := ANewBitrate <> FCurrentBitrateBitsPerSecond;
  if not Result then Exit;
  if ANewBitrate > FCurrentBitrateBitsPerSecond then Inc(FRecoveries)
  else Inc(FReductions);
  FCurrentBitrateBitsPerSecond := ANewBitrate;
  FHasChanged := True;
  FLastChangeTimestampMilliseconds := ANow;
  FClearSamples := 0; FElevatedSamples := 0; FDropSamples := 0;
end;

procedure TVideoBitrateAdaptationController.NoteStartupReceiverFeedback(
  ANow, AReceivedTick: QWord; AHealthy: Boolean);
begin
  NoteProgressiveReceiverFeedback(FProgressiveStartup, ANow, AReceivedTick, AHealthy);
end;

function TVideoBitrateAdaptationController.StartupReceiverReady(ANow: QWord): Boolean;
begin
  Result := ProgressiveReceiverReady(FProgressiveStartup, ANow);
end;

function TVideoBitrateAdaptationController.Observe(
  ALevel: TVideoCongestionLevel; ADroppedFramesSinceLastSample: QWord;
  out ANewBitrateBitsPerSecond: Cardinal): Boolean;
begin
  Result := ObserveAt(ALevel, ADroppedFramesSinceLastSample, True,
    GetTickCount64, ANewBitrateBitsPerSecond);
end;

function TVideoBitrateAdaptationController.Observe(
  ALevel: TVideoCongestionLevel; ADroppedFramesSinceLastSample: QWord;
  AAllowRecovery: Boolean; out ANewBitrateBitsPerSecond: Cardinal): Boolean;
begin
  Result := ObserveAt(ALevel, ADroppedFramesSinceLastSample, AAllowRecovery,
    GetTickCount64, ANewBitrateBitsPerSecond);
end;

function TVideoBitrateAdaptationController.ObserveAt(
  ALevel: TVideoCongestionLevel; ADroppedFramesSinceLastSample: QWord;
  AAllowRecovery: Boolean; ANowMilliseconds: QWord;
  out ANewBitrateBitsPerSecond: Cardinal; AAllowDropReduction: Boolean;
  AInitialNetworkTargetBitsPerSecond: Cardinal; AStaticRecovery: Boolean): Boolean;
var
  Candidate: Cardinal;
  NetworkCandidate: Cardinal;
  Previous: Cardinal;
  ReduceNow: Boolean;
  RecoverNow: Boolean;
  CooldownElapsed: Boolean;
begin
  Previous := FCurrentBitrateBitsPerSecond;
  ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  ReduceNow := False;
  RecoverNow := False;
  { Progressive exploration owns growth until it ends; ordinary pressure
    reductions remain available and terminate it on an actual change. }
  if FProgressiveStartup.Enabled and not FProgressiveStartup.Finished then
    AAllowRecovery := False;
  case ALevel of
    vclClear:
      begin
        FElevatedSamples := 0;
        if AAllowRecovery then
        begin
          { Idle observations cannot establish that a motion rate works. }
          if FRecoveryWasStatic <> AStaticRecovery then FClearSamples := 0;
          FRecoveryWasStatic := AStaticRecovery;
          Inc(FClearSamples);
          if (FClearSamples >= 6) and not AStaticRecovery and
            (ADroppedFramesSinceLastSample = 0) then
          begin
            FStaticBoostBase := 0;
            if (FStaticBitrateCeiling > 0) and
              (FCurrentBitrateBitsPerSecond > FStaticBitrateCeiling) then
              FStaticBitrateCeiling := FCurrentBitrateBitsPerSecond;
          end;
        end
        else
          FClearSamples := 0;
        { Static eligibility already requires two fresh healthy idle windows in
          ObserveStaticVideoRecovery. Do not require six more motion samples. }
        RecoverNow := AAllowRecovery and (AStaticRecovery or (FClearSamples >= 6)) and
          (FCurrentBitrateBitsPerSecond < FMaximumBitrateBitsPerSecond);
      end;
    vclElevated:
      begin
        FClearSamples := 0;
        Inc(FElevatedSamples);
        ReduceNow := FElevatedSamples >= 2;
      end;
    vclSevere:
      begin
        FClearSamples := 0;
        FElevatedSamples := 0;
        ReduceNow := True;
      end;
  end;
  if ADroppedFramesSinceLastSample > 0 then
  begin
    FClearSamples := 0;
    RecoverNow := False;
    Inc(FDropSamples);
    { Legacy callers may use drops as their only pressure signal. The live
      session requires confirmed transport evidence instead, but drops must
      still cancel recovery, including its sixth clear sample. }
    ReduceNow := ReduceNow or (AAllowDropReduction and
      ((ADroppedFramesSinceLastSample >= 4) or (FDropSamples >= 2)));
  end
  else
    FDropSamples := 0;
  if ReduceNow then
    CooldownElapsed := (not FHasChanged) or
      (FReductionCooldownMilliseconds = 0) or
      ((ANowMilliseconds >= FLastChangeTimestampMilliseconds) and
      (ANowMilliseconds - FLastChangeTimestampMilliseconds >=
      FReductionCooldownMilliseconds))
  else if RecoverNow and AStaticRecovery then
    { A single armed idle opportunity has its own ~10s confirmation. The
      motion cooldown must not extend it; reduction safety stays unchanged. }
    CooldownElapsed := True
  else
    CooldownElapsed := (not FHasChanged) or (FCooldownMilliseconds = 0) or
      ((ANowMilliseconds >= FLastChangeTimestampMilliseconds) and
      (ANowMilliseconds - FLastChangeTimestampMilliseconds >=
      FCooldownMilliseconds));
  if (ReduceNow or RecoverNow) and not CooldownElapsed then
  begin
    Inc(FCooldownSuppressions);
    ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
    Exit(False);
  end;
  if ReduceNow and
    (FCurrentBitrateBitsPerSecond > FMinimumBitrateBitsPerSecond) then
  begin
    Candidate := FCurrentBitrateBitsPerSecond -
      FCurrentBitrateBitsPerSecond div 4;
    if Candidate < FMinimumBitrateBitsPerSecond then
      Candidate := FMinimumBitrateBitsPerSecond;
    { One fast initial network adjustment before any recovery. Later motion
      after idle refinement retains the existing policy. Local pressure and
      no-progress-only callers provide no network rate and use the normal cut. }
    if (ALevel = vclSevere) and (FInitialConvergenceReductions = 0) and
      (FRecoveries = 0) and (AInitialNetworkTargetBitsPerSecond > 0) then
    begin
      NetworkCandidate := AInitialNetworkTargetBitsPerSecond;
      if NetworkCandidate < FMinimumBitrateBitsPerSecond then
        NetworkCandidate := FMinimumBitrateBitsPerSecond;
      if NetworkCandidate < Candidate then
      begin
        Candidate := NetworkCandidate;
        Inc(FInitialConvergenceReductions);
      end;
    end;
    if FStaticBoostBase > 0 then
    begin
      { Confirmed pressure rejected the last idle boost. Return to its base
        in one existing reduction opportunity; never raise a stronger cut. }
      if Candidate > FStaticBoostBase then Candidate := FStaticBoostBase;
      FStaticBitrateCeiling := Candidate;
      FStaticBoostBase := 0;
      Inc(FStaticRollbacks);
    end
    else if (FStaticBitrateCeiling > 0) and (Candidate < FStaticBitrateCeiling) then
      FStaticBitrateCeiling := Candidate;
    FCurrentBitrateBitsPerSecond := Candidate;
    FElevatedSamples := 0;
    FClearSamples := 0;
    Inc(FReductions);
    FHasChanged := True;
    FLastChangeTimestampMilliseconds := ANowMilliseconds;
  end
  else if RecoverNow then
  begin
    Candidate := FCurrentBitrateBitsPerSecond +
      FMaximumBitrateBitsPerSecond div 10;
    if (Candidate < FCurrentBitrateBitsPerSecond) or
      (Candidate > FMaximumBitrateBitsPerSecond) then
      Candidate := FMaximumBitrateBitsPerSecond;
    if AStaticRecovery and (FStaticBitrateCeiling > 0) and
      (Candidate > FStaticBitrateCeiling) then
    begin
      { The GUI consumes the same one-shot idle opportunity and sends the
        bounded refinement train without reconfiguring or resetting queues. }
      Inc(FSameRateRefinements);
      FClearSamples := 0;
      Exit(False);
    end;
    if AStaticRecovery then FStaticBoostBase := FCurrentBitrateBitsPerSecond;
    FCurrentBitrateBitsPerSecond := Candidate;
    FClearSamples := 0;
    Inc(FRecoveries);
    FHasChanged := True;
    FLastChangeTimestampMilliseconds := ANowMilliseconds;
  end;
  ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  Result := ANewBitrateBitsPerSecond <> Previous;
  if Result and FProgressiveStartup.Enabled then
    FProgressiveStartup.Finished := True;
end;

function TVideoBitrateAdaptationController.StartupTarget(
  const APressure: TTransportPressureStatistics; ANow, AStartTick: QWord): Cardinal;
var Candidate, Ordinary: Cardinal;
begin
  Result := 0;
  if FProgressiveStartup.Enabled then Exit;
  { This faster observation path must never collect recovery/drop samples or
    spend its one-shot allowance after startup or after an idle recovery. }
  if (AStartTick = 0) or (ANow < AStartTick) or
    (ANow - AStartTick > 60000) or (FRecoveries > 0) or
    (FInitialConvergenceReductions > 0) then Exit;
  Candidate := InitialTransportBitrateTarget(APressure, ANow,
    FCurrentBitrateBitsPerSecond);
  if Candidate = 0 then Exit;
  if Candidate < FMinimumBitrateBitsPerSecond then
    Candidate := FMinimumBitrateBitsPerSecond;
  Ordinary := FCurrentBitrateBitsPerSecond - FCurrentBitrateBitsPerSecond div 4;
  if Ordinary < FMinimumBitrateBitsPerSecond then Ordinary := FMinimumBitrateBitsPerSecond;
  if Candidate >= Ordinary then Exit;
  Result := Candidate;
end;

function TVideoBitrateAdaptationController.TryStartupConvergence(
  const APressure: TTransportPressureStatistics; ANow, AStartTick: QWord;
  out ANewBitrateBitsPerSecond: Cardinal): Boolean;
var Candidate: Cardinal;
begin
  Result := False;
  ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  Candidate := StartupTarget(APressure, ANow, AStartTick);
  if Candidate = 0 then Exit;
  Result := ObserveAt(vclSevere, 0, False, ANow, ANewBitrateBitsPerSecond,
    False, Candidate);
end;

function TVideoBitrateAdaptationController.ObserveSessionAt(
  ALevel: TVideoCongestionLevel; ADroppedFrames: QWord; AAllowRecovery: Boolean;
  ANow, AStartTick: QWord; const APressure: TTransportPressureStatistics;
  AStaticRecovery: Boolean; out ANewBitrateBitsPerSecond: Cardinal): Boolean;
var Candidate: Cardinal;
begin
  { Both schedules consult the same eligibility policy before any queue reset.
    One observation preserves cooldown/drop/recovery accounting exactly once. }
  Candidate := StartupTarget(APressure, ANow, AStartTick);
  Result := ObserveAt(ALevel, ADroppedFrames, AAllowRecovery, ANow,
    ANewBitrateBitsPerSecond, False, Candidate, AStaticRecovery);
end;

function TVideoBitrateAdaptationController.Statistics:
  TVideoBitrateAdaptationStatistics;
begin
  Result := Default(TVideoBitrateAdaptationStatistics);
  Result.ProgressiveStartup := FProgressiveStartup;
  Result.CurrentBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  Result.MinimumBitrateBitsPerSecond := FMinimumBitrateBitsPerSecond;
  Result.MaximumBitrateBitsPerSecond := FMaximumBitrateBitsPerSecond;
  Result.Reductions := FReductions;
  Result.Recoveries := FRecoveries;
  Result.CooldownSuppressions := FCooldownSuppressions;
  Result.InitialConvergenceReductions := FInitialConvergenceReductions;
  Result.StaticBitrateCeiling := FStaticBitrateCeiling;
  Result.StaticBoostBase := FStaticBoostBase;
  Result.StaticRollbacks := FStaticRollbacks;
  Result.SameRateRefinements := FSameRateRefinements;
  Result.LastChangeTimestampMilliseconds :=
    FLastChangeTimestampMilliseconds;
end;

constructor TVideoResolutionAdaptationController.Create(AMaximumWidth,
  AMaximumHeight, AMaximumBitrateBitsPerSecond: Cardinal);
begin
  inherited Create;
  if (AMaximumWidth < VIDEO_DIMENSION_ALIGNMENT) or
    (AMaximumHeight < VIDEO_DIMENSION_ALIGNMENT) or
    ((AMaximumWidth mod VIDEO_DIMENSION_ALIGNMENT) <> 0) or
    ((AMaximumHeight mod VIDEO_DIMENSION_ALIGNMENT) <> 0) then
    raise EArgumentOutOfRangeException.Create(
      'Adaptive resolution dimensions must be positive multiples of 16');
  if AMaximumBitrateBitsPerSecond = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Adaptive resolution maximum bitrate must be non-zero');
  FMaximumWidth := AMaximumWidth;
  FMaximumHeight := AMaximumHeight;
  FMaximumBitrateBitsPerSecond := AMaximumBitrateBitsPerSecond;
  FCurrentLevel := vralFull;
end;

procedure TVideoResolutionAdaptationController.DimensionsForLevel(
  ALevel: TVideoResolutionAdaptationLevel; out AMaximumWidth,
  AMaximumHeight: Cardinal);
var
  ScalePercent: Cardinal;
begin
  case ALevel of
    vralReduced: ScalePercent := 75;
    vralMinimum: ScalePercent := 50;
  else
    ScalePercent := 100;
  end;
  AMaximumWidth := Cardinal((QWord(FMaximumWidth) * ScalePercent) div 100);
  AMaximumHeight := Cardinal((QWord(FMaximumHeight) * ScalePercent) div 100);
  AMaximumWidth := AMaximumWidth and
    not Cardinal(VIDEO_DIMENSION_ALIGNMENT - 1);
  AMaximumHeight := AMaximumHeight and
    not Cardinal(VIDEO_DIMENSION_ALIGNMENT - 1);
  if AMaximumWidth < VIDEO_DIMENSION_ALIGNMENT then
    AMaximumWidth := VIDEO_DIMENSION_ALIGNMENT;
  if AMaximumHeight < VIDEO_DIMENSION_ALIGNMENT then
    AMaximumHeight := VIDEO_DIMENSION_ALIGNMENT;
end;

function TVideoResolutionAdaptationController.Observe(
  ACurrentBitrateBitsPerSecond: Cardinal; out AMaximumWidth,
  AMaximumHeight: Cardinal): Boolean;
begin
  Result := Observe(ACurrentBitrateBitsPerSecond, True, AMaximumWidth,
    AMaximumHeight);
end;

function TVideoResolutionAdaptationController.Observe(
  ACurrentBitrateBitsPerSecond: Cardinal; AAllowReduction: Boolean;
  out AMaximumWidth, AMaximumHeight: Cardinal): Boolean;
var
  NewLevel: TVideoResolutionAdaptationLevel;
  RatioPercent: QWord;
begin
  RatioPercent := (QWord(ACurrentBitrateBitsPerSecond) * 100) div
    FMaximumBitrateBitsPerSecond;
  NewLevel := FCurrentLevel;
  case FCurrentLevel of
    vralFull:
      if AAllowReduction and (RatioPercent <= 35) then
        NewLevel := vralMinimum
      else if AAllowReduction and (RatioPercent <= 60) then
        NewLevel := vralReduced;
    vralReduced:
      if RatioPercent <= 35 then
        NewLevel := vralMinimum
      else if RatioPercent >= 85 then
        NewLevel := vralFull;
    vralMinimum:
      if RatioPercent >= 55 then
        NewLevel := vralReduced;
  end;
  Result := NewLevel <> FCurrentLevel;
  if Result then
  begin
    if NewLevel > FCurrentLevel then
      Inc(FReductions)
    else
      Inc(FRecoveries);
    FCurrentLevel := NewLevel;
  end;
  DimensionsForLevel(FCurrentLevel, AMaximumWidth, AMaximumHeight);
end;

function TVideoResolutionAdaptationController.Statistics:
  TVideoResolutionAdaptationStatistics;
begin
  Result := Default(TVideoResolutionAdaptationStatistics);
  Result.CurrentLevel := FCurrentLevel;
  DimensionsForLevel(FCurrentLevel, Result.CurrentMaximumWidth,
    Result.CurrentMaximumHeight);
  Result.Reductions := FReductions;
  Result.Recoveries := FRecoveries;
end;

constructor TDesktopChangeVideoFrameSink.Create(
  const AOutput: ICaptureFrameSink; AMaximumSilenceMilliseconds: Cardinal;
  AActiveFramesPerSecond: Cardinal; AIdleFramesPerSecond: Cardinal;
  AIdleAfterMilliseconds: Cardinal; APendingBytes: TVideoPendingBytesFunction;
  ACongestionClearPendingBytes: QWord;
  ACongestionElevatedPendingBytes: QWord;
  ACongestionSeverePendingBytes: QWord;
  ATransportStatistics: TVideoTransportStatisticsFunction;
  AStaticRefreshReady: TVideoStaticRefreshReadyFunction);
begin
  inherited Create;
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Video frame output is required');
  { Zero disables periodic retransmission. Explicit refresh requests remain
    available for key-frame recovery and reconnect handling. }
  if (AActiveFramesPerSecond < 1) or (AActiveFramesPerSecond > 60) or
    (AIdleFramesPerSecond < 1) or
    (AIdleFramesPerSecond > AActiveFramesPerSecond) then
    raise EArgumentOutOfRangeException.Create(
      'Video activity frame rates are invalid');
  if AIdleAfterMilliseconds = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Video idle pacing delay must be non-zero');
  if Assigned(APendingBytes) and
    ((ACongestionClearPendingBytes >= ACongestionElevatedPendingBytes) or
    (ACongestionElevatedPendingBytes >= ACongestionSeverePendingBytes)) then
    raise EArgumentOutOfRangeException.Create(
      'Video congestion pacing thresholds are invalid');
  InitCriticalSection(FLock);
  FOutput := AOutput;
  FMaximumSilenceMilliseconds := AMaximumSilenceMilliseconds;
  FActiveFrameIntervalMilliseconds :=
    (1000 + AActiveFramesPerSecond - 1) div AActiveFramesPerSecond;
  FIdleFrameIntervalMilliseconds :=
    (1000 + AIdleFramesPerSecond - 1) div AIdleFramesPerSecond;
  FIdleAfterMilliseconds := AIdleAfterMilliseconds;
  FPendingBytes := APendingBytes;
  FTransportStatistics := ATransportStatistics;
  FStaticRefreshReady := AStaticRefreshReady;
  FCongestionClearPendingBytes := ACongestionClearPendingBytes;
  FCongestionElevatedPendingBytes := ACongestionElevatedPendingBytes;
  FCongestionSeverePendingBytes := ACongestionSeverePendingBytes;
  FStatistics.RecommendedFrameIntervalMilliseconds :=
    FActiveFrameIntervalMilliseconds;
  FStatistics.ActiveFrameIntervalMilliseconds := FActiveFrameIntervalMilliseconds;
  FStatistics.TargetFrameIntervalMilliseconds :=
    FActiveFrameIntervalMilliseconds;
  FCurrentPacingIntervalMilliseconds := FActiveFrameIntervalMilliseconds;
  FStatistics.QueueBudget.ClearBytes := ACongestionClearPendingBytes;
  FStatistics.QueueBudget.ElevatedBytes := ACongestionElevatedPendingBytes;
  FStatistics.QueueBudget.SevereBytes := ACongestionSeverePendingBytes;
end;

destructor TDesktopChangeVideoFrameSink.Destroy;
begin
  FOutput := nil;
  ClearCaptureFrame(FLatestFrame);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TDesktopChangeVideoFrameSink.FrameMatchesPrevious(
  const AFrame: TCaptureFrame): Boolean;
begin
  { Desktop Duplication emits a surface only after DXGI reports desktop
    activity. Avoid forcing a GPU readback merely to repeat byte comparison. }
  if Assigned(AFrame.Surface) then
    Exit(False);
  Result := FHasPreviousFrame and not Assigned(FLatestFrame.Surface) and
    (AFrame.Width = FLatestFrame.Width) and
    (AFrame.Height = FLatestFrame.Height) and
    (AFrame.Stride = FLatestFrame.Stride) and
    (AFrame.PixelFormat = FLatestFrame.PixelFormat) and
    (Length(AFrame.Pixels) = Length(FLatestFrame.Pixels));
  if Result and (Length(AFrame.Pixels) > 0) then
    Result := CompareByte(AFrame.Pixels[0], FLatestFrame.Pixels[0],
      Length(AFrame.Pixels)) = 0;
end;

procedure TDesktopChangeVideoFrameSink.RememberFrame(
  const AFrame: TCaptureFrame);
begin
  ClearCaptureFrame(FLatestFrame);
  FLatestFrame := AFrame;
  FLatestFrame.Pixels := Copy(AFrame.Pixels);
  FHasPreviousFrame := True;
end;

procedure TDesktopChangeVideoFrameSink.CaptureStarted;
var
  Lifecycle: ICaptureFrameSinkLifecycle;
begin
  EnterCriticalSection(FLock);
  try
    FLastChangedTick := GetTickCount64;
    FIdlePacingActive := False;
    FStatistics.IdlePacingActive := False;
    FStatistics.RecommendedFrameIntervalMilliseconds :=
      FActiveFrameIntervalMilliseconds;
    FStatistics.TargetFrameIntervalMilliseconds :=
      FActiveFrameIntervalMilliseconds;
    FCurrentPacingIntervalMilliseconds := FActiveFrameIntervalMilliseconds;
    FEncoderFrameIntervalMilliseconds := 0;
    FCurrentEncoderPacingIntervalMilliseconds := 0;
    FStatistics.EncoderFrameIntervalMilliseconds := 0;
    FTransportPressure := Default(TTransportPressureState);
    FQueueEstimate := Default(TTransportQueueEstimateState);
    FCongestionCandidateLevel := vclClear;
    FCongestionCandidateSinceTick := 0;
    { A restarted capture has new geometry and observation windows. Fresh
      transport and receiver samples immediately reapply genuine pressure. }
    FCongestionLevel:=vclClear;FExternalCongestionLevel:=vclClear;
    FExternalClearSamples:=0;FExternalSevereSamples:=0;
    FStatistics.CongestionLevel:=vclClear;
    FStatistics.ExternalCongestionLevel:=vclClear;
    FStatistics.ReceiverStarvedPacingActive:=False;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Supports(FOutput, ICaptureFrameSinkLifecycle, Lifecycle) then
    Lifecycle.CaptureStarted;
end;

procedure TDesktopChangeVideoFrameSink.CaptureStopping;
var
  Lifecycle: ICaptureFrameSinkLifecycle;
begin
  try
    if Supports(FOutput, ICaptureFrameSinkLifecycle, Lifecycle) then
      Lifecycle.CaptureStopping;
  finally
    ReleaseCaptureFrames;
  end;
end;

procedure TDesktopChangeVideoFrameSink.ConsumeFrame(
  const AFrame: TCaptureFrame);
begin
  EnterCriticalSection(FLock);
  try
    if not FrameMatchesPrevious(AFrame) then
    begin
      RememberFrame(AFrame);
      FDeliveryPending := True;
      FLastChangedTick := GetTickCount64;
      FQualityRefreshRemaining := 0;
    end
    else if not FDeliveryPending and not FForceNextFrame and
      (FQualityRefreshRemaining = 0) and
      ((FMaximumSilenceMilliseconds = 0) or
       (AFrame.TimestampMilliseconds < FLastForwardedTimestampMilliseconds) or
       (AFrame.TimestampMilliseconds - FLastForwardedTimestampMilliseconds <
        FMaximumSilenceMilliseconds)) then
    begin
      Inc(FStatistics.DuplicateFramesDropped);
      Exit;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  DeliverLatestFrame(AFrame.TimestampMilliseconds);
end;

procedure TDesktopChangeVideoFrameSink.CaptureUnavailable;
begin
  DeliverLatestFrame(GetTickCount64);
end;

procedure TDesktopChangeVideoFrameSink.ReleaseCaptureFrames;
begin
  EnterCriticalSection(FLock);
  try
    ClearCaptureFrame(FLatestFrame);
    FHasPreviousFrame := False;
    FDeliveryPending := False;
    FForceNextFrame := False;
    FQualityRefreshRemaining := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TDesktopChangeVideoFrameSink.DeliverLatestFrame(
  ATimestampMilliseconds: QWord);
var
  ForceFrame, IsRefresh, IsPeriodicRefresh, IsQualityRefresh, Accepted: Boolean;
  NowTick: QWord;
  Frame: TCaptureFrame;
  Admission: ICaptureFrameSinkAdmission;
begin
  EnterCriticalSection(FLock);
  try
    if not FHasPreviousFrame then
      Exit;
    ForceFrame := FForceNextFrame;
    IsRefresh := not FDeliveryPending;
    NowTick := GetTickCount64;
    if (FQualityRefreshRemaining > 0) and
      ((NowTick > FQualityRefreshExpiry) or (NowTick < FQualityRefreshExpiry-5000)) then
      FQualityRefreshRemaining := 0;
    IsQualityRefresh := IsRefresh and not ForceFrame and
      (FQualityRefreshRemaining > 0) and (NowTick >= FQualityRefreshDue) and
      (FCongestionLevel = vclClear) and (FExternalCongestionLevel = vclClear);
    if IsQualityRefresh and Assigned(FPendingBytes) then
      IsQualityRefresh := FPendingBytes() = 0;
    if IsQualityRefresh and Assigned(FStaticRefreshReady) then
      IsQualityRefresh := FStaticRefreshReady();
    IsPeriodicRefresh := (FMaximumSilenceMilliseconds > 0) and IsRefresh and
      (ATimestampMilliseconds >= FLastForwardedTimestampMilliseconds) and
      (ATimestampMilliseconds - FLastForwardedTimestampMilliseconds >=
        FMaximumSilenceMilliseconds);
    if IsRefresh and not IsPeriodicRefresh and not ForceFrame and not IsQualityRefresh then
      Exit;
    FForceNextFrame := False;
    { Borrow storage for the synchronous call. Do not ClearCaptureFrame this
      local record: that would erase the retained CPU pixels too. }
    Frame := FLatestFrame;
    Frame.TimestampMilliseconds := ATimestampMilliseconds;
    FDeliveryInProgress := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  Accepted := False;
  try
    if Supports(FOutput, ICaptureFrameSinkAdmission, Admission) then
      Accepted := Admission.TryConsumeFrame(Frame)
    else
    begin
      FOutput.ConsumeFrame(Frame);
      Accepted := True;
    end;
  finally
    EnterCriticalSection(FLock);
    try
      if Accepted then
      begin
        FDeliveryPending := False;
        FLastForwardedTimestampMilliseconds := ATimestampMilliseconds;
        Inc(FStatistics.FramesForwarded);
        if IsQualityRefresh then
        begin
          Dec(FQualityRefreshRemaining);
          FQualityRefreshDue := GetTickCount64 + 250;
          Inc(FStatistics.QualityRefreshFrames);
        end;
        if ForceFrame then FQualityRefreshRemaining := 0;
        if IsRefresh and ForceFrame then
          Inc(FStatistics.ForcedRefreshFrames)
        else if IsPeriodicRefresh then
          Inc(FStatistics.PeriodicRefreshFrames);
      end
      else if ForceFrame then
        FForceNextFrame := True;
      FDeliveryInProgress := False;
      { A request arriving during the output call stays set, even on success. }
    finally
      LeaveCriticalSection(FLock);
    end;
  end;
end;

procedure TDesktopChangeVideoFrameSink.SetProfileFrameRates(AActive, AIdle: Cardinal);
begin
  if (AActive = 0) or (AIdle = 0) or (AIdle > AActive) then
    raise EArgumentOutOfRangeException.Create('Invalid video profile frame rates');
  EnterCriticalSection(FLock);
  try
    FActiveFrameIntervalMilliseconds := (1000 + AActive - 1) div AActive;
    FStatistics.ActiveFrameIntervalMilliseconds := FActiveFrameIntervalMilliseconds;
    FIdleFrameIntervalMilliseconds := (1000 + AIdle - 1) div AIdle;
    FCurrentPacingIntervalMilliseconds := FActiveFrameIntervalMilliseconds;
    FForceNextFrame := True;
  finally LeaveCriticalSection(FLock); end;
end;
procedure TDesktopChangeVideoFrameSink.RequestRefreshFrame;
begin
  EnterCriticalSection(FLock);
  try
    FForceNextFrame := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TDesktopChangeVideoFrameSink.RequestQualityRefresh;
begin
  EnterCriticalSection(FLock);
  try
    { One bounded train for startup/recovery, never periodic idle traffic. }
    if not FHasPreviousFrame or FDeliveryPending or FForceNextFrame or
      (FQualityRefreshRemaining > 0) then Exit;
    FQualityRefreshRemaining := 3;
    FQualityRefreshDue := GetTickCount64;
    FQualityRefreshExpiry := FQualityRefreshDue + 5000;
  finally LeaveCriticalSection(FLock); end;
end;

procedure TDesktopChangeVideoFrameSink.SetExternalCongestionLevel(
  ALevel: TVideoCongestionLevel);
begin
  EnterCriticalSection(FLock);
  try
    if ALevel = vclClear then
    begin
      if FExternalCongestionLevel <> vclClear then
      begin
        Inc(FExternalClearSamples);
        if FExternalClearSamples >= 3 then
        begin
          FExternalCongestionLevel := vclClear;
          FExternalClearSamples := 0;
        end;
      end
      else
        FExternalClearSamples := 0;
    end
    else
    begin
      FExternalCongestionLevel := ALevel;
      FExternalClearSamples := 0;
      if ALevel = vclSevere then
        Inc(FExternalSevereSamples)
      else
        FExternalSevereSamples := 0;
    end;
    if FExternalCongestionLevel <> vclSevere then
      FExternalSevereSamples := 0;
    FStatistics.ExternalCongestionLevel := FExternalCongestionLevel;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TDesktopChangeVideoFrameSink.SetTargetBitrateBitsPerSecond(
  ABitrateBitsPerSecond: Cardinal);
var
  Budget: TVideoQueueBudget;
begin
  if ABitrateBitsPerSecond = 0 then
    Exit;
  Budget := VideoQueueBudgetForBitrate(ABitrateBitsPerSecond);
  EnterCriticalSection(FLock);
  try
    FCongestionClearPendingBytes := Budget.ClearBytes;
    FCongestionElevatedPendingBytes := Budget.ElevatedBytes;
    FCongestionSeverePendingBytes := Budget.SevereBytes;
    FStatistics.QueueBudget := Budget;
    if FPressureTargetBitrate <> ABitrateBitsPerSecond then
    begin
      FPressureTargetBitrate := ABitrateBitsPerSecond;
      FTransportPressure := Default(TTransportPressureState);
      FQueueEstimate := Default(TTransportQueueEstimateState);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TDesktopChangeVideoFrameSink.SetEncoderFrameIntervalMilliseconds(
  AInterval: Cardinal);
begin
  EnterCriticalSection(FLock);
  try
    FEncoderFrameIntervalMilliseconds := AInterval;
    FStatistics.EncoderFrameIntervalMilliseconds := AInterval;
  finally LeaveCriticalSection(FLock); end;
end;

function TDesktopChangeVideoFrameSink.RecommendedFrameIntervalMilliseconds:
  Cardinal;
var
  CandidateCongestionLevel: TVideoCongestionLevel;
  CandidateDwellMilliseconds: QWord;
  CongestionInterval: Cardinal;
  EffectiveCongestionLevel: TVideoCongestionLevel;
  EstimatedQueueDelayMilliseconds: QWord;
  IdealSendBufferBytes: QWord;
  Idle: Boolean;
  NowTick: QWord;
  PendingBytes: QWord;
  PreviousCongestionLevel: TVideoCongestionLevel;
  SeverePacingRequired: Boolean;
  TargetInterval: Cardinal;
  LocalTarget, RecoveryStep: Cardinal;
  TransportStatistics: TVideoTransportSendStatistics;
begin
  TransportStatistics := Default(TVideoTransportSendStatistics);
  IdealSendBufferBytes := 0;
  if Assigned(FTransportStatistics) then
  begin
    TransportStatistics := FTransportStatistics();
    NowTick := TransportStatistics.TimestampMilliseconds;
    PendingBytes := TransportStatistics.PendingBytes;
  end
  else
  begin
    NowTick := GetTickCount64;
    if Assigned(FPendingBytes) then
      PendingBytes := FPendingBytes()
    else
      PendingBytes := 0;
  end;
  if NowTick = 0 then
    NowTick := GetTickCount64;
  EnterCriticalSection(FLock);
  try
    Idle := (FLastChangedTick > 0) and (NowTick >= FLastChangedTick) and
      (NowTick - FLastChangedTick >= FIdleAfterMilliseconds);
    if Idle <> FIdlePacingActive then
    begin
      FIdlePacingActive := Idle;
      Inc(FStatistics.PacingTransitions);
      if not Idle then
        FCurrentPacingIntervalMilliseconds :=
          FActiveFrameIntervalMilliseconds;
    end;
    FStatistics.IdlePacingActive := Idle;
    if Idle then
      Result := FIdleFrameIntervalMilliseconds
    else
      Result := FActiveFrameIntervalMilliseconds;
    PreviousCongestionLevel := FCongestionLevel;
    EstimatedQueueDelayMilliseconds := 0;
    if Assigned(FTransportStatistics) then
    begin
      ObserveTransportPressure(FTransportPressure, NowTick, PendingBytes,
        TransportStatistics.CompletedBytes, FPressureTargetBitrate);
      ObserveTransportQueueEstimate(FQueueEstimate, NowTick, PendingBytes,
        TransportStatistics.CompletedBytes);
      IdealSendBufferBytes := TransportStatistics.IdealSendBufferBytes;
      EstimatedQueueDelayMilliseconds := FQueueEstimate.Statistics.DelayMilliseconds;
      CandidateCongestionLevel := FCongestionLevel;
      { In zero-copy mode MsQuic publishes the amount of application data it
        wants kept pending. Treat one window as elevated pressure and two
        windows as severe, while retaining the absolute safeguards. }
      if (((IdealSendBufferBytes > 0) and
        (PendingBytes >= IdealSendBufferBytes)) and
        ((IdealSendBufferBytes > High(QWord) div 2) or
        (PendingBytes >= IdealSendBufferBytes * 2))) or
        (PendingBytes >= FCongestionSeverePendingBytes) or
        (EstimatedQueueDelayMilliseconds >= 350) then
        CandidateCongestionLevel := vclSevere
      else if ((IdealSendBufferBytes > 0) and
        (PendingBytes >= IdealSendBufferBytes)) or
        (PendingBytes >= FCongestionElevatedPendingBytes) or
        (EstimatedQueueDelayMilliseconds >= 150) then
        CandidateCongestionLevel := vclElevated
      else if (PendingBytes < FCongestionClearPendingBytes) and
        (EstimatedQueueDelayMilliseconds <= 80) then
        CandidateCongestionLevel := vclClear;
      if CandidateCongestionLevel <> FCongestionCandidateLevel then
      begin
        FCongestionCandidateLevel := CandidateCongestionLevel;
        FCongestionCandidateSinceTick := NowTick;
      end;
      if CandidateCongestionLevel <> FCongestionLevel then
      begin
        if Ord(CandidateCongestionLevel) > Ord(FCongestionLevel) then
          CandidateDwellMilliseconds := 250
        else
          CandidateDwellMilliseconds := 750;
        if (FCongestionCandidateSinceTick > 0) and
          (NowTick >= FCongestionCandidateSinceTick) and
          (NowTick - FCongestionCandidateSinceTick >=
          CandidateDwellMilliseconds) then
          FCongestionLevel := CandidateCongestionLevel;
      end;
    end
    else
      case FCongestionLevel of
        vclClear:
          if PendingBytes >= FCongestionSeverePendingBytes then
            FCongestionLevel := vclSevere
          else if PendingBytes >= FCongestionElevatedPendingBytes then
            FCongestionLevel := vclElevated;
        vclElevated:
          if PendingBytes >= FCongestionSeverePendingBytes then
            FCongestionLevel := vclSevere
          else if PendingBytes < FCongestionClearPendingBytes then
            FCongestionLevel := vclClear;
        vclSevere:
          if PendingBytes < FCongestionClearPendingBytes then
            FCongestionLevel := vclClear
          else if PendingBytes < FCongestionElevatedPendingBytes then
            FCongestionLevel := vclElevated;
      end;
    if FCongestionLevel <> PreviousCongestionLevel then
      Inc(FStatistics.CongestionTransitions);
    if Ord(FCongestionLevel) >= Ord(FExternalCongestionLevel) then
      EffectiveCongestionLevel := FCongestionLevel
    else
      EffectiveCongestionLevel := FExternalCongestionLevel;
    { Queue-delay estimates affect pacing, not the separate bitrate classifier. They
      should not immediately clamp capture to 18 FPS when the actual pending
      window is modest. Reserve the severe pacing cap for a strong backlog
      (two ideal windows/the configured severe watermark) or a queue delay
      that remains at least twice the severe threshold. External severe
      receiver pressure remains authoritative. Local encoder service cost has
      its own measured floor and never contributes to receiver-starved. }
    SeverePacingRequired := (FExternalCongestionLevel = vclSevere) or
      ((EffectiveCongestionLevel = vclSevere) and
      (((FCongestionSeverePendingBytes > 0) and
      (PendingBytes >= FCongestionSeverePendingBytes)) or
      ((IdealSendBufferBytes > 0) and
      ((IdealSendBufferBytes > High(QWord) div 2) or
      (PendingBytes >= IdealSendBufferBytes * 2))) or
      (EstimatedQueueDelayMilliseconds >= 700)));
    case EffectiveCongestionLevel of
      vclClear: CongestionInterval := FActiveFrameIntervalMilliseconds;
      vclElevated: CongestionInterval := 46;
      vclSevere:
        if SeverePacingRequired then
          CongestionInterval := 55
        else
          CongestionInterval := 46;
    else
      CongestionInterval := 0;
    end;
    FStatistics.ReceiverStarvedPacingActive :=
      (FExternalCongestionLevel = vclSevere) and
      (FExternalSevereSamples >= VIDEO_RECEIVER_STARVED_SAMPLES);
    if FStatistics.ReceiverStarvedPacingActive and
      (CongestionInterval < VIDEO_RECEIVER_STARVED_INTERVAL_MS) then
      CongestionInterval := VIDEO_RECEIVER_STARVED_INTERVAL_MS;
    TargetInterval := Result;
    if CongestionInterval > TargetInterval then
      TargetInterval := CongestionInterval;
    if Idle or not Assigned(FTransportStatistics) then
      FCurrentPacingIntervalMilliseconds := TargetInterval
    else if FCurrentPacingIntervalMilliseconds < TargetInterval then
      Inc(FCurrentPacingIntervalMilliseconds)
    else if FCurrentPacingIntervalMilliseconds > TargetInterval then
      Dec(FCurrentPacingIntervalMilliseconds);
    Result := FCurrentPacingIntervalMilliseconds;
    if not Idle then
    begin
      LocalTarget := Max(FActiveFrameIntervalMilliseconds,
        FEncoderFrameIntervalMilliseconds);
      if (FEncoderFrameIntervalMilliseconds = 0) or
        (FCurrentEncoderPacingIntervalMilliseconds < LocalTarget) then
        FCurrentEncoderPacingIntervalMilliseconds := LocalTarget
      else if FCurrentEncoderPacingIntervalMilliseconds > LocalTarget then
      begin
        { Recover a separate local floor gradually. A previous long driver
          stall must not take minutes to recover one millisecond at a time. }
        RecoveryStep := Max(Cardinal(1), FCurrentEncoderPacingIntervalMilliseconds div 8);
        FCurrentEncoderPacingIntervalMilliseconds :=
          Max(LocalTarget, FCurrentEncoderPacingIntervalMilliseconds-RecoveryStep);
      end;
      if FCurrentEncoderPacingIntervalMilliseconds > Result then
        Result := FCurrentEncoderPacingIntervalMilliseconds;
      if LocalTarget > TargetInterval then TargetInterval := LocalTarget;
    end;
    if PendingBytes > FStatistics.MaximumPendingBytes then
      FStatistics.MaximumPendingBytes := PendingBytes;
    FStatistics.CongestionLevel := FCongestionLevel;
    FStatistics.ExternalCongestionLevel := FExternalCongestionLevel;

    FStatistics.EstimatedTransportQueueDelayMilliseconds :=
      EstimatedQueueDelayMilliseconds;
    if EstimatedQueueDelayMilliseconds >
      FStatistics.MaximumEstimatedTransportQueueDelayMilliseconds then
      FStatistics.MaximumEstimatedTransportQueueDelayMilliseconds :=
        EstimatedQueueDelayMilliseconds;
    FStatistics.TargetFrameIntervalMilliseconds := TargetInterval;
    FStatistics.RecommendedFrameIntervalMilliseconds := Result;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TDesktopChangeVideoFrameSink.Statistics: TVideoChangeStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
    Result.QualityRefreshRemaining := FQualityRefreshRemaining;
    Result.TransportPressure := FTransportPressure.Statistics;
    Result.QueueEstimate := FQueueEstimate.Statistics;
    Result.EstimatedTransportQueueDelayMilliseconds := FQueueEstimate.Statistics.DelayMilliseconds;
    Result.DeliveryPending := FDeliveryPending or FForceNextFrame or
      FDeliveryInProgress;
    Result.LastChangedTick := FLastChangedTick;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TBackpressureVideoFrameSink.Create(
  const AOutput: ICaptureFrameSink; APendingBytes: TVideoPendingBytesFunction;
  AMaximumPendingBytes: QWord; AStartupTransport: TVideoTransportStatisticsFunction);
begin
  inherited Create;
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Video frame output is required');
  if not Assigned(APendingBytes) then
    raise EArgumentNilException.Create('Pending-video byte source is required');
  if AMaximumPendingBytes = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Maximum pending-video bytes must be non-zero');
  InitCriticalSection(FLock);
  FOutput := AOutput;
  FPendingBytes := APendingBytes;
  FStartupTransport := AStartupTransport;
  FMaximumPendingBytes := AMaximumPendingBytes;
  FStatistics.PendingBytesBudget := AMaximumPendingBytes;
end;

destructor TBackpressureVideoFrameSink.Destroy;
begin
  FOutput := nil;
  FPendingBytes := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TBackpressureVideoFrameSink.CaptureStarted;
var
  Lifecycle: ICaptureFrameSinkLifecycle;
begin
  if Supports(FOutput, ICaptureFrameSinkLifecycle, Lifecycle) then
    Lifecycle.CaptureStarted;
end;

procedure TBackpressureVideoFrameSink.CaptureStopping;
var
  Lifecycle: ICaptureFrameSinkLifecycle;
begin
  if Supports(FOutput, ICaptureFrameSinkLifecycle, Lifecycle) then
    Lifecycle.CaptureStopping;
end;

procedure TBackpressureVideoFrameSink.ConsumeFrame(
  const AFrame: TCaptureFrame);
begin
  TryConsumeFrame(AFrame);
end;

function TBackpressureVideoFrameSink.TryConsumeFrame(
  const AFrame: TCaptureFrame): Boolean;
var
  PendingBytes, AdmissionBudget: QWord;
  Transport: TVideoTransportSendStatistics;
begin
  Result := False;
  PendingBytes := FPendingBytes();
  if Assigned(FStartupTransport) then
  begin
    Transport := FStartupTransport();
    PendingBytes := Transport.PendingBytes;
  end;
  EnterCriticalSection(FLock);
  try
    AdmissionBudget := FMaximumPendingBytes;
    if Assigned(FStartupTransport) then
    begin
      AdmissionBudget := StartupAdmissionBudget(FStartupAdmission,
        Transport.TimestampMilliseconds, PendingBytes, Transport.CompletedBytes,
        FMaximumPendingBytes);
      FStatistics.StartupAdmissionActive := not FStartupAdmission.Finished;
      FStatistics.StartupAdmissionBudget := AdmissionBudget;
    end;
    if PendingBytes > FStatistics.MaximumPendingBytes then
      FStatistics.MaximumPendingBytes := PendingBytes;
    if PendingBytes > AdmissionBudget then
    begin
      if (AdmissionBudget < FMaximumPendingBytes) and
        (PendingBytes <= FMaximumPendingBytes) then
        Inc(FStatistics.StartupAdmissionDrops);
      Inc(FStatistics.FramesDropped);
      { The shape of the obstruction, not only its size. Frames are dropped
        while the wire is busy, so a run of them is one thing draining rather
        than several things going wrong, and its length is how long that took
        measured in frames nobody saw. }
      Inc(FCurrentDropRun);
      if FCurrentDropRun > FStatistics.LongestDropRun then
        FStatistics.LongestDropRun := FCurrentDropRun;
      if PendingBytes > FStatistics.MaximumPendingBytesAtDrop then
        FStatistics.MaximumPendingBytesAtDrop := PendingBytes;
      Exit;
    end;
    FCurrentDropRun := 0;
    Inc(FStatistics.FramesForwarded);
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumeFrame(AFrame);
  Result := True;
end;

procedure TBackpressureVideoFrameSink.SetTargetBitrateBitsPerSecond(
  ABitrateBitsPerSecond: Cardinal);
var
  Budget: TVideoQueueBudget;
begin
  if ABitrateBitsPerSecond = 0 then
    Exit;
  Budget := VideoQueueBudgetForBitrate(ABitrateBitsPerSecond);
  EnterCriticalSection(FLock);
  try
    FMaximumPendingBytes := Budget.BackpressureBytes;
    FStatistics.PendingBytesBudget := Budget.BackpressureBytes;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TBackpressureVideoFrameSink.Statistics:
  TVideoBackpressureStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TVideoEncodingPipeline.Create(const AEncoder: IVideoEncoder;
  const AConfiguration: TVideoEncoderConfiguration;
  const AOutput: IEncodedVideoPacketSink);
begin
  inherited Create;
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create('Video encoder is required');
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Encoded video output is required');
  ValidateVideoEncoderConfiguration(AConfiguration);
  InitCriticalSection(FLock);
  FEncoder := AEncoder;
  FOutput := AOutput;
  FConfiguration := AConfiguration;
end;

destructor TVideoEncodingPipeline.Destroy;
begin
  FOutput := nil;
  if Assigned(FEncoder) then
  begin
    try
      FEncoder.Reset;
    except
      { Destruction must not propagate an encoder reset failure. }
    end;
  end;
  FEncoder := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TVideoEncodingPipeline.ConsumeFrame(const AFrame: TCaptureFrame);
var
  PacketSink: IEncodedVideoPacketSink;
begin
  if FFinished then
    raise EVideoEncoder.Create('Video encoding pipeline is already finished');
  if not FConfigured then
  begin
    FEncoder.Configure(FConfiguration);
    FConfigured := True;
  end;
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.FramesSubmitted);
    FStatistics.LastFrameTimestampMilliseconds :=
      AFrame.TimestampMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
  PacketSink := Self;
  FEncoder.EncodeFrame(AFrame, PacketSink);
end;

procedure TVideoEncodingPipeline.CaptureStarted;
begin
  if FFinished then
    raise EVideoEncoder.Create('Finished video pipeline cannot be restarted');
end;

procedure TVideoEncodingPipeline.CaptureStopping;
begin
  Finish;
end;

procedure TVideoEncodingPipeline.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  EncodeLatency: QWord;
begin
  EncodeLatency := 0;
  if not (vpfEndOfStream in APacket.Flags) and
    (APacket.TimestampMilliseconds > 0) and
    (APacket.TimestampMilliseconds <= GetTickCount64) then
    EncodeLatency := GetTickCount64 - APacket.TimestampMilliseconds;
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.PacketsProduced);
    if (Length(APacket.Data) > 0) and
      not (vpfCodecConfiguration in APacket.Flags) and
      not (vpfEndOfStream in APacket.Flags) then
      Inc(FStatistics.PicturesProduced);
    Inc(FStatistics.BytesProduced, Length(APacket.Data));
    if QWord(Length(APacket.Data)) > FStatistics.LargestPacketBytes then
      FStatistics.LargestPacketBytes := Length(APacket.Data);
    if vpfKeyFrame in APacket.Flags then
    begin
      Inc(FStatistics.KeyFramesProduced);
      Inc(FStatistics.KeyFrameBytesProduced, Length(APacket.Data));
      if QWord(Length(APacket.Data)) > FStatistics.LargestKeyFrameBytes then
        FStatistics.LargestKeyFrameBytes := Length(APacket.Data);
    end;
    FStatistics.LastPacketTimestampMilliseconds :=
      APacket.TimestampMilliseconds;
    FStatistics.LastEncodeLatencyMilliseconds := EncodeLatency;
    if EncodeLatency > FStatistics.MaximumEncodeLatencyMilliseconds then
      FStatistics.MaximumEncodeLatencyMilliseconds := EncodeLatency;
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumePacket(APacket);
end;

procedure TVideoEncodingPipeline.Finish;
var
  PacketSink: IEncodedVideoPacketSink;
begin
  if FFinished then
    Exit;
  PacketSink := Self;
  try
    if FConfigured then
      FEncoder.Drain(PacketSink);
  finally
    try
      FEncoder.Reset;
    finally
      FFinished := True;
    end;
  end;
end;

function TVideoEncodingPipeline.Statistics: TVideoEncodingStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TAdaptiveVideoEncodingPipeline.Create(
  const AEncoder: IVideoEncoder;
  const AConfigurationOutput: IVideoEncoderConfigurationSink;
  const AOutput: IEncodedVideoPacketSink; AFramesPerSecond,
  ATargetBitrateBitsPerSecond: Cardinal; AMaximumWidth: Cardinal;
  AMaximumHeight: Cardinal; const AFrameScaler: IVideoFrameScaler; ACodec: TVideoCodec);
begin
  inherited Create;
  if not Assigned(AEncoder) then
    raise EArgumentNilException.Create('Video encoder is required');
  if not Assigned(AConfigurationOutput) then
    raise EArgumentNilException.Create('Video configuration output is required');
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Encoded video output is required');
  if (AFramesPerSecond < 1) or (AFramesPerSecond > 60) then
    raise EArgumentOutOfRangeException.Create(
      'Video frame rate must be between 1 and 60 FPS');
  if ATargetBitrateBitsPerSecond = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Video target bitrate must be non-zero');
  if (AMaximumWidth < VIDEO_DIMENSION_ALIGNMENT) or
    (AMaximumHeight < VIDEO_DIMENSION_ALIGNMENT) or
    ((AMaximumWidth mod VIDEO_DIMENSION_ALIGNMENT) <> 0) or
    ((AMaximumHeight mod VIDEO_DIMENSION_ALIGNMENT) <> 0) then
    raise EArgumentOutOfRangeException.Create(
      'Maximum video dimensions must be positive multiples of 16');
  InitCriticalSection(FLock);
  FEncoder := AEncoder;
  FConfigurationOutput := AConfigurationOutput;
  FOutput := AOutput;
  FFramesPerSecond := AFramesPerSecond;
  FRequestedFramesPerSecond := AFramesPerSecond;
  FTargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  FRequestedTargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  FMaximumWidth := AMaximumWidth;
  FMaximumHeight := AMaximumHeight;
  FRequestedMaximumWidth := AMaximumWidth;
  FRequestedMaximumHeight := AMaximumHeight;
  FFrameScaler := AFrameScaler;
  FCodec:=ACodec;
end;

destructor TAdaptiveVideoEncodingPipeline.Destroy;
begin
  FFrameScaler := nil;
  FOutput := nil;
  FConfigurationOutput := nil;
  if Assigned(FEncoder) then
  begin
    try
      FEncoder.Reset;
    except
      { Destruction must not propagate an encoder reset failure. }
    end;
  end;
  FEncoder := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TAdaptiveVideoEncodingPipeline.ConsumeFrame(
  const AFrame: TCaptureFrame);
var
  Configuration: TVideoEncoderConfiguration;
  EncoderFrame: TCaptureFrame;
  Preparation: TVideoFramePreparationStatistics;
  BitrateControl: IVideoEncoderBitrateControl;
  RecoveryState: IVideoEncoderRecoveryState;
  RateRejected: Boolean;
  AppliedBitrate: Cardinal;
  KeyFrameControl: IVideoEncoderKeyFrameControl;
  KeyFrameRequested: Boolean;
  EncoderRestartRequested: Boolean;
  RequestedMaximumHeight: Cardinal;
  RequestedMaximumWidth: Cardinal;
  PacketSink: IEncodedVideoPacketSink;
  RequestedTargetBitrate: Cardinal;
  RequestedFramesPerSecond: Cardinal;
  WasBitrateReconfiguration: Boolean;
  WasKeyFrameReconfiguration: Boolean;
  WasResolutionReconfiguration: Boolean;
  UsesPreparedFrame: Boolean;
  NextEncoder: IVideoEncoder;
  Replacement: IVideoEncoderReplacement;
  NextCodec,ActualCodec: TVideoCodec;
  CodecState:IVideoEncoderCodecState;
  SelectionRevision: Cardinal;
begin
  if FFinished then
    raise EVideoEncoder.Create('Video encoding pipeline is already finished');
  EncoderFrame := Default(TCaptureFrame);
  EnterCriticalSection(FLock);
  try
    RequestedFramesPerSecond := FRequestedFramesPerSecond;
    RequestedTargetBitrate := FRequestedTargetBitrateBitsPerSecond;
    RequestedMaximumWidth := FRequestedMaximumWidth;
    RequestedMaximumHeight := FRequestedMaximumHeight;
    KeyFrameRequested := FKeyFrameRequestPending;
    FKeyFrameRequestPending := False;
    NextEncoder:=FRequestedEncoder;NextCodec:=FRequestedCodec;
    SelectionRevision:=FSelectionRevision;
  finally
    LeaveCriticalSection(FLock);
  end;
  try
    { A retained refresh can belong to the previous native output size. Wait
      for its replacement instead of materializing it into a CPU resize. }
    if Assigned(FCaptureSize) and ((AFrame.Width>RequestedMaximumWidth) or
      (AFrame.Height>RequestedMaximumHeight)) then Exit;
    PrepareEncoderFrame(AFrame, RequestedMaximumWidth,
      RequestedMaximumHeight, EncoderFrame, UsesPreparedFrame, Preparation,
      FFrameScaler);
    EnterCriticalSection(FLock);
    try
      AccumulateFramePreparationStatistics(FStatistics.Preparation, Preparation);
      EncoderRestartRequested := FEncoderRestartPending;
      FEncoderRestartPending := False;
    finally
      LeaveCriticalSection(FLock);
    end;
    if NextEncoder<>nil then begin
      if not Supports(FEncoder,IVideoEncoderReplacement,Replacement) then
        raise EVideoEncoder.Create('Video backend cannot be replaced');
      FEncoder.Reset; { Joins callbacks/output before the new configuration. }
      Replacement.ReplaceEncoder(NextEncoder);
      FConfigured:=False;FBitrateChangePending:=0;FCodec:=NextCodec;
      EnterCriticalSection(FLock);
      try FRequestedEncoder:=nil;FEncodingRevision:=SelectionRevision;
      finally LeaveCriticalSection(FLock);end;
    end;
    { Like a key frame, a bitrate change is a rate-control adjustment. Ask the
      encoder to apply it in place and only rebuild when the platform cannot,
      because the rebuild stalls capture and forces a fresh sequence header. }
    RateRejected := FConfigured and
      Supports(FEncoder, IVideoEncoderRecoveryState, RecoveryState) and
      RecoveryState.NeedsReconfiguration;
    if RateRejected and Supports(FEncoder,IVideoEncoderCodecState,CodecState) and
      CodecState.QueryActiveCodec(ActualCodec) then FCodec:=ActualCodec;
    if FBitrateChangePending <> 0 then
    begin
      if RateRejected then FBitrateChangePending := 0
      else if Assigned(RecoveryState) and
        RecoveryState.QueryAppliedBitrate(AppliedBitrate) and
        (AppliedBitrate = FBitrateChangePending) then
      begin
        EnterCriticalSection(FLock);
        try Inc(FStatistics.DynamicBitrateChanges); finally LeaveCriticalSection(FLock); end;
        FBitrateChangePending := 0;
      end;
    end;
    WasBitrateReconfiguration := FConfigured and
      ((RequestedTargetBitrate <> FTargetBitrateBitsPerSecond) or RateRejected);
    if WasBitrateReconfiguration and not RateRejected and
      Supports(FEncoder, IVideoEncoderBitrateControl, BitrateControl) and
      BitrateControl.SetTargetBitrate(RequestedTargetBitrate) then
    begin
      WasBitrateReconfiguration := False;
      if Assigned(RecoveryState) and RecoveryState.QueryAppliedBitrate(AppliedBitrate) then
        FBitrateChangePending := RequestedTargetBitrate
      else
        Inc(FStatistics.DynamicBitrateChanges);
      EnterCriticalSection(FLock);
      try
        FStatistics.TargetBitrateBitsPerSecond := RequestedTargetBitrate;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
    { A key frame is an ordinary encoder operation. Ask the encoder to arm one
      for the next input frame and only fall back to rebuilding the transform
      when the platform cannot do it dynamically: the rebuild joins the
      encoder worker and reinitialises the MFT, stalling capture for hundreds
      of milliseconds and starving the latest-frame worker. }
    WasKeyFrameReconfiguration := False;
    if FConfigured and KeyFrameRequested then
    begin
      if Supports(FEncoder, IVideoEncoderKeyFrameControl, KeyFrameControl) and
        KeyFrameControl.RequestKeyFrame then
        Inc(FStatistics.DynamicKeyFrames)
      else
        WasKeyFrameReconfiguration := True;
    end;
    WasResolutionReconfiguration := FConfigured and
      (EncoderRestartRequested or
      (RequestedMaximumWidth <> FMaximumWidth) or
      (RequestedMaximumHeight <> FMaximumHeight) or
      (RequestedFramesPerSecond <> FFramesPerSecond) or
      (FStatistics.ConfiguredWidth <> Preparation.OutputWidth) or
      (FStatistics.ConfiguredHeight <> Preparation.OutputHeight));
    if WasBitrateReconfiguration or WasKeyFrameReconfiguration or
      WasResolutionReconfiguration then
    begin
      FEncoder.Reset;
      FBitrateChangePending := 0;
      FConfigured := False;
    end;
    FTargetBitrateBitsPerSecond := RequestedTargetBitrate;
    FMaximumWidth := RequestedMaximumWidth;
    FMaximumHeight := RequestedMaximumHeight;
    FFramesPerSecond := RequestedFramesPerSecond;
    if not FConfigured then
    begin
      if UsesPreparedFrame then
        Configuration := DefaultH264EncoderConfiguration(EncoderFrame.Width,
          EncoderFrame.Height, FFramesPerSecond,
          FTargetBitrateBitsPerSecond)
      else
        Configuration := DefaultH264EncoderConfiguration(AFrame.Width,
          AFrame.Height, FFramesPerSecond, FTargetBitrateBitsPerSecond);
      try
        Configuration.Codec:=FCodec;
        FEncoder.Configure(Configuration);
        if Supports(FEncoder,IVideoEncoderCodecState,CodecState) and
          CodecState.QueryActiveCodec(ActualCodec) then begin
          FCodec:=ActualCodec;Configuration.Codec:=ActualCodec;
        end;
        FConfigurationOutput.SendConfiguration(Configuration);
        EnterCriticalSection(FLock);
        try
          FStatistics.ConfiguredWidth := Configuration.Width;
          FStatistics.ConfiguredHeight := Configuration.Height;
          FStatistics.TargetBitrateBitsPerSecond :=
            Configuration.TargetBitrateBitsPerSecond;
          if WasBitrateReconfiguration then
            Inc(FStatistics.BitrateReconfigurations);
          if WasKeyFrameReconfiguration then
            Inc(FStatistics.KeyFrameReconfigurations);
          if WasResolutionReconfiguration then
            Inc(FStatistics.ResolutionReconfigurations);
        finally
          LeaveCriticalSection(FLock);
        end;
        FConfigured := True;
      except
        FEncoder.Reset;
        raise;
      end;
    end;
    EnterCriticalSection(FLock);
    try
      Inc(FStatistics.FramesSubmitted);
      FStatistics.LastFrameTimestampMilliseconds :=
        AFrame.TimestampMilliseconds;
    finally
      LeaveCriticalSection(FLock);
    end;
    PacketSink := Self;
    if UsesPreparedFrame then
      FEncoder.EncodeFrame(EncoderFrame, PacketSink)
    else
      FEncoder.EncodeFrame(AFrame, PacketSink);
  finally
    ClearCaptureFrame(EncoderFrame);
  end;
end;

procedure TAdaptiveVideoEncodingPipeline.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  EncodeLatency: QWord;
begin
  EncodeLatency := 0;
  if not (vpfEndOfStream in APacket.Flags) and
    (APacket.TimestampMilliseconds > 0) and
    (APacket.TimestampMilliseconds <= GetTickCount64) then
    EncodeLatency := GetTickCount64 - APacket.TimestampMilliseconds;
  EnterCriticalSection(FLock);
  try
    Inc(FStatistics.PacketsProduced);
    if (Length(APacket.Data) > 0) and
      not (vpfCodecConfiguration in APacket.Flags) and
      not (vpfEndOfStream in APacket.Flags) then
      Inc(FStatistics.PicturesProduced);
    Inc(FStatistics.BytesProduced, Length(APacket.Data));
    if QWord(Length(APacket.Data)) > FStatistics.LargestPacketBytes then
      FStatistics.LargestPacketBytes := Length(APacket.Data);
    if vpfKeyFrame in APacket.Flags then
    begin
      Inc(FStatistics.KeyFramesProduced);
      Inc(FStatistics.KeyFrameBytesProduced, Length(APacket.Data));
      if QWord(Length(APacket.Data)) > FStatistics.LargestKeyFrameBytes then
        FStatistics.LargestKeyFrameBytes := Length(APacket.Data);
    end;
    FStatistics.LastPacketTimestampMilliseconds :=
      APacket.TimestampMilliseconds;
    FStatistics.LastEncodeLatencyMilliseconds := EncodeLatency;
    if EncodeLatency > FStatistics.MaximumEncodeLatencyMilliseconds then
      FStatistics.MaximumEncodeLatencyMilliseconds := EncodeLatency;
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumePacket(APacket);
  if vpfKeyFrame in APacket.Flags then begin
    EnterCriticalSection(FLock);
    try FCompletedRevision:=FEncodingRevision;finally LeaveCriticalSection(FLock);end;
  end;
end;

procedure TAdaptiveVideoEncodingPipeline.CaptureStarted;
begin
  if FFinished then
    raise EVideoEncoder.Create('Finished video pipeline cannot be restarted');
end;

procedure TAdaptiveVideoEncodingPipeline.CaptureStopping;
begin
  Finish;
end;

procedure TAdaptiveVideoEncodingPipeline.Finish;
var
  PacketSink: IEncodedVideoPacketSink;
begin
  if FFinished then
    Exit;
  PacketSink := Self;
  try
    if FConfigured then
      FEncoder.Drain(PacketSink);
  finally
    try
      FEncoder.Reset;
    finally
      FFinished := True;
    end;
  end;
end;

function TAdaptiveVideoEncodingPipeline.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

procedure TAdaptiveVideoEncodingPipeline.RequestEncoderRestart;
begin
  { Applied by the capture worker before its first fresh frame. Closing the
    old backend joins its callbacks and discards pending output; do not drain
    packets or send EOS into the continuing video stream. The existing ordered
    configuration message precedes every packet from the replacement backend. }
  EnterCriticalSection(FLock);
  try
    FEncoderRestartPending := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAdaptiveVideoEncodingPipeline.RequestEncoder(const Encoder: IVideoEncoder; Codec: TVideoCodec; Revision: Cardinal);
var Replacement: IVideoEncoderReplacement;
begin
 if (Encoder=nil) or (Revision=0) or not Supports(FEncoder,IVideoEncoderReplacement,Replacement) then
   raise EVideoEncoder.Create('Invalid encoder selection');
 EnterCriticalSection(FLock);
 try
   if FFinished or (FRequestedEncoder<>nil) or (FSelectionRevision<>FCompletedRevision) then
     raise EVideoEncoder.Create('Encoder selection already pending');
   FRequestedEncoder:=Encoder;FRequestedCodec:=Codec;FSelectionRevision:=Revision;
   FKeyFrameRequestPending:=True;
 finally LeaveCriticalSection(FLock);end;
end;
function TAdaptiveVideoEncodingPipeline.EncoderSelectionResult(out Revision: Cardinal; out ErrorText: string): Boolean;
begin
 EnterCriticalSection(FLock);
 try Revision:=FCompletedRevision;ErrorText:='';Result:=Revision<>0;
 finally LeaveCriticalSection(FLock);end;
end;
procedure TAdaptiveVideoEncodingPipeline.RequestKeyFrame;
begin
  EnterCriticalSection(FLock);
  try
    if FFinished then
      raise EVideoEncoder.Create(
        'Finished video pipeline cannot request a key frame');
    Inc(FStatistics.KeyFrameRequests);
    FKeyFrameRequestPending := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAdaptiveVideoEncodingPipeline.RequestMaximumDimensions(
  AMaximumWidth, AMaximumHeight: Cardinal);
begin
  if (AMaximumWidth < VIDEO_DIMENSION_ALIGNMENT) or
    (AMaximumHeight < VIDEO_DIMENSION_ALIGNMENT) or
    ((AMaximumWidth mod VIDEO_DIMENSION_ALIGNMENT) <> 0) or
    ((AMaximumHeight mod VIDEO_DIMENSION_ALIGNMENT) <> 0) then
    raise EArgumentOutOfRangeException.Create(
      'Requested video dimensions must be positive multiples of 16');
  EnterCriticalSection(FLock);
  try
    if FFinished then
      raise EVideoEncoder.Create(
        'Finished video pipeline cannot be reconfigured');
    FRequestedMaximumWidth := AMaximumWidth;
    FRequestedMaximumHeight := AMaximumHeight;
    if Assigned(FCaptureSize) then
      FCaptureSize.SetMaximumDimensions(AMaximumWidth, AMaximumHeight);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAdaptiveVideoEncodingPipeline.RequestProfile(const AProfile: TVideoProfileConfiguration; ABitrate: Cardinal);
begin
  if (AProfile.FramesPerSecond = 0) or (AProfile.MaxWidth = 0) or
    (AProfile.MaxHeight = 0) or (ABitrate = 0) then
    raise EArgumentOutOfRangeException.Create('Invalid video profile');
  EnterCriticalSection(FLock);
  try
    FRequestedFramesPerSecond := AProfile.FramesPerSecond;
    FRequestedMaximumWidth := AProfile.MaxWidth;
    FRequestedMaximumHeight := AProfile.MaxHeight;
    FRequestedTargetBitrateBitsPerSecond := ABitrate;
    if Assigned(FCaptureSize) then
      FCaptureSize.SetMaximumDimensions(AProfile.MaxWidth, AProfile.MaxHeight);
  finally LeaveCriticalSection(FLock); end;
end;
procedure TAdaptiveVideoEncodingPipeline.RequestTargetBitrate(
  ATargetBitrateBitsPerSecond: Cardinal);
begin
  if ATargetBitrateBitsPerSecond = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Requested video target bitrate must be non-zero');
  EnterCriticalSection(FLock);
  try
    if FFinished then
      raise EVideoEncoder.Create(
        'Finished video pipeline cannot be reconfigured');
    FRequestedTargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAdaptiveVideoEncodingPipeline.Statistics: TVideoEncodingStatistics;
var Completion: IVideoEncoderInputCompletion;
begin
  EnterCriticalSection(FLock);
  try Result := FStatistics;
  finally LeaveCriticalSection(FLock); end;
  if Supports(FEncoder, IVideoEncoderInputCompletion, Completion) then
    Result.InputCompletionKnown := Completion.QueryCompletedInput(Result.LastCompletedInputTimestamp);
end;

procedure TAdaptiveVideoEncodingPipeline.AttachCaptureSizeControl(
  const Capture: IScreenCapture);
begin
  if Supports(Capture, ICaptureOutputSizeControl, FCaptureSize) then
    if not FCaptureSize.SetMaximumDimensions(FRequestedMaximumWidth, FRequestedMaximumHeight) then
      FCaptureSize:=nil;
end;

function TAdaptiveVideoEncodingPipeline.ReadyForStaticRefresh: Boolean;
var Stats: TVideoEncodingStatistics;
begin
  Stats := Statistics;
  EnterCriticalSection(FLock);
  try
    Result := not FFinished and FConfigured and
      (Stats.LastFrameTimestampMilliseconds > 0);
    if Stats.InputCompletionKnown then
      Result := Result and (Stats.LastCompletedInputTimestamp >= Stats.LastFrameTimestampMilliseconds)
    else
      Result := Result and (Stats.LastPacketTimestampMilliseconds >= Stats.LastFrameTimestampMilliseconds);
  finally LeaveCriticalSection(FLock); end;
end;

end.
