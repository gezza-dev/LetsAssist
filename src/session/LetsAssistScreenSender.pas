unit LetsAssistScreenSender;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistCaptureIntf, LetsAssistCaptureWorker, LetsAssistSession,
  LetsAssistVideoEncoderIntf, LetsAssistVideoEncodingPipeline, LetsAssistVideoProtocol, LetsAssistProtocol,
  LetsAssistVideoFramePreparation;
type
  { Native hosts supply only capture and encoder. Framing, latest-frame
    admission, desktop refresh and congestion policies are the existing pipeline. }
  TScreenSender=class
  private
    FWorker:TCaptureWorker;
    FSink:ICaptureFrameSink;
    FPipeline:TAdaptiveVideoEncodingPipeline;
    FChange:TDesktopChangeVideoFrameSink;
    FBackpressure:TBackpressureVideoFrameSink;
    FRate:TVideoBitrateAdaptationController;
    FNextPoll,FLastDrops:QWord;
  public
    constructor Create(Session:TSessionController;const Capture:IScreenCapture;
      const Encoder:IVideoEncoder;Codec:TVideoCodec);
    destructor Destroy;override;
    procedure Poll;
    procedure RequestKeyFrame;
    procedure ReceiverFeedback(const Feedback:TVideoReceiverFeedback);
  end;
{ Extracted from MainForm.StartVideoSend: both platforms build the same
  admission/refresh chain. Platform capture, scaler and codec are injected. }
procedure BuildScreenCapturePipeline(Session:TSessionController;
  const Capture:IScreenCapture;const Encoder:IVideoEncoder;
  const ConfigSink:IVideoEncoderConfigurationSink;const PacketSink:IEncodedVideoPacketSink;
  const Profile:TVideoProfileConfiguration;InitialBitrate:Cardinal;Codec:TVideoCodec;
  const Scaler:IVideoFrameScaler;const StartupGate:ICaptureStartupGate;
  out Pipeline:TAdaptiveVideoEncodingPipeline;out Pressure:TBackpressureVideoFrameSink;
  out Changes:TDesktopChangeVideoFrameSink;out Sink:ICaptureFrameSink;out Worker:TCaptureWorker);
implementation
uses Math, LetsAssistLatestFrameVideoEncoder, LetsAssistVideoSessionPipeline;
procedure BuildScreenCapturePipeline(Session:TSessionController;
  const Capture:IScreenCapture;const Encoder:IVideoEncoder;
  const ConfigSink:IVideoEncoderConfigurationSink;const PacketSink:IEncodedVideoPacketSink;
  const Profile:TVideoProfileConfiguration;InitialBitrate:Cardinal;Codec:TVideoCodec;
  const Scaler:IVideoFrameScaler;const StartupGate:ICaptureStartupGate;
  out Pipeline:TAdaptiveVideoEncodingPipeline;out Pressure:TBackpressureVideoFrameSink;
  out Changes:TDesktopChangeVideoFrameSink;out Sink:ICaptureFrameSink;out Worker:TCaptureWorker);
var PipelineRef,PressureRef:ICaptureFrameSink;
begin
  Pipeline:=nil;Pressure:=nil;Changes:=nil;Sink:=nil;Worker:=nil;
  try
    Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,ConfigSink,PacketSink,
      Profile.FramesPerSecond,InitialBitrate,Profile.MaxWidth,Profile.MaxHeight,Scaler,Codec);
    PipelineRef:=Pipeline;
    Pressure:=TBackpressureVideoFrameSink.Create(PipelineRef,@Session.PendingVideoBytes,
      512*1024,@Session.VideoTransportSendStatistics);PressureRef:=Pressure;
    Changes:=TDesktopChangeVideoFrameSink.Create(PressureRef,0,
      Profile.FramesPerSecond,Profile.IdleFramesPerSecond,1000,@Session.PendingVideoBytes,
      128*1024,384*1024,768*1024,@Session.VideoTransportSendStatistics,@Pipeline.ReadyForStaticRefresh);
    Sink:=Changes;
    Changes.SetTargetBitrateBitsPerSecond(InitialBitrate);
    Pressure.SetTargetBitrateBitsPerSecond(InitialBitrate);
    Worker:=TCaptureWorker.Create(Capture,Sink,Profile.FramesPerSecond,3,StartupGate);
  except
    FreeAndNil(Worker);Sink:=nil;Pipeline:=nil;Pressure:=nil;Changes:=nil;raise;
  end;
end;
constructor TScreenSender.Create(Session:TSessionController;const Capture:IScreenCapture;
  const Encoder:IVideoEncoder;Codec:TVideoCodec);
var Profile:TVideoProfileConfiguration;Framer:TVideoPacketFramer;
  PacketSink:IEncodedVideoPacketSink;ConfigSink:IVideoEncoderConfigurationSink;
  Latest:IVideoEncoder;
begin
  inherited Create;
  Profile:=VideoQualityProfileConfiguration(vqpQuality);
  Session.StartVideoSend;
  Framer:=TVideoPacketFramer.Create(TSessionVideoWireSink.Create(Session));
  PacketSink:=Framer;ConfigSink:=Framer;
  Latest:=TLatestFrameVideoEncoder.Create(Encoder);
  FRate:=TVideoBitrateAdaptationController.Create(Profile.TargetBitrateBitsPerSecond,
    Max(300000,Profile.TargetBitrateBitsPerSecond div 4),20000,False);
  BuildScreenCapturePipeline(Session,Capture,Latest,ConfigSink,PacketSink,Profile,
    Profile.TargetBitrateBitsPerSecond,Codec,nil,nil,FPipeline,FBackpressure,FChange,FSink,FWorker);
  FWorker.StartCapture;
end;
destructor TScreenSender.Destroy;
begin
  if Assigned(FWorker) then FWorker.StopAndWait(False);
  FreeAndNil(FWorker);FSink:=nil;FreeAndNil(FRate);inherited Destroy;
end;
procedure TScreenSender.Poll;
var Stats:TCaptureWorkerStatistics;Pressure:TVideoBackpressureStatistics;
  Changes:TVideoChangeStatistics;Rate:Cardinal;
begin
  Stats:=FWorker.Statistics;
  if Stats.State=cwsFailed then raise Exception.Create(Stats.LastError);
  if GetTickCount64<FNextPoll then Exit;
  FNextPoll:=GetTickCount64+1000;Pressure:=FBackpressure.Statistics;Changes:=FChange.Statistics;
  if FRate.Observe(Changes.CongestionLevel,Pressure.FramesDropped-FLastDrops,Rate) then begin
    FPipeline.RequestTargetBitrate(Rate);FBackpressure.SetTargetBitrateBitsPerSecond(Rate);
    FChange.SetTargetBitrateBitsPerSecond(Rate);
  end;
  FLastDrops:=Pressure.FramesDropped;
end;
procedure TScreenSender.RequestKeyFrame;
begin FPipeline.RequestKeyFrame;FChange.RequestRefreshFrame;end;
procedure TScreenSender.ReceiverFeedback(const Feedback:TVideoReceiverFeedback);
begin
  FChange.SetExternalCongestionLevel(VideoReceiverCongestionLevel(
    Feedback.DisplayQueueMilliseconds,Feedback.DecodedFramesPerSecondTenths,
    Feedback.DisplayedFramesPerSecondTenths,Feedback.StaleFramesReplacedSinceLastReport,Feedback.CpuPercentTenths));
end;
end.
