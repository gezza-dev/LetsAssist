program VideoEncodingTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistTransportIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline,
  LetsAssistVideoRecovery,
  LetsAssistProtocol,
  SysUtils;

type
  TDeterministicEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FFrameNumber: Cardinal;
  public
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

  { Mirrors a platform encoder that can arm a key frame through ICodecAPI
    instead of being rebuilt. }
  TKeyFrameControlEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderRecoveryState, IVideoEncoderInputCompletion)
  private
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FKeyFramePending: Boolean;
  public
    BitratesApplied: Cardinal;
    ConfigureCount: Cardinal;
    KeyFramesArmed: Cardinal;
    LastBitrate: Cardinal;
    ResetCount: Cardinal;
    SupportsDynamicBitrate: Boolean;
    ConfirmsBitrate, RateRejected: Boolean;
    AppliedBitrate: Cardinal;
    PacketTimestampOffset:QWord;
    DeferPacket:Boolean;
    CompletionKnown:Boolean;
    CompletedTimestamp:QWord;
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function RequestKeyFrame: Boolean;
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
    function NeedsReconfiguration: Boolean;
    function QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
    function QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
  end;

  TPacketCollector = class(TInterfacedObject, IEncodedVideoPacketSink)
  private
    FBytes: QWord;
    FCodecConfigurationPackets: Cardinal;
    FEndPackets: Cardinal;
    FFramePackets: Cardinal;
    FKeyFrames: Cardinal;
  public
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

  TConfigurationCollector = class(TInterfacedObject,
    IVideoEncoderConfigurationSink)
  public
    Configuration: TVideoEncoderConfiguration;
    Count: Cardinal;
    procedure SendConfiguration(
      const AConfiguration: TVideoEncoderConfiguration);
  end;

  TCountingCaptureSink = class(TInterfacedObject, ICaptureFrameSink)
  public
    Count: Cardinal;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
  end;

  TPendingBytesSource = class
  public
    Value: QWord;
    function PendingBytes: QWord;
  end;

  TTransportStatisticsSource = class
  public
    Value: TVideoTransportSendStatistics;
    function Statistics: TVideoTransportSendStatistics;
  end;

  TDeferredTestSurface = class(TInterfacedObject, ICaptureFrameSurface)
  public
    Materializations: Cardinal;
    function BackendName: string;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

function TKeyFrameControlEncoder.EncoderName: string;
begin
  Result := 'Key-frame control test encoder';
end;

procedure TKeyFrameControlEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  FConfiguration := AConfiguration;
  FConfigured := True;
  Inc(ConfigureCount);
end;

procedure TKeyFrameControlEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
var
  Packet: TEncodedVideoPacket;
begin
  if not FConfigured then
    raise EVideoEncoder.Create('Test encoder is not configured');
  if DeferPacket then Exit;
  Packet := Default(TEncodedVideoPacket);
  try
    Packet.Codec := vcH264;
    Packet.TimestampMilliseconds := AFrame.TimestampMilliseconds+PacketTimestampOffset;
    Packet.DurationMilliseconds := 40;
    if FKeyFramePending then
    begin
      Include(Packet.Flags, vpfKeyFrame);
      FKeyFramePending := False;
    end;
    SetLength(Packet.Data, 8);
    APacketSink.ConsumePacket(Packet);
  finally
    ClearEncodedVideoPacket(Packet);
  end;
end;

procedure TKeyFrameControlEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
end;

procedure TKeyFrameControlEncoder.Reset;
begin
  FConfigured := False;
  FKeyFramePending := False;
  RateRejected := False;
  Inc(ResetCount);
end;

function TKeyFrameControlEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

function TKeyFrameControlEncoder.RequestKeyFrame: Boolean;
begin
  FKeyFramePending := True;
  Inc(KeyFramesArmed);
  Result := True;
end;

function TKeyFrameControlEncoder.SetTargetBitrate(
  ABitsPerSecond: Cardinal): Boolean;
begin
  if not SupportsDynamicBitrate then
    Exit(False);
  LastBitrate := ABitsPerSecond;
  Inc(BitratesApplied);
  Result := True;
end;

function TKeyFrameControlEncoder.NeedsReconfiguration: Boolean;
begin Result := RateRejected; end;
function TKeyFrameControlEncoder.QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
begin Result := ConfirmsBitrate; BitsPerSecond := AppliedBitrate; end;

function TDeterministicEncoder.EncoderName: string;
begin
  Result := 'Deterministic test encoder';
end;

procedure TDeterministicEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  FConfiguration := AConfiguration;
  FFrameNumber := 0;
  FConfigured := True;
end;

procedure TDeterministicEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
var
  Packet: TEncodedVideoPacket;
begin
  if not FConfigured then
    raise EVideoEncoder.Create('Test encoder is not configured');
  if (AFrame.Width <> FConfiguration.Width) or
    (AFrame.Height <> FConfiguration.Height) then
    raise EVideoEncoder.Create('Test frame dimensions do not match configuration');
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Packet sink is required');
  Packet := Default(TEncodedVideoPacket);
  try
    Packet.Codec := vcH264;
    Packet.TimestampMilliseconds := AFrame.TimestampMilliseconds;
    Packet.DurationMilliseconds := 40;
    if FFrameNumber = 0 then
      Include(Packet.Flags, vpfKeyFrame);
    SetLength(Packet.Data, 8);
    Packet.Data[0] := Byte(FFrameNumber and $FF);
    Packet.Data[1] := Byte(AFrame.Width and $FF);
    Packet.Data[2] := Byte(AFrame.Height and $FF);
    Packet.Data[3] := Byte(Length(AFrame.Pixels) and $FF);
    APacketSink.ConsumePacket(Packet);
    Inc(FFrameNumber);
  finally
    ClearEncodedVideoPacket(Packet);
  end;
end;

procedure TDeterministicEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
var
  Packet: TEncodedVideoPacket;
begin
  if not FConfigured then
    Exit;
  Packet := Default(TEncodedVideoPacket);
  try
    Packet.Codec := vcH264;
    Packet.Flags := [vpfEndOfStream];
    APacketSink.ConsumePacket(Packet);
  finally
    ClearEncodedVideoPacket(Packet);
  end;
end;

procedure TDeterministicEncoder.Reset;
begin
  FConfigured := False;
  FConfiguration := Default(TVideoEncoderConfiguration);
  FFrameNumber := 0;
end;

function TDeterministicEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

procedure TPacketCollector.ConsumePacket(const APacket: TEncodedVideoPacket);
begin
  if APacket.Codec <> vcH264 then
    raise Exception.Create('Collector received an unexpected codec');
  Inc(FBytes, Length(APacket.Data));
  if vpfCodecConfiguration in APacket.Flags then
    Inc(FCodecConfigurationPackets)
  else if vpfEndOfStream in APacket.Flags then
    Inc(FEndPackets)
  else
    Inc(FFramePackets);
  if vpfKeyFrame in APacket.Flags then
    Inc(FKeyFrames);
end;

