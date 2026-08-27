unit LetsAssistVideoEncodingPipeline;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TVideoPendingBytesFunction = function: QWord of object;

  TVideoQualityProfile = (
    vqpQuality,
    vqpBalanced,
    vqpDataSaver
  );

  TVideoProfileConfiguration = record
    MaxWidth: Cardinal;
    MaxHeight: Cardinal;
    FramesPerSecond: Cardinal;
    TargetBitrateBitsPerSecond: Cardinal;
  end;

  TVideoCongestionLevel = (
    vclClear,
    vclElevated,
    vclSevere
  );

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
  end;

  TVideoChangeStatistics = record
    FramesForwarded: QWord;
    DuplicateFramesDropped: QWord;
    PeriodicRefreshFrames: QWord;
    ForcedRefreshFrames: QWord;
    PacingTransitions: QWord;
    IdlePacingActive: Boolean;
    RecommendedFrameIntervalMilliseconds: Cardinal;
    CongestionLevel: TVideoCongestionLevel;
    CongestionTransitions: QWord;
    MaximumPendingBytes: QWord;
  end;

  TVideoBitrateAdaptationStatistics = record
    CurrentBitrateBitsPerSecond: Cardinal;
    MinimumBitrateBitsPerSecond: Cardinal;
    MaximumBitrateBitsPerSecond: Cardinal;
    Reductions: QWord;
    Recoveries: QWord;
  end;

  TVideoBitrateAdaptationController = class
  private
    FClearSamples: Cardinal;
    FCurrentBitrateBitsPerSecond: Cardinal;
    FElevatedSamples: Cardinal;
    FMinimumBitrateBitsPerSecond: Cardinal;
    FMaximumBitrateBitsPerSecond: Cardinal;
    FReductions: QWord;
    FRecoveries: QWord;
  public
    constructor Create(AMaximumBitrateBitsPerSecond: Cardinal;
      AMinimumBitrateBitsPerSecond: Cardinal = 0);
    function Observe(ALevel: TVideoCongestionLevel;
      ADroppedFramesSinceLastSample: QWord; out ANewBitrateBitsPerSecond:
      Cardinal): Boolean;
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
      out AMaximumWidth, AMaximumHeight: Cardinal): Boolean;
    function Statistics: TVideoResolutionAdaptationStatistics;
  end;

  TDesktopChangeVideoFrameSink = class(TInterfacedObject,
    ICaptureFrameSink, ICaptureFrameSinkLifecycle, ICapturePacingPolicy)
  private
    FActiveFrameIntervalMilliseconds: Cardinal;
    FForceNextFrame: Boolean;
    FHasPreviousFrame: Boolean;
    FIdleAfterMilliseconds: Cardinal;
    FIdleFrameIntervalMilliseconds: Cardinal;
    FIdlePacingActive: Boolean;
    FLastChangedTick: QWord;
    FLastForwardedTimestampMilliseconds: QWord;
    FLock: TRTLCriticalSection;
    FMaximumSilenceMilliseconds: Cardinal;
    FOutput: ICaptureFrameSink;
    FPendingBytes: TVideoPendingBytesFunction;
    FCongestionLevel: TVideoCongestionLevel;
    FCongestionClearPendingBytes: QWord;
    FCongestionElevatedPendingBytes: QWord;
    FCongestionSeverePendingBytes: QWord;
    FPreviousHeight: Cardinal;
    FPreviousPixelFormat: TCapturePixelFormat;
    FPreviousPixels: TBytes;
    FPreviousStride: Cardinal;
    FPreviousWidth: Cardinal;
    FStatistics: TVideoChangeStatistics;
    function FrameMatchesPrevious(const AFrame: TCaptureFrame): Boolean;
    procedure RememberFrame(const AFrame: TCaptureFrame);
  public
    constructor Create(const AOutput: ICaptureFrameSink;
      AMaximumSilenceMilliseconds: Cardinal;
      AActiveFramesPerSecond: Cardinal = 10;
      AIdleFramesPerSecond: Cardinal = 2;
      AIdleAfterMilliseconds: Cardinal = 1000;
      APendingBytes: TVideoPendingBytesFunction = nil;
      ACongestionClearPendingBytes: QWord = 32768;
      ACongestionElevatedPendingBytes: QWord = 65536;
      ACongestionSeverePendingBytes: QWord = 114688);
    destructor Destroy; override;
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure RequestRefreshFrame;
    function RecommendedFrameIntervalMilliseconds: Cardinal;
    function Statistics: TVideoChangeStatistics;
  end;

  TVideoEncodingStatistics = record
    ConfiguredHeight: Cardinal;
    ConfiguredWidth: Cardinal;
    FramesSubmitted: QWord;
    PacketsProduced: QWord;
    BytesProduced: QWord;
    LastFrameTimestampMilliseconds: QWord;
    LastPacketTimestampMilliseconds: QWord;
    LastEncodeLatencyMilliseconds: QWord;
    MaximumEncodeLatencyMilliseconds: QWord;
    TargetBitrateBitsPerSecond: Cardinal;
    BitrateReconfigurations: QWord;
    KeyFrameRequests: QWord;
    KeyFrameReconfigurations: QWord;
    ResolutionReconfigurations: QWord;
  end;

  TBackpressureVideoFrameSink = class(TInterfacedObject,
    ICaptureFrameSink, ICaptureFrameSinkLifecycle)
  private
    FLock: TRTLCriticalSection;
    FMaximumPendingBytes: QWord;
    FOutput: ICaptureFrameSink;
    FPendingBytes: TVideoPendingBytesFunction;
    FStatistics: TVideoBackpressureStatistics;
  public
    constructor Create(const AOutput: ICaptureFrameSink;
      APendingBytes: TVideoPendingBytesFunction; AMaximumPendingBytes: QWord);
    destructor Destroy; override;
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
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
    FLock: TRTLCriticalSection;
    FMaximumHeight: Cardinal;
    FMaximumWidth: Cardinal;
    FRequestedMaximumHeight: Cardinal;
    FRequestedMaximumWidth: Cardinal;
    FOutput: IEncodedVideoPacketSink;
    FStatistics: TVideoEncodingStatistics;
    FTargetBitrateBitsPerSecond: Cardinal;
    FRequestedTargetBitrateBitsPerSecond: Cardinal;
    FKeyFrameRequestPending: Boolean;
  public
    constructor Create(const AEncoder: IVideoEncoder;
      const AConfigurationOutput: IVideoEncoderConfigurationSink;
      const AOutput: IEncodedVideoPacketSink; AFramesPerSecond,
      ATargetBitrateBitsPerSecond: Cardinal; AMaximumWidth: Cardinal = 1280;
      AMaximumHeight: Cardinal = 720);
    destructor Destroy; override;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    procedure CaptureStarted;
    procedure CaptureStopping;
    procedure Finish;
    function IsConfigured: Boolean;
    procedure RequestKeyFrame;
    procedure RequestMaximumDimensions(AMaximumWidth,
      AMaximumHeight: Cardinal);
    procedure RequestTargetBitrate(ATargetBitrateBitsPerSecond: Cardinal);
    function Statistics: TVideoEncodingStatistics;
  end;

