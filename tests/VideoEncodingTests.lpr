program VideoEncodingTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline,
  LetsAssistVideoRecovery,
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
    (Length(AFrame.Pixels) = 0) then
    raise Exception.Create('Counting sink received an invalid frame');
  Inc(Count);
end;

function TPendingBytesSource.PendingBytes: QWord;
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
    (Profile.FramesPerSecond = 10) and
    (Profile.TargetBitrateBitsPerSecond = 8000000),
    'Quality video profile is invalid');
  Profile := VideoQualityProfileConfiguration(vqpBalanced);
  Check((VideoQualityProfileName(vqpBalanced) = 'Balanced') and
    (Profile.MaxWidth = 1920) and (Profile.MaxHeight = 1200) and
    (Profile.FramesPerSecond = 10) and
    (Profile.TargetBitrateBitsPerSecond = 5000000),
    'Balanced video profile is invalid');
  Profile := VideoQualityProfileConfiguration(vqpDataSaver);
  Check((VideoQualityProfileName(vqpDataSaver) = 'Data saver') and
    (Profile.MaxWidth = 1280) and (Profile.MaxHeight = 720) and
    (Profile.FramesPerSecond = 5) and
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
    Check(not Controller.Observe(vclElevated, 0, Bitrate) and
      (Bitrate = 2000000),
      'Adaptive bitrate reacted to one elevated sample');
    Check(Controller.Observe(vclElevated, 0, Bitrate) and
      (Bitrate = 1500000),
      'Adaptive bitrate did not reduce after sustained congestion');
    Check(Controller.Observe(vclClear, 1, Bitrate) and
      (Bitrate = 1125000),
      'Adaptive bitrate did not react to a dropped frame');
    Check(not Controller.Observe(vclClear, 0, Bitrate),
      'Adaptive bitrate recovered before three clear samples');
    Check(not Controller.Observe(vclClear, 0, Bitrate),
      'Adaptive bitrate recovered after only two clear samples');
    Check(Controller.Observe(vclClear, 0, Bitrate) and
      (Bitrate = 1325000),
      'Adaptive bitrate recovery step is invalid');
    Check(Controller.Observe(vclSevere, 0, Bitrate) and
      (Bitrate = 993750),
      'Adaptive bitrate did not react immediately to severe congestion');
    Statistics := Controller.Statistics;
    Check((Statistics.Reductions = 3) and (Statistics.Recoveries = 1) and
      (Statistics.CurrentBitrateBitsPerSecond = 993750) and
      (Statistics.MinimumBitrateBitsPerSecond = 500000) and
      (Statistics.MaximumBitrateBitsPerSecond = 2000000),
      'Adaptive bitrate statistics are invalid');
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

procedure TestAdaptiveResolutionReconfiguration;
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
    Statistics := Pipeline.Statistics;
    Check((ConfigurationCollector.Count = 2) and
      (ConfigurationCollector.Configuration.Width = 928) and
      (ConfigurationCollector.Configuration.Height = 528),
      'Adaptive pipeline did not send its reduced configuration');
    Check((Statistics.ConfiguredWidth = 928) and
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
    10, 2, 1000, @Pending.PendingBytes, 25, 50, 90);
  ChangeFilterInterface := ChangeFilter;
  try
    ChangeFilter.CaptureStarted;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 100,
      'Congestion pacing did not start clear');
    Pending.Value := 60;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 200,
      'Congestion pacing did not enter the elevated level');
    Pending.Value := 100;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 500,
      'Congestion pacing did not enter the severe level');
    Pending.Value := 40;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 200,
      'Congestion pacing did not retain hysteresis while recovering');
    Pending.Value := 20;
    Check(ChangeFilter.RecommendedFrameIntervalMilliseconds = 100,
      'Congestion pacing did not return to the clear level');
    Statistics := ChangeFilter.Statistics;
    Check((Statistics.CongestionLevel = vclClear) and
      (Statistics.CongestionTransitions = 4) and
      (Statistics.MaximumPendingBytes = 100),
      'Congestion pacing statistics are invalid');
  finally
    ChangeFilterInterface := nil;
    ChangeFilter := nil;
    OutputInterface := nil;
    Pending.Free;
  end;
end;

begin
  try
    TestConfigurationValidation;
    TestVideoQualityProfiles;
    TestVideoRateStatistics;
    TestBitrateAdaptation;
    TestResolutionAdaptation;
    TestPipeline;
    TestAdaptiveDownscale;
    TestDataSaverDownscale;
    TestBalancedFullScreenDownscale;
    TestAdaptiveBitrateReconfiguration;
    TestAdaptiveResolutionReconfiguration;
    TestAdaptiveKeyFrameRequest;
    TestAutomaticVideoRecovery;
    TestBackpressureLatestCapture;
    TestDesktopChangeFiltering;
    TestDisabledPeriodicDesktopRefresh;
    TestActivityCapturePacing;
    TestCongestionCapturePacing;
    WriteLn('LetsAssist video encoder boundary tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