procedure TConfigurationCollector.SendConfiguration(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  Configuration := AConfiguration;
  Inc(Count);
end;

procedure TCountingCaptureSink.ConsumeFrame(const AFrame: TCaptureFrame);
begin
  if (AFrame.Width = 0) or (AFrame.Height = 0) or
    not CaptureFrameHasStorage(AFrame) then
    raise Exception.Create('Counting sink received an invalid frame');
  Inc(Count);
end;

function TDeferredTestSurface.BackendName: string;
begin
  Result := 'Deferred test surface';
end;

procedure TDeferredTestSurface.Materialize(out APixels: TBytes;
  out AStride: Cardinal);
begin
  Inc(Materializations);
  AStride := 16;
  SetLength(APixels, 32);
end;

function TPendingBytesSource.PendingBytes: QWord;
begin
  Result := Value;
end;

function TTransportStatisticsSource.Statistics:
  TVideoTransportSendStatistics;
begin
  Result := Value;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function MakeFrame(ATimestamp: QWord): TCaptureFrame;
begin
  Result := Default(TCaptureFrame);
  Result.Width := 4;
  Result.Height := 2;
  Result.Stride := 16;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := ATimestamp;
  SetLength(Result.Pixels, 32);
end;

procedure TestConfigurationValidation;
var
  Configuration: TVideoEncoderConfiguration;
  Rejected: Boolean;
begin
  Configuration := DefaultH264EncoderConfiguration(1920, 1080, 30, 4000000);
  Check(Configuration.Codec = vcH264, 'Default encoder codec is not H.264');
  Rejected := False;
  try
    DefaultH264EncoderConfiguration(1919, 1080, 30, 4000000);
  except
    on E: EVideoEncoder do
      Rejected := True;
  end;
  Check(Rejected, 'Encoder configuration accepted an odd width');
end;

procedure TestVideoQualityProfiles;
var
  Profile: TVideoProfileConfiguration;
begin
  Profile := VideoQualityProfileConfiguration(vqpQuality);
  Check((VideoQualityProfileName(vqpQuality) = 'Quality') and
    (Profile.MaxWidth = 2560) and (Profile.MaxHeight = 1440) and
    (Profile.FramesPerSecond = 60) and
    (Profile.IdleFramesPerSecond = 10) and
    (Profile.TargetBitrateBitsPerSecond = 8000000),
    'Quality video profile is invalid');
  Profile := VideoQualityProfileConfiguration(vqpBalanced);
  Check((VideoQualityProfileName(vqpBalanced) = 'Balanced') and
    (Profile.MaxWidth = 1920) and (Profile.MaxHeight = 1200) and
    (Profile.FramesPerSecond = 30) and
    (Profile.IdleFramesPerSecond = 8) and
    (Profile.TargetBitrateBitsPerSecond = 5000000),
    'Balanced video profile is invalid');
  Profile := VideoQualityProfileConfiguration(vqpDataSaver);
  Check((VideoQualityProfileName(vqpDataSaver) = 'Data saver') and
    (Profile.MaxWidth = 1280) and (Profile.MaxHeight = 720) and
    (Profile.FramesPerSecond = 12) and
    (Profile.IdleFramesPerSecond = 5) and
    (Profile.TargetBitrateBitsPerSecond = 2000000),
    'Data-saver video profile is invalid');
end;

procedure TestVideoRateStatistics;
var
  Current: TVideoRateSnapshot;
  Previous: TVideoRateSnapshot;
  Statistics: TVideoRateStatistics;
begin
  Previous := Default(TVideoRateSnapshot);
  Previous.TimestampMilliseconds := 1000;
  Previous.InputFrames := 10;
  Previous.OutputFrames := 8;
  Previous.PayloadBytes := 100000;
  Current := Previous;
  Current.TimestampMilliseconds := 6000;
  Current.InputFrames := 60;
  Current.OutputFrames := 48;
  Current.PayloadBytes := 1100000;
  Check(CalculateVideoRateStatistics(Previous, Current, Statistics),
    'Video rate calculation rejected a valid monotonic sample');
  Check((Statistics.IntervalMilliseconds = 5000) and
    (Statistics.InputFramesPerSecondTenths = 100) and
    (Statistics.OutputFramesPerSecondTenths = 80) and
    (Statistics.PayloadBitrateBitsPerSecond = 1600000),
    'Video rate calculation produced invalid rates');
  Current.TimestampMilliseconds := Previous.TimestampMilliseconds;
  Check(not CalculateVideoRateStatistics(Previous, Current, Statistics),
    'Video rate calculation accepted an empty interval');
  Current.TimestampMilliseconds := 6000;
  Current.InputFrames := Previous.InputFrames - 1;
  Check(not CalculateVideoRateStatistics(Previous, Current, Statistics),
    'Video rate calculation accepted a counter regression');
end;

procedure TestBitrateAdaptation;
var
  Bitrate: Cardinal;
  Controller: TVideoBitrateAdaptationController;
  Statistics: TVideoBitrateAdaptationStatistics;
begin
  Controller := TVideoBitrateAdaptationController.Create(2000000, 500000);
  try
    Check(not Controller.ObserveAt(vclElevated, 0, True, 0, Bitrate) and
      (Bitrate = 2000000),
      'Adaptive bitrate reacted to one elevated sample');
    Check(Controller.ObserveAt(vclElevated, 0, True, 1000, Bitrate) and
      (Bitrate = 1500000),
      'Adaptive bitrate did not reduce after sustained congestion');
    Check(not Controller.ObserveAt(vclClear, 4, True, 2000, Bitrate) and
      (Bitrate = 1500000),
      'Adaptive bitrate ignored its reconfiguration cooldown');
    Check(Controller.ObserveAt(vclClear, 4, True, 21000, Bitrate) and
      (Bitrate = 1125000),
      'Adaptive bitrate did not react to a sustained drop burst');
    Check(not Controller.ObserveAt(vclClear, 0, True, 22000, Bitrate),
      'Adaptive bitrate recovered before six clear samples');
    Check(not Controller.ObserveAt(vclClear, 0, True, 23000, Bitrate),
      'Adaptive bitrate recovered after only two clear samples');
    Check(not Controller.ObserveAt(vclClear, 0, True, 24000, Bitrate),
      'Adaptive bitrate recovered after only three clear samples');
    Check(not Controller.ObserveAt(vclClear, 0, True, 25000, Bitrate),
      'Adaptive bitrate recovered after only four clear samples');
    Check(not Controller.ObserveAt(vclClear, 0, True, 26000, Bitrate),
      'Adaptive bitrate recovered after only five clear samples');
    Check(Controller.ObserveAt(vclClear, 0, True, 41000, Bitrate) and
      (Bitrate = 1325000),
      'Adaptive bitrate recovery step is invalid');
    Check(not Controller.ObserveAt(vclSevere, 0, True, 42000, Bitrate),
      'Severe congestion bypassed the bitrate cooldown');
    Check(Controller.ObserveAt(vclSevere, 0, True, 61000, Bitrate) and
      (Bitrate = 993750),
      'Adaptive bitrate did not react immediately to severe congestion');
    Statistics := Controller.Statistics;
    Check((Statistics.Reductions = 3) and (Statistics.Recoveries = 1) and
      (Statistics.CurrentBitrateBitsPerSecond = 993750) and
      (Statistics.MinimumBitrateBitsPerSecond = 500000) and
      (Statistics.MaximumBitrateBitsPerSecond = 2000000),
      'Adaptive bitrate statistics are invalid');
    Check(Statistics.CooldownSuppressions >= 2,
      'Adaptive bitrate cooldown suppressions were not counted');
  finally
    Controller.Free;
  end;
end;

procedure TestBitrateRecoveryGate;
var
  Bitrate: Cardinal;
  Controller: TVideoBitrateAdaptationController;
  I: Integer;
begin
  Controller := TVideoBitrateAdaptationController.Create(2000000, 500000, 0);
  try
    Check(Controller.Observe(vclSevere, 0, Bitrate) and
      (Bitrate = 1500000),
      'Bitrate recovery gate setup did not reduce immediately');
    for I := 1 to 5 do
      Check(not Controller.Observe(vclClear, 0, False, Bitrate) and
        (Bitrate = 1500000),
        'Bitrate recovered while encoder health gate was closed');
    for I := 1 to 5 do
      Check(not Controller.Observe(vclClear, 0, True, Bitrate),
        'Bitrate recovery gate opened before six healthy samples');
    Check(Controller.Observe(vclClear, 0, True, Bitrate) and
      (Bitrate = 1700000),
      'Bitrate recovery gate did not open after six healthy samples');
  finally
    Controller.Free;
  end;
end;

procedure TestBitrateFastReductionCooldown;
var
  Bitrate: Cardinal;
  Controller: TVideoBitrateAdaptationController;
begin
  Controller := TVideoBitrateAdaptationController.Create(8000000, 2000000);
  try
    Check(Controller.ObserveAt(vclSevere, 0, True, 0, Bitrate) and
      (Bitrate = 6000000),
      'Fast bitrate reduction setup did not reduce immediately');
    Check(not Controller.ObserveAt(vclSevere, 0, True, 4999, Bitrate) and
      (Bitrate = 6000000),
      'Fast bitrate reduction ignored its five-second guard');
    Check(Controller.ObserveAt(vclSevere, 0, True, 5000, Bitrate) and
      (Bitrate = 4500000),
      'Fast bitrate reduction did not react after five seconds');
  finally
    Controller.Free;
  end;
end;

procedure TestResolutionAdaptation;
var
  Controller: TVideoResolutionAdaptationController;
  Height: Cardinal;
  Statistics: TVideoResolutionAdaptationStatistics;
  Width: Cardinal;
begin
  Controller := TVideoResolutionAdaptationController.Create(
    1280, 720, 2000000);
  try
    Check(not Controller.Observe(1500000, Width, Height) and
      (Width = 1280) and (Height = 720),
      'Adaptive resolution reduced above its threshold');
    Check(Controller.Observe(1200000, Width, Height) and
      (Width = 960) and (Height = 528),
      'Adaptive resolution did not enter its reduced tier');
    Check(not Controller.Observe(1500000, Width, Height),
      'Adaptive resolution recovered without hysteresis');
    Check(Controller.Observe(1800000, Width, Height) and
      (Width = 1280) and (Height = 720),
      'Adaptive resolution did not recover its full tier');
    Check(Controller.Observe(700000, Width, Height) and
      (Width = 640) and (Height = 352),
      'Adaptive resolution did not enter its minimum tier');
    Check(Controller.Observe(1200000, Width, Height) and
      (Width = 960) and (Height = 528),
      'Adaptive resolution did not recover one tier at a time');
    Statistics := Controller.Statistics;
    Check((Statistics.CurrentLevel = vralReduced) and
      (Statistics.Reductions = 2) and (Statistics.Recoveries = 2) and
      (Statistics.CurrentMaximumWidth = 960) and
      (Statistics.CurrentMaximumHeight = 528),
      'Adaptive resolution statistics are invalid');
  finally
    Controller.Free;
  end;
end;

procedure TestResolutionRequiresExternalPressure;
var
  Controller: TVideoResolutionAdaptationController;
  Height: Cardinal;
  Width: Cardinal;
begin
  Controller := TVideoResolutionAdaptationController.Create(1920, 1200,
    5000000);
  try
    Check(not Controller.Observe(2500000, False, Width, Height) and
      (Width = 1920) and (Height = 1200),
      'Local encoder pressure reduced the video resolution');
    Check(Controller.Observe(2500000, True, Width, Height) and
      (Width = 1440) and (Height = 896),
      'Receiver or network pressure did not reduce video resolution');
  finally
    Controller.Free;
  end;
end;

procedure TestReceiverFeedbackCongestion;
begin
  Check(VideoReceiverCongestionLevel(156, 27, 21, 3, 166) = vclClear,
    'Normal low-rate display replacement was treated as congestion');
  Check(VideoReceiverCongestionLevel(94, 62, 56, 4, 290) = vclClear,
    'Healthy assistant display telemetry was treated as congestion');
  Check(VideoReceiverCongestionLevel(62, 82, 43, 20, 343) = vclSevere,
    'Severe stale-frame replacement at low queue latency was not detected');
  Check(VideoReceiverCongestionLevel(47, 84, 60, 6, 360) = vclElevated,
    'Sustained receiver frame replacement was not detected');
  Check(VideoReceiverCongestionLevel(300, 100, 40, 6, 400) = vclSevere,
    'Severe assistant display backlog was not detected');
  Check(VideoReceiverCongestionLevel(260, 80, 70, 0, 400) = vclElevated,
    'Elevated assistant display queue was not detected');
  Check(VideoReceiverCongestionLevel(0, 100, 100, 0, 960) = vclSevere,
    'Severe assistant CPU pressure was not detected');
  { The 0.3.88 session, verbatim: fourteen consecutive seconds in which the
    assistant reported a dead decoder and the sender answered with no pacing
    and no bitrate change, because every severe rule needed decoded >= 5 FPS
    before any ratio could trip. The queue reads a healthy 15 ms precisely
    because the backlog had just been discarded. }
  Check(VideoReceiverCongestionLevel(15, 0, 0, 22, 14) = vclSevere,
    'A receiver decoding nothing while discarding frames read as healthy');
  Check(VideoReceiverCongestionLevel(78, 49, 49, 19, 39) = vclSevere,
    'The onset of receiver starvation was not detected');
  Check(VideoReceiverCongestionLevel(15, 0, 0, 6, 14) = vclElevated,
    'Early receiver starvation was not detected');
  { An idle desktop must stay clear: the sender drops duplicates, so nothing
    arrives and nothing goes stale. Frames dying is the discriminator, not the
    decoded rate. }
  Check(VideoReceiverCongestionLevel(0, 0, 0, 0, 20) = vclClear,
    'An idle receiver was treated as starved');
  Check(VideoReceiverCongestionLevel(15, 0, 0, 2, 20) = vclClear,
    'Isolated frame replacement on an idle receiver was treated as starved');
  Check(VideoBitrateCongestionLevel(vclClear, vclClear) = vclClear,
    'Receiver-only display pressure leaked into bitrate adaptation');
  Check(VideoBitrateCongestionLevel(vclElevated, vclClear) = vclElevated,
    'Network pressure did not control bitrate adaptation');
  Check(VideoBitrateCongestionLevel(vclClear, vclSevere) = vclSevere,
    'Sender pressure did not control bitrate adaptation');
  Check(not ShouldReduceVideoResolution(vclSevere, vclClear),
    'Network pressure alone allowed a resolution reduction');
  Check(not ShouldReduceVideoResolution(vclClear, vclSevere),
    'Assistant pressure alone allowed a resolution reduction');
  Check(ShouldReduceVideoResolution(vclSevere, vclSevere),
    'Confirmed end-to-end pressure did not allow a resolution reduction');
end;

procedure TestPipeline;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Configuration := DefaultH264EncoderConfiguration(4, 2, 25, 1000000);
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  Pipeline := TVideoEncodingPipeline.Create(Encoder, Configuration,
    CollectorInterface);
  PipelineInterface := Pipeline;
  try
    Frame := MakeFrame(1000);
    PipelineInterface.ConsumeFrame(Frame);
    ClearCaptureFrame(Frame);
    Frame := MakeFrame(1040);
    PipelineInterface.ConsumeFrame(Frame);
    ClearCaptureFrame(Frame);
    Pipeline.Finish;
    Pipeline.Finish;
    Statistics := Pipeline.Statistics;
    Check(Statistics.FramesSubmitted = 2,
      'Pipeline frame count is invalid');
    Check(Statistics.PicturesProduced = 2,
      'Actual output counted end-of-stream instead of two pictures');
    Check(Statistics.PacketsProduced = 3,
      'Pipeline packet count is invalid');
    Check(Statistics.BytesProduced = 16,
      'Pipeline byte count is invalid');
    Check(Collector.FFramePackets = 2,
      'Collector frame packet count is invalid');
    Check(Collector.FEndPackets = 1,
      'Pipeline drain was not idempotent');
    Check(Collector.FKeyFrames = 1,
      'Pipeline did not preserve key-frame metadata');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestActualPictures;
var Encoder:IVideoEncoder;Collector:IEncodedVideoPacketSink;
  Configuration:IvideoEncoderConfigurationSink;
  Pipeline:TVideoEncodingPipeline;Adaptive:TAdaptiveVideoEncodingPipeline;
  Keep:ICaptureFrameSink;Packet:TEncodedVideoPacket;I:Integer;
begin
  for I:=0 to 1 do
  begin
    Encoder:=TDeterministicEncoder.Create;Collector:=TPacketCollector.Create;
    Pipeline:=nil;Adaptive:=nil;Configuration:=TConfigurationCollector.Create;
    if I=0 then
    begin
      Pipeline:=TVideoEncodingPipeline.Create(Encoder,
        DefaultH264EncoderConfiguration(4,2,25,1000000),Collector);
      Keep:=Pipeline;
    end
    else
    begin
      Adaptive:=TAdaptiveVideoEncodingPipeline.Create(Encoder,Configuration,Collector,25,1000000,16,16);
      Keep:=Adaptive;
    end;
    Packet:=Default(TEncodedVideoPacket);Packet.Codec:=vcH264;
    try
      { No input call is required: count when asynchronous output arrives. }
      SetLength(Packet.Data,8);Packet.Flags:=[vpfCodecConfiguration];
      if I=0 then Pipeline.ConsumePacket(Packet) else Adaptive.ConsumePacket(Packet);
      Packet.Flags:=[vpfEndOfStream];
      if I=0 then Pipeline.ConsumePacket(Packet) else Adaptive.ConsumePacket(Packet);
      Packet.Flags:=[];SetLength(Packet.Data,0);
      if I=0 then Pipeline.ConsumePacket(Packet) else Adaptive.ConsumePacket(Packet);
      if I=0 then Check(Pipeline.Statistics.PicturesProduced=0,'Non-picture packet counted as output')
      else Check(Adaptive.Statistics.PicturesProduced=0,'Adaptive path counted non-picture packet');
      SetLength(Packet.Data,8);Packet.Flags:=[vpfKeyFrame];
      if I=0 then Pipeline.ConsumePacket(Packet) else Adaptive.ConsumePacket(Packet);
      Packet.Flags:=[];
      if I=0 then Pipeline.ConsumePacket(Packet) else Adaptive.ConsumePacket(Packet);
      if I=0 then Check(Pipeline.Statistics.PicturesProduced=2,'Async output lost key/delta picture')
      else Check(Adaptive.Statistics.PicturesProduced=2,'Adaptive async output lost key/delta picture');
    finally ClearEncodedVideoPacket(Packet);Keep:=nil;Encoder:=nil;Collector:=nil;Configuration:=nil;end;
  end;
end;
procedure TestAdaptiveDownscale;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 5, 6000000);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 2000;
    Frame.Height := 1200;
    Frame.Stride := Frame.Width * 4;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 500;
    SetLength(Frame.Pixels, QWord(Frame.Stride) * Frame.Height);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.Finish;
    Check(ConfigurationCollector.Count = 1,
      'Adaptive pipeline did not send one configuration');
    Check((ConfigurationCollector.Configuration.Width = 1200) and
      (ConfigurationCollector.Configuration.Height = 720),
      'Adaptive pipeline did not preserve aspect ratio within 1280x720');
    Check(Collector.FFramePackets = 1,
      'Adaptive pipeline did not encode the scaled frame');
    Check(Collector.FEndPackets = 1,
      'Adaptive pipeline did not drain after scaling');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestDataSaverDownscale;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 5, 750000, 1024, 576);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 1920;
    Frame.Height := 1080;
    Frame.Stride := Frame.Width * 4;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 500;
    SetLength(Frame.Pixels, QWord(Frame.Stride) * Frame.Height);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.Finish;
    Check((ConfigurationCollector.Count = 1) and
      (ConfigurationCollector.Configuration.Width = 1024) and
      (ConfigurationCollector.Configuration.Height = 576) and
      (ConfigurationCollector.Configuration.FramesPerSecondNumerator = 5) and
      (ConfigurationCollector.Configuration.FramesPerSecondDenominator = 1) and
      (ConfigurationCollector.Configuration.TargetBitrateBitsPerSecond =
        750000),
      'Data-saver pipeline configuration is invalid');
    Check((Collector.FFramePackets = 1) and (Collector.FEndPackets = 1),
      'Data-saver pipeline did not encode and drain the scaled frame');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestBalancedFullScreenDownscale;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 10, 5000000, 1920, 1200);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 2304;
    Frame.Height := 1440;
    Frame.Stride := Frame.Width * 4;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 500;
    SetLength(Frame.Pixels, QWord(Frame.Stride) * Frame.Height);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.Finish;
    Check((ConfigurationCollector.Count = 1) and
      (ConfigurationCollector.Configuration.Width = 1920) and
      (ConfigurationCollector.Configuration.Height = 1200) and
      (ConfigurationCollector.Configuration.FramesPerSecondNumerator = 10) and
      (ConfigurationCollector.Configuration.FramesPerSecondDenominator = 1) and
      (ConfigurationCollector.Configuration.TargetBitrateBitsPerSecond =
        5000000),
      'Balanced full-screen pipeline configuration is invalid');
    Check((Collector.FFramePackets = 1) and (Collector.FEndPackets = 1),
      'Balanced full-screen pipeline did not encode and drain the scaled frame');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestAdaptiveBitrateReconfiguration;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 16;
    Frame.Height := 16;
    Frame.Stride := 64;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, 1024);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.RequestTargetBitrate(1500000);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Statistics := Pipeline.Statistics;
    Check((ConfigurationCollector.Count = 2) and
      (ConfigurationCollector.Configuration.TargetBitrateBitsPerSecond =
        1500000),
      'Adaptive pipeline did not send the revised bitrate configuration');
    Check((Statistics.TargetBitrateBitsPerSecond = 1500000) and
      (Statistics.BitrateReconfigurations = 1) and
      (Collector.FFramePackets = 2),
      'Adaptive pipeline bitrate reconfiguration statistics are invalid');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestLiveVideoProfile;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
  Limits: TVideoBitrateAdaptationController;