function CalculateVideoRateStatistics(const APrevious, ACurrent:
  TVideoRateSnapshot; out AStatistics: TVideoRateStatistics): Boolean;
function VideoCongestionLevelName(ALevel: TVideoCongestionLevel): string;
function VideoResolutionAdaptationLevelName(
  ALevel: TVideoResolutionAdaptationLevel): string;
function VideoQualityProfileName(AProfile: TVideoQualityProfile): string;
function VideoQualityProfileConfiguration(AProfile: TVideoQualityProfile):
  TVideoProfileConfiguration;

implementation

const
  VIDEO_DIMENSION_ALIGNMENT = 16;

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
        Result.FramesPerSecond := 10;
        Result.TargetBitrateBitsPerSecond := 8000000;
      end;
    vqpDataSaver:
      begin
        Result.MaxWidth := 1280;
        Result.MaxHeight := 720;
        Result.FramesPerSecond := 5;
        Result.TargetBitrateBitsPerSecond := 2000000;
      end;
  else
    Result.MaxWidth := 1920;
    Result.MaxHeight := 1200;
    Result.FramesPerSecond := 10;
    Result.TargetBitrateBitsPerSecond := 5000000;
  end;
end;

constructor TVideoBitrateAdaptationController.Create(
  AMaximumBitrateBitsPerSecond: Cardinal;
  AMinimumBitrateBitsPerSecond: Cardinal);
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
end;

function TVideoBitrateAdaptationController.Observe(
  ALevel: TVideoCongestionLevel; ADroppedFramesSinceLastSample: QWord;
  out ANewBitrateBitsPerSecond: Cardinal): Boolean;
var
  Candidate: Cardinal;
  Previous: Cardinal;
  ReduceNow: Boolean;
begin
  Previous := FCurrentBitrateBitsPerSecond;
  ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  ReduceNow := False;
  case ALevel of
    vclClear:
      begin
        FElevatedSamples := 0;
        Inc(FClearSamples);
        if (FClearSamples >= 3) and
          (FCurrentBitrateBitsPerSecond < FMaximumBitrateBitsPerSecond) then
        begin
          Candidate := FCurrentBitrateBitsPerSecond +
            FMaximumBitrateBitsPerSecond div 10;
          if (Candidate < FCurrentBitrateBitsPerSecond) or
            (Candidate > FMaximumBitrateBitsPerSecond) then
            Candidate := FMaximumBitrateBitsPerSecond;
          FCurrentBitrateBitsPerSecond := Candidate;
          FClearSamples := 0;
          Inc(FRecoveries);
        end;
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
    FElevatedSamples := 0;
    ReduceNow := True;
  end;
  if ReduceNow and
    (FCurrentBitrateBitsPerSecond > FMinimumBitrateBitsPerSecond) then
  begin
    Candidate := FCurrentBitrateBitsPerSecond -
      FCurrentBitrateBitsPerSecond div 4;
    if Candidate < FMinimumBitrateBitsPerSecond then
      Candidate := FMinimumBitrateBitsPerSecond;
    FCurrentBitrateBitsPerSecond := Candidate;
    FElevatedSamples := 0;
    Inc(FReductions);
  end;
  ANewBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  Result := ANewBitrateBitsPerSecond <> Previous;
end;

function TVideoBitrateAdaptationController.Statistics:
  TVideoBitrateAdaptationStatistics;
begin
  Result := Default(TVideoBitrateAdaptationStatistics);
  Result.CurrentBitrateBitsPerSecond := FCurrentBitrateBitsPerSecond;
  Result.MinimumBitrateBitsPerSecond := FMinimumBitrateBitsPerSecond;
  Result.MaximumBitrateBitsPerSecond := FMaximumBitrateBitsPerSecond;
  Result.Reductions := FReductions;
  Result.Recoveries := FRecoveries;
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
var
  NewLevel: TVideoResolutionAdaptationLevel;
  RatioPercent: QWord;
begin
  RatioPercent := (QWord(ACurrentBitrateBitsPerSecond) * 100) div
    FMaximumBitrateBitsPerSecond;
  NewLevel := FCurrentLevel;
  case FCurrentLevel of
    vralFull:
      if RatioPercent <= 35 then
        NewLevel := vralMinimum
      else if RatioPercent <= 60 then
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
  ACongestionSeverePendingBytes: QWord);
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
  FCongestionClearPendingBytes := ACongestionClearPendingBytes;
  FCongestionElevatedPendingBytes := ACongestionElevatedPendingBytes;
  FCongestionSeverePendingBytes := ACongestionSeverePendingBytes;
  FStatistics.RecommendedFrameIntervalMilliseconds :=
    FActiveFrameIntervalMilliseconds;
end;

destructor TDesktopChangeVideoFrameSink.Destroy;
begin
  FOutput := nil;
  FPreviousPixels := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TDesktopChangeVideoFrameSink.FrameMatchesPrevious(
  const AFrame: TCaptureFrame): Boolean;
begin
  Result := FHasPreviousFrame and
    (AFrame.Width = FPreviousWidth) and
    (AFrame.Height = FPreviousHeight) and
    (AFrame.Stride = FPreviousStride) and
    (AFrame.PixelFormat = FPreviousPixelFormat) and
    (Length(AFrame.Pixels) = Length(FPreviousPixels));
  if Result and (Length(AFrame.Pixels) > 0) then
    Result := CompareByte(AFrame.Pixels[0], FPreviousPixels[0],
      Length(AFrame.Pixels)) = 0;
end;

procedure TDesktopChangeVideoFrameSink.RememberFrame(
  const AFrame: TCaptureFrame);
begin
  FPreviousWidth := AFrame.Width;
  FPreviousHeight := AFrame.Height;
  FPreviousStride := AFrame.Stride;
  FPreviousPixelFormat := AFrame.PixelFormat;
  FPreviousPixels := Copy(AFrame.Pixels);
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
  if Supports(FOutput, ICaptureFrameSinkLifecycle, Lifecycle) then
    Lifecycle.CaptureStopping;
end;

procedure TDesktopChangeVideoFrameSink.ConsumeFrame(
  const AFrame: TCaptureFrame);