begin
  Limits := TVideoBitrateAdaptationController.Create(8000000, 2000000);
  try
    Check(Limits.SetProfileLimits(2000000, 500000) = 2000000, 'Data saver exceeded its ceiling');
    Check(Limits.SetProfileLimits(8000000, 2000000) = 2000000, 'Quality raised bitrate before network recovery');
  finally Limits.Free; end;
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 1920;
    Frame.Height := 1080;
    Frame.Stride := Frame.Width * 4;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, Frame.Stride * Frame.Height);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.RequestProfile(VideoQualityProfileConfiguration(vqpDataSaver), 1500000);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Check((ConfigurationCollector.Configuration.Width = 1280) and
      (ConfigurationCollector.Configuration.Height = 720) and
      (ConfigurationCollector.Configuration.FramesPerSecondNumerator = 12),
      'Live Data saver profile did not apply dimensions and FPS together');
    Statistics := Pipeline.Statistics;
    Check((ConfigurationCollector.Count = 2) and
      (ConfigurationCollector.Configuration.TargetBitrateBitsPerSecond =
        1500000),
      'Adaptive pipeline did not send the revised bitrate configuration');
    Check((Statistics.TargetBitrateBitsPerSecond = 1500000) and
      (Statistics.ResolutionReconfigurations = 1) and
      (Collector.FFramePackets = 2),
      'Adaptive pipeline bitrate reconfiguration statistics are invalid');
    Pipeline.RequestProfile(VideoQualityProfileConfiguration(vqpBalanced), 1500000);
    Frame.TimestampMilliseconds := 1200;
    PipelineInterface.ConsumeFrame(Frame);
    Check((ConfigurationCollector.Configuration.Width = 1920) and
      (ConfigurationCollector.Configuration.FramesPerSecondNumerator = 30),
      'Balanced profile did not restore dimensions and FPS');
    Pipeline.RequestProfile(VideoQualityProfileConfiguration(vqpQuality), 1500000);
    Frame.TimestampMilliseconds := 1300;
    PipelineInterface.ConsumeFrame(Frame);
    Check((ConfigurationCollector.Configuration.FramesPerSecondNumerator = 60) and
      (ConfigurationCollector.Configuration.TargetBitrateBitsPerSecond = 1500000),
      'Quality profile did not preserve the adaptive bitrate');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestAdaptiveResolutionReconfiguration(Codec: TVideoCodec);
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720, nil, Codec);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 1920;
    Frame.Height := 1080;
    Frame.Stride := Frame.Width * 4;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, QWord(Frame.Stride) * Frame.Height);
    PipelineInterface.ConsumeFrame(Frame);
    Check((ConfigurationCollector.Configuration.Width = 1280) and
      (ConfigurationCollector.Configuration.Height = 720),
      'Adaptive pipeline initial resolution is invalid');
    Pipeline.RequestMaximumDimensions(960, 528);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Check(ConfigurationCollector.Configuration.Codec=Codec,'Codec lost during adaptive resize');
    Statistics := Pipeline.Statistics;
    Check((ConfigurationCollector.Count = 2) and
      (ConfigurationCollector.Configuration.Width = 938) and
      (ConfigurationCollector.Configuration.Height = 528),
      'Adaptive pipeline did not send its reduced configuration');
    Check((Statistics.ConfiguredWidth = 938) and
      (Statistics.ConfiguredHeight = 528) and
      (Statistics.ResolutionReconfigurations = 1) and
      (Statistics.BitrateReconfigurations = 0) and
      (Collector.FFramePackets = 2) and (Collector.FKeyFrames = 2),
      'Adaptive pipeline resolution reconfiguration is invalid');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestAdaptiveKeyFrameRequest;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TDeterministicEncoder.Create;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 16;
    Frame.Height := 16;
    Frame.Stride := 64;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, 1024);
    PipelineInterface.ConsumeFrame(Frame);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.RequestKeyFrame;
    Frame.TimestampMilliseconds := 1200;
    PipelineInterface.ConsumeFrame(Frame);
    Statistics := Pipeline.Statistics;
    Check((ConfigurationCollector.Count = 2) and
      (Collector.FFramePackets = 3) and (Collector.FKeyFrames = 2),
      'Adaptive pipeline did not produce a fresh key frame');
    Check((Statistics.KeyFrameRequests = 1) and
      (Statistics.KeyFrameReconfigurations = 1) and
      (Statistics.BitrateReconfigurations = 0),
      'Adaptive pipeline key-frame statistics are invalid');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    Encoder := nil;
  end;