var
  ForceFrame: Boolean;
  IsDuplicate: Boolean;
  IsPeriodicRefresh: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    ForceFrame := FForceNextFrame;
    FForceNextFrame := False;
    IsDuplicate := FrameMatchesPrevious(AFrame);
    IsPeriodicRefresh := (FMaximumSilenceMilliseconds > 0) and IsDuplicate and
      (AFrame.TimestampMilliseconds >= FLastForwardedTimestampMilliseconds) and
      (AFrame.TimestampMilliseconds - FLastForwardedTimestampMilliseconds >=
        FMaximumSilenceMilliseconds);
    if IsDuplicate and not IsPeriodicRefresh and not ForceFrame then
    begin
      Inc(FStatistics.DuplicateFramesDropped);
      Exit;
    end;
    if not IsDuplicate then
    begin
      RememberFrame(AFrame);
      FLastChangedTick := GetTickCount64;
    end
    else if ForceFrame then
      Inc(FStatistics.ForcedRefreshFrames)
    else
      Inc(FStatistics.PeriodicRefreshFrames);
    FLastForwardedTimestampMilliseconds := AFrame.TimestampMilliseconds;
    Inc(FStatistics.FramesForwarded);
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumeFrame(AFrame);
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

function TDesktopChangeVideoFrameSink.RecommendedFrameIntervalMilliseconds:
  Cardinal;
var
  CongestionInterval: Cardinal;
  Idle: Boolean;
  NowTick: QWord;
  PendingBytes: QWord;
  PreviousCongestionLevel: TVideoCongestionLevel;
begin
  NowTick := GetTickCount64;
  if Assigned(FPendingBytes) then
    PendingBytes := FPendingBytes()
  else
    PendingBytes := 0;
  EnterCriticalSection(FLock);
  try
    Idle := (FLastChangedTick > 0) and (NowTick >= FLastChangedTick) and
      (NowTick - FLastChangedTick >= FIdleAfterMilliseconds);
    if Idle <> FIdlePacingActive then
    begin
      FIdlePacingActive := Idle;
      Inc(FStatistics.PacingTransitions);
    end;
    FStatistics.IdlePacingActive := Idle;
    if Idle then
      Result := FIdleFrameIntervalMilliseconds
    else
      Result := FActiveFrameIntervalMilliseconds;
    PreviousCongestionLevel := FCongestionLevel;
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
    case FCongestionLevel of
      vclClear: CongestionInterval := 0;
      vclElevated: CongestionInterval := 200;
      vclSevere: CongestionInterval := 500;
    else
      CongestionInterval := 0;
    end;
    if CongestionInterval > Result then
      Result := CongestionInterval;
    if PendingBytes > FStatistics.MaximumPendingBytes then
      FStatistics.MaximumPendingBytes := PendingBytes;
    FStatistics.CongestionLevel := FCongestionLevel;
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
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TBackpressureVideoFrameSink.Create(
  const AOutput: ICaptureFrameSink; APendingBytes: TVideoPendingBytesFunction;
  AMaximumPendingBytes: QWord);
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
  FMaximumPendingBytes := AMaximumPendingBytes;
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
var
  PendingBytes: QWord;
begin
  PendingBytes := FPendingBytes();
  EnterCriticalSection(FLock);
  try
    if PendingBytes > FStatistics.MaximumPendingBytes then
      FStatistics.MaximumPendingBytes := PendingBytes;
    if PendingBytes > FMaximumPendingBytes then
    begin
      Inc(FStatistics.FramesDropped);
      Exit;
    end;
    Inc(FStatistics.FramesForwarded);
  finally
    LeaveCriticalSection(FLock);
  end;
  FOutput.ConsumeFrame(AFrame);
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

procedure PrepareEncoderFrame(const ASource: TCaptureFrame;
  AMaximumWidth, AMaximumHeight: Cardinal; out ADestination: TCaptureFrame;
  out AUsesDestination: Boolean);
var
  DestinationOffset: QWord;
  SourceOffset: QWord;
  SourceX: Cardinal;
  SourceY: Cardinal;
  TargetHeight: Cardinal;
  TargetWidth: Cardinal;
  X: Cardinal;
  Y: Cardinal;