end;

procedure TestDynamicKeyFrameAvoidsReconfiguration;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: TKeyFrameControlEncoder;
  EncoderInterface: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TKeyFrameControlEncoder.Create;
  EncoderInterface := Encoder;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(EncoderInterface,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 16;
    Frame.Height := 16;
    Frame.Stride := 64;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, 1024);
    PipelineInterface.ConsumeFrame(Frame);
    Check((Encoder.ConfigureCount = 1) and (Encoder.ResetCount = 0),
      'The first frame did not configure the encoder exactly once');
    Pipeline.RequestKeyFrame;
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    { The whole point: a key frame must not rebuild the transform, because the
      rebuild joins the encoder worker and stalls capture. }
    Check((Encoder.ResetCount = 0) and (Encoder.ConfigureCount = 1),
      'A dynamic key frame still rebuilt the encoder');
    Check(Encoder.KeyFramesArmed = 1,
      'The key frame was not armed on the encoder');
    Check(ConfigurationCollector.Count = 1,
      'A dynamic key frame resent the encoder configuration');
    Statistics := Pipeline.Statistics;
    Check((Statistics.KeyFrameRequests = 1) and
      (Statistics.DynamicKeyFrames = 1) and
      (Statistics.KeyFrameReconfigurations = 0),
      'Dynamic key-frame statistics are invalid');
    Check(Collector.FKeyFrames = 1,
      'The encoder did not emit the requested key frame');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    EncoderInterface := nil;
  end;
end;

procedure TestDynamicBitrateAvoidsReconfiguration;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: TKeyFrameControlEncoder;
  EncoderInterface: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TKeyFrameControlEncoder.Create;
  Encoder.SupportsDynamicBitrate := True;
  EncoderInterface := Encoder;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(EncoderInterface,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 16;
    Frame.Height := 16;
    Frame.Stride := 64;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, 1024);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.RequestTargetBitrate(1500000);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Check((Encoder.ResetCount = 0) and (Encoder.ConfigureCount = 1),
      'A dynamic bitrate change still rebuilt the encoder');
    Check((Encoder.BitratesApplied = 1) and (Encoder.LastBitrate = 1500000),
      'The new bitrate was not applied to the encoder');
    Check(ConfigurationCollector.Count = 1,
      'A dynamic bitrate change resent the encoder configuration');
    Statistics := Pipeline.Statistics;
    Check((Statistics.DynamicBitrateChanges = 1) and
      (Statistics.BitrateReconfigurations = 0) and
      (Statistics.TargetBitrateBitsPerSecond = 1500000),
      'Dynamic bitrate statistics are invalid');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    EncoderInterface := nil;
  end;
end;

{ An encoder that cannot change rate in place must still get the new bitrate,
  through the rebuild path. }
procedure TestDeferredBitrateConfirmationAndRejection;
var
  Encoder: TKeyFrameControlEncoder;
  EncoderInterface: IVideoEncoder;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
begin
  Encoder := TKeyFrameControlEncoder.Create;
  Encoder.SupportsDynamicBitrate := True;
  Encoder.ConfirmsBitrate := True;
  Encoder.AppliedBitrate := 2000000;
  EncoderInterface := Encoder;
  CollectorInterface := TPacketCollector.Create;
  ConfigurationSink := TConfigurationCollector.Create;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(EncoderInterface,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  Frame.Width := 16; Frame.Height := 16; Frame.Stride := 64;
  Frame.PixelFormat := cpfBgra32; SetLength(Frame.Pixels, 1024);
  try
    Pipeline.ConsumeFrame(Frame);
    Pipeline.RequestTargetBitrate(1500000);
    Pipeline.ConsumeFrame(Frame);
    Check(Pipeline.Statistics.DynamicBitrateChanges = 0,
      'A merely queued native property was counted as applied');
    Pipeline.ConsumeFrame(Frame);
    Check(Pipeline.Statistics.DynamicBitrateChanges = 0,
      'An old accepted bitrate acknowledged a newer request');
    Encoder.AppliedBitrate := 1500000;
    Pipeline.ConsumeFrame(Frame);
    Check(Pipeline.Statistics.DynamicBitrateChanges = 1,
      'Actual native confirmation did not count once');
    Pipeline.ConsumeFrame(Frame);
    Check(Pipeline.Statistics.DynamicBitrateChanges = 1,
      'Repeated native snapshot double-counted a property change');
    Pipeline.RequestTargetBitrate(1000000);
    Pipeline.ConsumeFrame(Frame);
    Encoder.RateRejected := True; Encoder.AppliedBitrate := 0;
    Pipeline.ConsumeFrame(Frame);
    Check((Encoder.ResetCount = 1) and (Encoder.ConfigureCount = 2) and
      (Encoder.BitratesApplied = 2), 'Deferred/partial rejection did not reopen exactly once');
    Check((Pipeline.Statistics.DynamicBitrateChanges = 1) and
      (Pipeline.Statistics.BitrateReconfigurations = 1),
      'Rejected native rate was falsely counted as applied');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil; Pipeline := nil;
    ConfigurationSink := nil; CollectorInterface := nil; EncoderInterface := nil;
  end;
end;

procedure TestBitrateFallsBackToReconfiguration;
var
  Collector: TPacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  ConfigurationCollector: TConfigurationCollector;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Encoder: TKeyFrameControlEncoder;
  EncoderInterface: IVideoEncoder;
  Frame: TCaptureFrame;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TVideoEncodingStatistics;
begin
  Encoder := TKeyFrameControlEncoder.Create;
  Encoder.SupportsDynamicBitrate := False;
  EncoderInterface := Encoder;
  Collector := TPacketCollector.Create;
  CollectorInterface := Collector;
  ConfigurationCollector := TConfigurationCollector.Create;
  ConfigurationSink := ConfigurationCollector;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(EncoderInterface,
    ConfigurationSink, CollectorInterface, 10, 2000000, 1280, 720);
  PipelineInterface := Pipeline;
  Frame := Default(TCaptureFrame);
  try
    Frame.Width := 16;
    Frame.Height := 16;
    Frame.Stride := 64;
    Frame.PixelFormat := cpfBgra32;
    Frame.TimestampMilliseconds := 1000;
    SetLength(Frame.Pixels, 1024);
    PipelineInterface.ConsumeFrame(Frame);
    Pipeline.RequestTargetBitrate(1500000);
    Frame.TimestampMilliseconds := 1100;
    PipelineInterface.ConsumeFrame(Frame);
    Statistics := Pipeline.Statistics;
    Check((Encoder.ResetCount = 1) and (Encoder.ConfigureCount = 2),
      'The rebuild fallback did not run for an encoder without rate control');
    Check((Statistics.DynamicBitrateChanges = 0) and
      (Statistics.BitrateReconfigurations = 1) and
      (Statistics.TargetBitrateBitsPerSecond = 1500000),
      'Fallback bitrate statistics are invalid');
  finally
    ClearCaptureFrame(Frame);
    PipelineInterface := nil;
    Pipeline := nil;
    ConfigurationSink := nil;
    CollectorInterface := nil;
    EncoderInterface := nil;
  end;
end;

{ The 55 ms cap is about 18 FPS; a receiver falling back to software decode can
  sustain appreciably less, so sustained receiver pressure must reach deeper. }
procedure TestReceiverStarvationDeepensPacing;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Pending: TPendingBytesSource;
begin
  Pending := TPendingBytesSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, @Pending.PendingBytes, 25, 50, 90);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Pending.Value := 0;
    ChangeFilter.SetExternalCongestionLevel(vclSevere);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 55,
      'A single severe receiver sample already deepened pacing');
    Check(not ChangeFilter.Statistics.ReceiverStarvedPacingActive,
      'Receiver starvation engaged on a transient burst');
    ChangeFilter.SetExternalCongestionLevel(vclSevere);
    ChangeFilter.SetExternalCongestionLevel(vclSevere);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 75,
      'Sustained receiver pressure did not deepen pacing beyond 55 ms');
    Check(ChangeFilter.Statistics.ReceiverStarvedPacingActive,
      'Sustained receiver pressure did not engage the deeper step');
    { Recovery still needs three clear samples, as before. }
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Pacing did not return to the active rate after recovery');
    Check(not ChangeFilter.Statistics.ReceiverStarvedPacingActive,
      'Receiver starvation did not clear once the receiver recovered');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

procedure TestAutomaticVideoRecovery;
var
  Controller: TVideoRecoveryController;
  Statistics: TVideoRecoveryStatistics;
begin
  Controller := TVideoRecoveryController.Create(6000, 10000, 3);
  try
    Check(not Controller.Observe(1000, 0),
      'Video recovery requested during initial observation');
    Check(not Controller.Observe(6999, 0),
      'Video recovery requested before the stall timeout');
    Check(Controller.Observe(7000, 0),
      'Video recovery did not request after a stalled startup');
    Check(not Controller.Observe(16999, 0),
      'Video recovery ignored its request cooldown');
    Check(Controller.Observe(17000, 0),
      'Video recovery did not retry after its cooldown');
    Check(Controller.Observe(27000, 0),
      'Video recovery did not issue its final bounded retry');
    Check(not Controller.Observe(37000, 0),
      'Video recovery exceeded its consecutive request limit');
    Statistics := Controller.Statistics;
    Check((Statistics.AutomaticRequestsIssued = 3) and
      (Statistics.ConsecutiveRequests = 3),
      'Video recovery bounded-retry statistics are invalid');
    Check(not Controller.Observe(37100, 1),
      'Video recovery requested while decoded frames resumed');
    Check(not Controller.Observe(43099, 1),
      'Video recovery requested too soon after resumed progress');
    Check(Controller.Observe(43100, 1),
      'Video recovery did not re-arm after decoded progress');
    Controller.Reset;
    Check(not Controller.Observe(50000, 5),
      'Reset video recovery requested on its first observation');
    Check(Controller.Observe(56000, 5),
      'Reset video recovery did not detect a stall');
    Check(not Controller.Observe(56100, 6),
      'Video recovery requested while progress resumed');
    Check(not Controller.Observe(62100, 6),
      'Decoded progress bypassed the global request cooldown');
    Check(Controller.Observe(66000, 6),
      'Video recovery did not re-arm after progress and cooldown');
    Statistics := Controller.Statistics;
    Check((Statistics.AutomaticRequestsIssued = 2) and
      (Statistics.ConsecutiveRequests = 1) and
      (Statistics.LastDecodedFrames = 6),
      'Video recovery statistics are invalid');
  finally
    Controller.Free;
  end;
end;

procedure TestBackpressureLatestCapture;
var
  Backpressure: TBackpressureVideoFrameSink;
  BackpressureInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Pending: TPendingBytesSource;
  Statistics: TVideoBackpressureStatistics;
begin
  Pending := TPendingBytesSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  Backpressure := TBackpressureVideoFrameSink.Create(OutputInterface,
    @Pending.PendingBytes, 100);
  BackpressureInterface := Backpressure;
  Frame := MakeFrame(GetTickCount64);
  try
    Pending.Value := 0;
    BackpressureInterface.ConsumeFrame(Frame);
    Pending.Value := 101;
    BackpressureInterface.ConsumeFrame(Frame);
    Statistics := Backpressure.Statistics;
    Check((Output.Count = 1) and (Statistics.FramesForwarded = 1) and
      (Statistics.FramesDropped = 1) and
      (Statistics.MaximumPendingBytes = 101),
      'Video backpressure did not preserve only an admissible capture');

    { What a drop looked like, which the count alone cannot say. Six frames
      lost one at a time over a session and six lost together while one large
      frame drains off the wire are different faults, and the second is the
      one that walks the bitrate down a step at a time. }
    Check((Statistics.LongestDropRun = 1) and
      (Statistics.MaximumPendingBytesAtDrop = 101),
      'The first drop was not described');

    { Three more with the wire still busy, and the run grows with them. }
    Pending.Value := 250;
    BackpressureInterface.ConsumeFrame(Frame);
    Pending.Value := 180;
    BackpressureInterface.ConsumeFrame(Frame);
    Pending.Value := 120;
    BackpressureInterface.ConsumeFrame(Frame);
    Statistics := Backpressure.Statistics;
    Check(Statistics.LongestDropRun = 4,
      Format('Four consecutive drops were recorded as a run of %d',
        [Statistics.LongestDropRun]));
    Check(Statistics.MaximumPendingBytesAtDrop = 250,
      'The worst overshoot at a drop was not kept');

    { One frame gets through: the obstruction is over and the run ends. }
    Pending.Value := 10;
    BackpressureInterface.ConsumeFrame(Frame);
    { Two more drops afterwards are a shorter run and must not lengthen the
      one already recorded. }
    Pending.Value := 150;
    BackpressureInterface.ConsumeFrame(Frame);
    BackpressureInterface.ConsumeFrame(Frame);
    Statistics := Backpressure.Statistics;
    Check(Statistics.LongestDropRun = 4,
      Format('A later shorter run overwrote the longest one, giving %d',
        [Statistics.LongestDropRun]));
    Check(Statistics.FramesDropped = 6,
      Format('%d frames were counted as dropped rather than 6',
        [Statistics.FramesDropped]));
    Check(Statistics.FramesForwarded = 2,
      'The frame that got through after the obstruction was not forwarded');
  finally
    ClearCaptureFrame(Frame);
    BackpressureInterface := nil;
    Backpressure := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

procedure TestDesktopChangeFiltering;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Statistics: TVideoChangeStatistics;
begin
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000);
  ChangeFilterInterface := ChangeFilter;
  Frame := Default(TCaptureFrame);
  try
    Frame := MakeFrame(1000);
    ChangeFilterInterface.ConsumeFrame(Frame);
    Frame.TimestampMilliseconds := 1100;
    ChangeFilterInterface.ConsumeFrame(Frame);
    ChangeFilter.RequestRefreshFrame;
    Frame.TimestampMilliseconds := 1200;
    ChangeFilterInterface.ConsumeFrame(Frame);
    Frame.TimestampMilliseconds := 3200;
    ChangeFilterInterface.ConsumeFrame(Frame);
    Frame.Pixels[10] := 1;
    Frame.TimestampMilliseconds := 3300;
    ChangeFilterInterface.ConsumeFrame(Frame);
    Statistics := ChangeFilter.Statistics;
    Check((Output.Count = 4) and (Statistics.FramesForwarded = 4) and
      (Statistics.DuplicateFramesDropped = 1) and
      (Statistics.PeriodicRefreshFrames = 1) and
      (Statistics.ForcedRefreshFrames = 1),
      'Desktop change filter did not force and pace duplicate refreshes');
  finally
    ClearCaptureFrame(Frame);
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
  end;
end;

procedure TestGpuSurfaceBypassesCpuDuplicateComparison;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Statistics: TVideoChangeStatistics;
  Surface: TDeferredTestSurface;