begin
  if (ASource.Width = 0) or (ASource.Height = 0) or
    (ASource.Stride < ASource.Width * 4) or
    (Length(ASource.Pixels) < QWord(ASource.Stride) * ASource.Height) then
    raise EVideoEncoder.Create('Captured BGRA frame geometry is invalid');
  TargetWidth := ASource.Width;
  TargetHeight := ASource.Height;
  if TargetWidth > AMaximumWidth then
  begin
    TargetHeight := Cardinal((QWord(TargetHeight) * AMaximumWidth) div
      TargetWidth);
    TargetWidth := AMaximumWidth;
  end;
  if TargetHeight > AMaximumHeight then
  begin
    TargetWidth := Cardinal((QWord(TargetWidth) * AMaximumHeight) div
      TargetHeight);
    TargetHeight := AMaximumHeight;
  end;
  TargetWidth := TargetWidth and not Cardinal(VIDEO_DIMENSION_ALIGNMENT - 1);
  TargetHeight := TargetHeight and not Cardinal(VIDEO_DIMENSION_ALIGNMENT - 1);
  if (TargetWidth < VIDEO_DIMENSION_ALIGNMENT) or
    (TargetHeight < VIDEO_DIMENSION_ALIGNMENT) then
    raise EVideoEncoder.Create('Captured frame is too small for H.264');
  AUsesDestination := (TargetWidth <> ASource.Width) or
    (TargetHeight <> ASource.Height);
  if not AUsesDestination then
    Exit;
  ADestination := Default(TCaptureFrame);
  ADestination.Width := TargetWidth;
  ADestination.Height := TargetHeight;
  ADestination.Stride := TargetWidth * 4;
  ADestination.PixelFormat := ASource.PixelFormat;
  ADestination.TimestampMilliseconds := ASource.TimestampMilliseconds;
  SetLength(ADestination.Pixels,
    QWord(ADestination.Stride) * ADestination.Height);
  for Y := 0 to TargetHeight - 1 do
  begin
    SourceY := Cardinal((QWord(Y) * ASource.Height) div TargetHeight);
    for X := 0 to TargetWidth - 1 do
    begin
      SourceX := Cardinal((QWord(X) * ASource.Width) div TargetWidth);
      SourceOffset := QWord(SourceY) * ASource.Stride + QWord(SourceX) * 4;
      DestinationOffset := QWord(Y) * ADestination.Stride + QWord(X) * 4;
      Move(ASource.Pixels[SourceOffset],
        ADestination.Pixels[DestinationOffset], 4);
    end;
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
    Inc(FStatistics.BytesProduced, Length(APacket.Data));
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
  AMaximumHeight: Cardinal);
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
  FTargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  FRequestedTargetBitrateBitsPerSecond := ATargetBitrateBitsPerSecond;
  FMaximumWidth := AMaximumWidth;
  FMaximumHeight := AMaximumHeight;
  FRequestedMaximumWidth := AMaximumWidth;
  FRequestedMaximumHeight := AMaximumHeight;
end;

destructor TAdaptiveVideoEncodingPipeline.Destroy;
begin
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
  KeyFrameRequested: Boolean;
  RequestedMaximumHeight: Cardinal;
  RequestedMaximumWidth: Cardinal;
  PacketSink: IEncodedVideoPacketSink;
  RequestedTargetBitrate: Cardinal;
  WasBitrateReconfiguration: Boolean;
  WasKeyFrameReconfiguration: Boolean;
  WasResolutionReconfiguration: Boolean;
  UsesPreparedFrame: Boolean;
begin
  if FFinished then
    raise EVideoEncoder.Create('Video encoding pipeline is already finished');
  EncoderFrame := Default(TCaptureFrame);
  EnterCriticalSection(FLock);
  try
    RequestedTargetBitrate := FRequestedTargetBitrateBitsPerSecond;
    RequestedMaximumWidth := FRequestedMaximumWidth;
    RequestedMaximumHeight := FRequestedMaximumHeight;
    KeyFrameRequested := FKeyFrameRequestPending;
    FKeyFrameRequestPending := False;
  finally
    LeaveCriticalSection(FLock);
  end;
  PrepareEncoderFrame(AFrame, RequestedMaximumWidth,
    RequestedMaximumHeight, EncoderFrame, UsesPreparedFrame);
  try
    WasBitrateReconfiguration := FConfigured and
      (RequestedTargetBitrate <> FTargetBitrateBitsPerSecond);
    WasKeyFrameReconfiguration := FConfigured and KeyFrameRequested;
    WasResolutionReconfiguration := FConfigured and
      ((RequestedMaximumWidth <> FMaximumWidth) or
      (RequestedMaximumHeight <> FMaximumHeight));
    if WasBitrateReconfiguration or WasKeyFrameReconfiguration or
      WasResolutionReconfiguration then
    begin
      FEncoder.Reset;
      FConfigured := False;
    end;
    FTargetBitrateBitsPerSecond := RequestedTargetBitrate;
    FMaximumWidth := RequestedMaximumWidth;
    FMaximumHeight := RequestedMaximumHeight;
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
        FEncoder.Configure(Configuration);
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
    Inc(FStatistics.BytesProduced, Length(APacket.Data));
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
  finally
    LeaveCriticalSection(FLock);
  end;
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

function TAdaptiveVideoEncodingPipeline.Statistics:
  TVideoEncodingStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