begin
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 0);
  ChangeFilterInterface := ChangeFilter;
  Surface := TDeferredTestSurface.Create;
  Frame := Default(TCaptureFrame);
  Frame.Width := 4;
  Frame.Height := 2;
  Frame.Stride := 16;
  Frame.PixelFormat := cpfBgra32;
  Frame.TimestampMilliseconds := 1000;
  Frame.Surface := Surface;
  try
    ChangeFilterInterface.ConsumeFrame(Frame);
    Frame.TimestampMilliseconds := 1100;
    ChangeFilterInterface.ConsumeFrame(Frame);
    Statistics := ChangeFilter.Statistics;
    Check((Output.Count = 2) and (Statistics.FramesForwarded = 2) and
      (Statistics.DuplicateFramesDropped = 0),
      'DXGI surfaces were incorrectly treated as CPU duplicates');
    Check(Surface.Materializations = 0,
      'Desktop change filtering forced a GPU readback');
  finally
    ClearCaptureFrame(Frame);
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
  end;
end;

procedure TestActivityCapturePacing;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Statistics: TVideoChangeStatistics;
begin
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    10, 2, 20);
  ChangeFilterInterface := ChangeFilter;
  Frame := Default(TCaptureFrame);
  try
    ChangeFilter.CaptureStarted;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 100,
      'Desktop activity pacing did not start at the active rate');
    ChangeFilter.SetProfileFrameRates(20, 4);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 50, 'Live active FPS did not update');
    ChangeFilter.SetProfileFrameRates(10, 2);
    Sleep(30);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 500,
      'Desktop activity pacing did not enter the idle rate');
    Frame := MakeFrame(GetTickCount64);
    ChangeFilterInterface.ConsumeFrame(Frame);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 100,
      'Desktop activity pacing did not resume the active rate');
    Statistics := ChangeFilter.Statistics;
    Check((not Statistics.IdlePacingActive) and
      (Statistics.PacingTransitions = 2),
      'Desktop activity pacing transition statistics are invalid');
  finally
    ClearCaptureFrame(Frame);
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
  end;
end;

procedure TestDisabledPeriodicDesktopRefresh;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Statistics: TVideoChangeStatistics;
begin
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 0);
  ChangeFilterInterface := ChangeFilter;
  Frame := MakeFrame(1000);
  try
    ChangeFilterInterface.ConsumeFrame(Frame);
    Frame.TimestampMilliseconds := 61000;
    ChangeFilterInterface.ConsumeFrame(Frame);
    ChangeFilter.RequestRefreshFrame;
    Frame.TimestampMilliseconds := 61001;
    ChangeFilterInterface.ConsumeFrame(Frame);
    Statistics := ChangeFilter.Statistics;
    Check((Output.Count = 2) and
      (Statistics.DuplicateFramesDropped = 1) and
      (Statistics.PeriodicRefreshFrames = 0) and
      (Statistics.ForcedRefreshFrames = 1),
      'Disabled periodic refresh did not retain explicit recovery refreshes');
  finally
    ClearCaptureFrame(Frame);
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
  end;
end;

procedure TestCongestionCapturePacing;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Pending: TPendingBytesSource;
  Statistics: TVideoChangeStatistics;
begin
  Pending := TPendingBytesSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, @Pending.PendingBytes, 25, 50, 90);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Congestion pacing did not start clear');
    Pending.Value := 60;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 46,
      'Congestion pacing did not enter the elevated level');
    Pending.Value := 100;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 55,
      'Congestion pacing did not enter the severe level');
    Pending.Value := 40;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 46,
      'Congestion pacing did not retain hysteresis while recovering');
    Pending.Value := 20;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Congestion pacing did not return to the clear level');
    Statistics := ChangeFilter.Statistics;
    Check((Statistics.CongestionLevel = vclClear) and
      (Statistics.CongestionTransitions = 4) and
      (Statistics.MaximumPendingBytes = 100),
      'Congestion pacing statistics are invalid');
    ChangeFilter.SetExternalCongestionLevel(vclSevere);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 55,
      'External congestion did not apply the severe capture cap');
    Check(ChangeFilter.Statistics.ExternalCongestionLevel = vclSevere,
      'External congestion statistics are invalid');
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 55,
      'External pacing recovered before three clear samples');
    ChangeFilter.SetExternalCongestionLevel(vclClear);
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'External pacing did not recover after three clear samples');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

procedure TestMeasuredEncoderCapturePacing;
var
  Filter: TDesktopChangeVideoFrameSink;
  FilterInterface, OutputInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  Interval: Cardinal;
  I: Integer;
begin
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  Filter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000, 60, 10, 1000);
  FilterInterface := Filter;
  try
    Filter.CaptureStarted;
    Filter.SetEncoderFrameIntervalMilliseconds(27);
    Check(Filter.RecommendedFrameIntervalMilliseconds = 27,
      'Measured local capacity did not take effect promptly');
    Check((Filter.Statistics.ExternalCongestionLevel = vclClear) and
      not Filter.Statistics.ReceiverStarvedPacingActive,
      'Local service cost was attributed to receiver starvation');
    Filter.SetEncoderFrameIntervalMilliseconds(17);
    Interval := Filter.RecommendedFrameIntervalMilliseconds;
    Check((Interval > 17) and (Interval < 27),
      'Local encoder recovery must be gradual');
    for I := 1 to 20 do Interval := Filter.RecommendedFrameIntervalMilliseconds;
    Check(Interval = 17, 'Fast encoder could not recover nominal60FPS');
    Filter.SetEncoderFrameIntervalMilliseconds(92);
    Check(Filter.RecommendedFrameIntervalMilliseconds = 92,
      'Slow HEVC service was replaced with a fixed network cap');
    Filter.CaptureStarted;
    Check((Filter.Statistics.EncoderFrameIntervalMilliseconds = 0) and
      (Filter.RecommendedFrameIntervalMilliseconds = 17),
      'New capture retained previous session pacing');
    Filter.SetExternalCongestionLevel(vclSevere);
    Filter.SetExternalCongestionLevel(vclSevere);
    Filter.SetExternalCongestionLevel(vclSevere);
    Check((Filter.RecommendedFrameIntervalMilliseconds = 75) and
      Filter.Statistics.ReceiverStarvedPacingActive,
      'Actual receiver starvation lost its deeper pacing');
    Filter.CaptureStarted;
    Filter.SetExternalCongestionLevel(vclClear);
    Filter.SetExternalCongestionLevel(vclClear);
    Filter.SetExternalCongestionLevel(vclClear);
    Filter.SetEncoderFrameIntervalMilliseconds(27);
    Filter.SetProfileFrameRates(30, 10);
    Check(Filter.RecommendedFrameIntervalMilliseconds = 34,
      'Encoder service floor exceeded nominal profile FPS');
  finally
    FilterInterface := nil;
    Filter := nil;
    OutputInterface := nil;
  end;
end;

procedure TestFilteredTransportCapturePacing;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Source: TTransportStatisticsSource;
  Statistics: TVideoChangeStatistics;
begin
  Source := TTransportStatisticsSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, nil, 25000, 50000, 90000, @Source.Statistics);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Source.Value.TimestampMilliseconds := 1000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Filtered transport pacing did not start clear');
    Source.Value.TimestampMilliseconds := 1100;
    Source.Value.CompletedBytes := 50000;
    Source.Value.PendingBytes := 60000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Filtered transport pacing reacted to a short queue burst');
    Source.Value.TimestampMilliseconds := 1400;
    Source.Value.CompletedBytes := 200000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 43,
      'Filtered transport pacing did not ramp into elevated pressure');
    Statistics := ChangeFilter.Statistics;
    Check((Statistics.CongestionLevel = vclElevated) and
      (Statistics.TargetFrameIntervalMilliseconds = 46) and
      (Statistics.QueueEstimate.CompletionBytesPerSecond = 500000) and
      (Statistics.EstimatedTransportQueueDelayMilliseconds = 120),
      'Filtered transport estimator statistics are invalid');
    Source.Value.TimestampMilliseconds := 1500;
    Source.Value.CompletedBytes := 250000;
    Source.Value.PendingBytes := 0;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 44,
      'Filtered transport pacing cleared without recovery dwell');
    Source.Value.TimestampMilliseconds := 2300;
    Source.Value.CompletedBytes := 650000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 43,
      'Filtered transport pacing did not begin a gradual recovery');
    Source.Value.TimestampMilliseconds := 2400;
    Source.Value.CompletedBytes := 700000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Filtered transport pacing did not return to the active rate');
    Statistics := ChangeFilter.Statistics;
    Check((Statistics.CongestionLevel = vclClear) and
      (Statistics.CongestionTransitions = 2) and
      (Statistics.MaximumPendingBytes = 60000),
      'Filtered transport transition statistics are invalid');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Source.Free;
  end;
end;

procedure TestSevereQueueDelayDoesNotClampPacing;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Source: TTransportStatisticsSource;
begin
  Source := TTransportStatisticsSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, nil, 25000, 50000, 90000, @Source.Statistics);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Source.Value.TimestampMilliseconds := 1000;
    Source.Value.IdealSendBufferBytes := 100000;
    Source.Value.PendingBytes := 0;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Severe queue-delay pacing did not start clear');
    Source.Value.TimestampMilliseconds := 2000;
    Source.Value.CompletedBytes := 200000;
    Source.Value.PendingBytes := 0;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Severe queue-delay pacing reacted before congestion dwell');
    Source.Value.TimestampMilliseconds := 3000;
    Source.Value.CompletedBytes := 400000;
    Source.Value.PendingBytes := 80000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Transient severe queue delay incorrectly applied the 18 FPS cap');
    Source.Value.TimestampMilliseconds := 3300;
    Source.Value.CompletedBytes := 460000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'New measured queue delay bypassed congestion dwell');
    Source.Value.TimestampMilliseconds := 3600;
    Source.Value.CompletedBytes := 520000;
    Source.Value.PendingBytes := 80000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 43,
      'Severe queue delay did not use the elevated pacing guard');
    Source.Value.TimestampMilliseconds := 3700;
    Source.Value.CompletedBytes := 540000;
    Source.Value.PendingBytes := 250000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 44,
      'Strong severe backlog did not begin gradual pacing reduction');
    Source.Value.TimestampMilliseconds := 3800;
    Source.Value.CompletedBytes := 560000;
    Source.Value.PendingBytes := 250000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 45,
      'Strong severe backlog did not continue pacing reduction');
    Source.Value.TimestampMilliseconds := 3900;
    Source.Value.CompletedBytes := 580000;
    Source.Value.PendingBytes := 250000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 46,
      'Strong severe backlog unexpectedly bypassed pacing hysteresis');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Source.Free;
  end;
end;

procedure TestIdealSendWindowPressure;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Source: TTransportStatisticsSource;
begin
  Source := TTransportStatisticsSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, nil, 1000000, 2000000, 3000000, @Source.Statistics);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Source.Value.TimestampMilliseconds := 1000;
    Source.Value.IdealSendBufferBytes := 50000;
    Source.Value.PendingBytes := 60000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Ideal send-window pressure did not wait for a sample');
    Source.Value.TimestampMilliseconds := 1200;
    Source.Value.CompletedBytes := 100000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Ideal send-window pressure did not start dwell');
    Source.Value.TimestampMilliseconds := 1600;
    Source.Value.CompletedBytes := 200000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 43,
      'Ideal send-window pressure did not enter elevated pacing');
    Check(ChangeFilter.Statistics.CongestionLevel = vclElevated,
      'Ideal send-window pressure did not become elevated');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Source.Free;
  end;
end;

procedure TestQueueBudgetScalesWithBitrate;
var
  High: TVideoQueueBudget;
  Low: TVideoQueueBudget;
  Floor: TVideoQueueBudget;
begin
  High := VideoQueueBudgetForBitrate(8000000);
  Low := VideoQueueBudgetForBitrate(2000000);
  Floor := VideoQueueBudgetForBitrate(300000);
  { 8 Mbit/s: 60/120/200/300 ms of queued video. }
  Check((High.ClearBytes = 60000) and (High.ElevatedBytes = 120000) and
    (High.SevereBytes = 200000) and (High.BackpressureBytes = 300000),
    'Queue budget at 8 Mbit/s does not match its latency budget');
  { Lowering the bitrate must shrink the byte watermarks, otherwise the same
    backlog silently becomes a longer stall. }
  Check((Low.ClearBytes < High.ClearBytes) and
    (Low.ElevatedBytes < High.ElevatedBytes) and
    (Low.SevereBytes < High.SevereBytes) and
    (Low.BackpressureBytes < High.BackpressureBytes),
    'Queue budget did not shrink with a lower bitrate');
  { A single large key frame must stay admissible at the bitrate floor. }
  Check(Floor.BackpressureBytes >= 96 * 1024,
    'Queue budget floor cannot admit a key frame');
  { Strict ordering must hold at every bitrate, including after clamping. }
  Check((High.ClearBytes < High.ElevatedBytes) and
    (High.ElevatedBytes < High.SevereBytes) and
    (High.SevereBytes < High.BackpressureBytes) and
    (Low.ClearBytes < Low.ElevatedBytes) and
    (Low.ElevatedBytes < Low.SevereBytes) and
    (Low.SevereBytes < Low.BackpressureBytes) and
    (Floor.ClearBytes < Floor.ElevatedBytes) and
    (Floor.ElevatedBytes < Floor.SevereBytes) and
    (Floor.SevereBytes < Floor.BackpressureBytes),
    'Queue budget watermarks are not strictly ordered');
  { The severe watermark must remain reachable before frames are dropped. }
  Check((High.SevereBytes < High.BackpressureBytes) and
    (Low.SevereBytes < Low.BackpressureBytes),
    'Severe watermark is unreachable below the drop threshold');
end;

procedure TestBackpressureBudgetFollowsBitrate;
var
  Backpressure: TBackpressureVideoFrameSink;
  BackpressureInterface: ICaptureFrameSink;
  Frame: TCaptureFrame;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Pending: TPendingBytesSource;
  Statistics: TVideoBackpressureStatistics;
begin
  Pending := TPendingBytesSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  Backpressure := TBackpressureVideoFrameSink.Create(OutputInterface,
    @Pending.PendingBytes, 512 * 1024);
  BackpressureInterface := Backpressure;
  Frame := MakeFrame(GetTickCount64);
  try
    Backpressure.SetTargetBitrateBitsPerSecond(8000000);
    Pending.Value := 250000;
    BackpressureInterface.ConsumeFrame(Frame);
    Check(Output.Count = 1,
      'Backpressure dropped a frame inside the 8 Mbit/s budget');
    { The same backlog is far past the budget once the bitrate drops, because
      it now represents several times the tolerated latency. }
    Backpressure.SetTargetBitrateBitsPerSecond(2000000);
    BackpressureInterface.ConsumeFrame(Frame);
    Check(Output.Count = 1,
      'Backpressure admitted a frame beyond the 2 Mbit/s budget');
    Statistics := Backpressure.Statistics;
    Check((Statistics.FramesForwarded = 1) and (Statistics.FramesDropped = 1) and
      (Statistics.PendingBytesBudget < 250000),
      'Backpressure budget did not follow the reduced bitrate');
  finally
    ClearCaptureFrame(Frame);
    BackpressureInterface := nil;
    Backpressure := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

procedure TestCongestionWatermarksFollowBitrate;
var
  ChangeFilter: TDesktopChangeVideoFrameSink;
  ChangeFilterInterface: ICaptureFrameSink;
  Output: TCountingCaptureSink;
  OutputInterface: ICaptureFrameSink;
  Pending: TPendingBytesSource;
  SevereAtHighBitrate: QWord;
begin
  Pending := TPendingBytesSource.Create;
  Output := TCountingCaptureSink.Create;
  OutputInterface := Output;
  ChangeFilter := TDesktopChangeVideoFrameSink.Create(OutputInterface, 2000,
    24, 10, 1000, @Pending.PendingBytes, 128 * 1024, 384 * 1024, 768 * 1024);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    ChangeFilter.SetTargetBitrateBitsPerSecond(8000000);
    { 50000 bytes is below the 60000-byte clear watermark at 8 Mbit/s. }
    Pending.Value := 50000;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 42,
      'Pacing left the clear level inside the 8 Mbit/s budget');
    { The identical backlog is past the severe watermark at 2 Mbit/s, so the
      controller must react instead of tolerating a much longer queue. }
    SevereAtHighBitrate := ChangeFilter.Statistics.QueueBudget.SevereBytes;
    ChangeFilter.SetTargetBitrateBitsPerSecond(2000000);
    Check(ChangeFilter.Statistics.QueueBudget.SevereBytes <
      SevereAtHighBitrate,
      'Severe watermark did not shrink with the reduced bitrate');
    Check(ChangeFilter.Statistics.QueueBudget.SevereBytes <= 50000,
      'Severe watermark stayed above the 2 Mbit/s backlog under test');
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds > 42,
      'Pacing stayed clear with a backlog beyond the 2 Mbit/s budget');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

{ The rule as it stood before it was split apart, copied here verbatim.

  Splitting an `or` chain into separate tests so that each can be named is the
  kind of change that looks obviously safe and is obviously safe right up to
  the one condition transcribed with a `>=` where the original had a `>`. The
  thirteen cases above would not have caught that; a few thousand would. So
  the original is kept here as an oracle and the two are compared over a grid
  chosen to sit on every threshold and on both sides of it. }
function CongestionLevelAsOriginallyWritten(ADisplayQueueMilliseconds,
  ADecodedFramesPerSecondTenths, ADisplayedFramesPerSecondTenths,
  AStaleFramesReplaced, ACpuPercentTenths: QWord): TVideoCongestionLevel;
begin
  if (ADecodedFramesPerSecondTenths < 50) and
    (AStaleFramesReplaced >= 10) then
    Exit(vclSevere);
  if (ADisplayQueueMilliseconds >= 500) or
    (ACpuPercentTenths >= 950) or
    ((AStaleFramesReplaced >= 15) and
    (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayedFramesPerSecondTenths * 3 <
    ADecodedFramesPerSecondTenths * 2)) or
    ((ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayQueueMilliseconds >= 250) and
    (ADisplayedFramesPerSecondTenths * 2 <
    ADecodedFramesPerSecondTenths)) then
    Result := vclSevere
  else if (ADisplayQueueMilliseconds >= 250) or
    (ACpuPercentTenths >= 850) or
    ((AStaleFramesReplaced >= 5) and
    (ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayedFramesPerSecondTenths * 4 <
    ADecodedFramesPerSecondTenths * 3)) or
    ((ADecodedFramesPerSecondTenths >= 50) and
    (ADisplayQueueMilliseconds >= 150) and
    (ADisplayedFramesPerSecondTenths * 4 <
    ADecodedFramesPerSecondTenths * 3)) or
    ((AStaleFramesReplaced >= 5) and
    (ADisplayQueueMilliseconds >= 100)) or
    ((ADecodedFramesPerSecondTenths < 50) and
    (AStaleFramesReplaced >= 5)) then
    Result := vclElevated
  else
    Result := vclClear;
end;

procedure TestReceiverCongestionReasonAgreesWithTheOriginalChain;
const
  QUEUES: array[0..9] of QWord = (0, 99, 100, 149, 150, 249, 250, 499, 500, 900);
  DECODED: array[0..5] of QWord = (0, 49, 50, 100, 180, 300);
  DISPLAYED: array[0..5] of QWord = (0, 30, 60, 100, 180, 300);
  STALE: array[0..7] of QWord = (0, 4, 5, 9, 10, 14, 15, 30);
  PROCESSOR: array[0..6] of QWord = (0, 500, 849, 850, 949, 950, 1000);
var
  Compared: Integer;
  C: Integer;
  Dec_: Integer;
  Dis: Integer;
  Expected: TVideoCongestionLevel;
  Q: Integer;
  Reason: TVideoReceiverCongestionReason;
  S: Integer;
  Seen: TVideoCongestionLevel;
begin
  Compared := 0;
  for Q := Low(QUEUES) to High(QUEUES) do
    for Dec_ := Low(DECODED) to High(DECODED) do
      for Dis := Low(DISPLAYED) to High(DISPLAYED) do
        for S := Low(STALE) to High(STALE) do
          for C := Low(PROCESSOR) to High(PROCESSOR) do
          begin
            Expected := CongestionLevelAsOriginallyWritten(QUEUES[Q],
              DECODED[Dec_], DISPLAYED[Dis], STALE[S], PROCESSOR[C]);
            Seen := VideoReceiverCongestionLevelWithReason(QUEUES[Q],
              DECODED[Dec_], DISPLAYED[Dis], STALE[S], PROCESSOR[C], Reason);
            Check(Seen = Expected,
              Format('The split rule answered %s where the original answered ' +
                '%s for queue %d, decoded %d, displayed %d, stale %d, CPU %d',
                [VideoCongestionLevelName(Seen),
                VideoCongestionLevelName(Expected), QUEUES[Q], DECODED[Dec_],
                DISPLAYED[Dis], STALE[S], PROCESSOR[C]]));
            { And the reason must agree with the level it came with, or the
              log would name a rule that did not decide. }
            Check((Seen = vclClear) = (Reason = vrcrClear),
              Format('A %s level came with the reason "%s"',
                [VideoCongestionLevelName(Seen),
                VideoReceiverCongestionReasonName(Reason)]));
            Inc(Compared);
          end;
  Check(Compared >= 20000, Format('Only %d combinations were compared',
    [Compared]));
end;

{ Every reason must be reachable, and the numbers that reach it are written
  down here rather than left to be worked out from nine overlapping
  conditions. This is the table to read when the thresholds come to be
  argued about. }
procedure TestEveryReceiverCongestionReasonIsReachable;
var
  Seen: array[TVideoReceiverCongestionReason] of Boolean;
  Missing: TVideoReceiverCongestionReason;
  Reason: TVideoReceiverCongestionReason;

  procedure Expect(AQueue, ADecoded, ADisplayed, AStale, AProcessor: QWord;
    AExpected: TVideoReceiverCongestionReason; ALevel: TVideoCongestionLevel);
  var
    Level: TVideoCongestionLevel;
  begin
    Level := VideoReceiverCongestionLevelWithReason(AQueue, ADecoded,
      ADisplayed, AStale, AProcessor, Reason);
    Check(Reason = AExpected,
      Format('queue %d, decoded %d, displayed %d, stale %d, CPU %d was ' +
        'blamed on "%s"', [AQueue, ADecoded, ADisplayed, AStale, AProcessor,
        VideoReceiverCongestionReasonName(Reason)]));
    Check(Level = ALevel, Format('"%s" produced the wrong level',
      [VideoReceiverCongestionReasonName(Reason)]));
    Seen[Reason] := True;
  end;

begin
  FillChar(Seen, SizeOf(Seen), 0);
  Seen[vrcrClear] := False;

  Expect(0, 0, 0, 0, 20, vrcrClear, vclClear);
  { Decoding nothing while frames die: the 0.3.88 signature. }
  Expect(15, 0, 0, 22, 14, vrcrDecoderStalled, vclSevere);
  Expect(500, 100, 100, 0, 20, vrcrDisplayQueueSevere, vclSevere);
  Expect(0, 100, 100, 0, 950, vrcrProcessorSevere, vclSevere);
  Expect(0, 100, 60, 15, 20, vrcrDisplayedFarBehindDecoded, vclSevere);
  Expect(250, 100, 40, 0, 20, vrcrQueueAndDisplayedBehind, vclSevere);
  Expect(250, 100, 100, 0, 20, vrcrDisplayQueueElevated, vclElevated);
  Expect(0, 100, 100, 0, 850, vrcrProcessorElevated, vclElevated);
  Expect(0, 100, 70, 5, 20, vrcrStaleFramesWhileKeepingUp, vclElevated);
  Expect(150, 100, 70, 0, 20, vrcrQueueWithFramesLost, vclElevated);
  { The one this whole change was written to observe: a few frames dying with
    a queue behind them, which is what a screen with something moving on it
    produces, and which the 0.3.179 session reported in ten samples of
    thirteen while the sender's own network measurement stayed clear. }
  Expect(100, 180, 180, 5, 20, vrcrStaleFramesWithQueue, vclElevated);
  Expect(15, 0, 0, 6, 14, vrcrStarvationOnset, vclElevated);

  for Missing := Low(TVideoReceiverCongestionReason) to
    High(TVideoReceiverCongestionReason) do
    Check(Seen[Missing], Format('No case in this test reaches "%s"',
      [VideoReceiverCongestionReasonName(Missing)]));
end;

function TKeyFrameControlEncoder.QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
begin Result:=CompletionKnown;TimestampMilliseconds:=CompletedTimestamp;end;

procedure TestStaticRefreshCompletionTimestamp;
var Native:TKeyFrameControlEncoder;Encoder:IVideoEncoder;
  Collector:TPacketCollector;Packets:IEncodedVideoPacketSink;
  Config:TConfigurationCollector;ConfigSink:IVideoEncoderConfigurationSink;
  Pipeline:TAdaptiveVideoEncodingPipeline;Sink:ICaptureFrameSink;Frame:TCaptureFrame;
  CaptureStats:TCaptureWorkerStatistics;Changes:TVideoChangeStatistics;
  Activity:TVideoSenderActivity;
begin
  Native:=TKeyFrameControlEncoder.Create;Encoder:=Native;
  Collector:=TPacketCollector.Create;Packets:=Collector;
  Config:=TConfigurationCollector.Create;ConfigSink:=Config;
  Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,ConfigSink,Packets,25,2000000,16,16);
  Sink:=Pipeline;
  try
    Check(not Pipeline.ReadyForStaticRefresh,'Static refresh ready before first picture');
    Native.PacketTimestampOffset:=1;
    Frame:=MakeFrame(10000);Sink.ConsumeFrame(Frame);ClearCaptureFrame(Frame);
    Check(Pipeline.ReadyForStaticRefresh,
      'Native duplicate input PTS+1ms blocked static refresh after completion');
    Native.DeferPacket:=True;
    Frame:=MakeFrame(11000);Sink.ConsumeFrame(Frame);ClearCaptureFrame(Frame);
    Check(not Pipeline.ReadyForStaticRefresh,
      'An older encoded picture certified a newer pending input');
    Native.CompletionKnown:=True;Native.CompletedTimestamp:=10000;
    Check(not Pipeline.ReadyForStaticRefresh,'Old native completion certified pending input');
    Native.CompletedTimestamp:=11000;
    Check(Pipeline.ReadyForStaticRefresh,'Explicit dropped-frame completion blocked retained refresh');
    Check(Pipeline.Statistics.LastPacketTimestampMilliseconds=10001,
      'Drop completion fabricated an encoded packet');
    CaptureStats:=Default(TCaptureWorkerStatistics);CaptureStats.State:=cwsRunning;
    CaptureStats.LastCompletedIterationTick:=12000;
    Changes:=Default(TVideoChangeStatistics);Changes.FramesForwarded:=2;Changes.LastChangedTick:=10000;
    Activity:=BuildVideoSenderActivity(12000,CaptureStats,Changes,Pipeline.Statistics,0);
    Check(Activity.Idle,'Finished native discard prevented idle certification');
    Check(Activity.LastFrameTimestampMilliseconds=10001,
      'Receiver was told to wait for a nonexistent dropped picture');
    Pipeline.Finish;
    Check(not Pipeline.ReadyForStaticRefresh,'Finished encoder allowed static refresh');
  finally Sink:=nil;Pipeline:=nil;ConfigSink:=nil;Packets:=nil;Encoder:=nil;end;
end;

begin
  try
    TestConfigurationValidation; TestStaticRefreshCompletionTimestamp;
    TestVideoQualityProfiles;
    TestVideoRateStatistics;
    TestBitrateAdaptation;
    TestBitrateRecoveryGate;
    TestBitrateFastReductionCooldown;
    TestResolutionAdaptation;
    TestResolutionRequiresExternalPressure;
    TestReceiverFeedbackCongestion;
    TestPipeline; TestActualPictures;
    TestAdaptiveDownscale;
    TestDataSaverDownscale;
    TestBalancedFullScreenDownscale;
    TestAdaptiveBitrateReconfiguration;
    TestLiveVideoProfile;
    TestAdaptiveResolutionReconfiguration(vcH264);
    TestAdaptiveResolutionReconfiguration(vcHevc);
    TestAdaptiveKeyFrameRequest;
    TestDynamicKeyFrameAvoidsReconfiguration;
    TestDynamicBitrateAvoidsReconfiguration;
    TestDeferredBitrateConfirmationAndRejection;
    TestBitrateFallsBackToReconfiguration;
    TestReceiverStarvationDeepensPacing;
    TestAutomaticVideoRecovery;
    TestBackpressureLatestCapture;
    TestDesktopChangeFiltering;
    TestGpuSurfaceBypassesCpuDuplicateComparison;
    TestDisabledPeriodicDesktopRefresh;
    TestActivityCapturePacing;
    TestCongestionCapturePacing;
    TestFilteredTransportCapturePacing;
    TestMeasuredEncoderCapturePacing;
    TestIdealSendWindowPressure;
    TestSevereQueueDelayDoesNotClampPacing;
    TestQueueBudgetScalesWithBitrate;
    TestBackpressureBudgetFollowsBitrate;
    TestCongestionWatermarksFollowBitrate;
    TestReceiverCongestionReasonAgreesWithTheOriginalChain;
    TestEveryReceiverCongestionReasonIsReachable;
    WriteLn('LetsAssist video encoder boundary tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
