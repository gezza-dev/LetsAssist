unit LetsAssistScreenSender;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistCaptureActivity, LetsAssistDisplayModes, LetsAssistRemoteInputIntf, LetsAssistCaptureIntf, LetsAssistCaptureWorker, LetsAssistSession,
  LetsAssistVideoEncoderIntf, LetsAssistVideoEncodingPipeline, LetsAssistVideoProtocol, LetsAssistProtocol,
  LetsAssistVideoFramePreparation, LetsAssistProcessMetrics, LetsAssistLog,
  LetsAssistVideoSenderAdaptation, LetsAssistLatestFrameVideoEncoder;
type
  { Native hosts supply only capture and encoder. Framing, latest-frame
    admission, desktop refresh and congestion policies are the existing pipeline. }
  TResolutionCaptureFactory = function:IScreenCapture of object;
  TResolutionInputPermission = function:Boolean of object;
  TScreenSender=class
  private
    FWorker:TCaptureWorker;
    FSink:ICaptureFrameSink;
    FPipeline:TAdaptiveVideoEncodingPipeline;
    FChange:TDesktopChangeVideoFrameSink;
    FBackpressure:TBackpressureVideoFrameSink;
    FRate:TVideoBitrateAdaptationController;
    FResolution:TVideoResolutionAdaptationController;
    FSession:TSessionController;
    FLatest:TLatestFrameVideoEncoder;
    FAdaptation:TVideoSenderAdaptationState;
    FResources:TProcessResourceStatistics;
    FLogger:ILogger;
    FNextPoll,FNextFlow,FNextActivity,FStarted:QWord;

    function Parts:TVideoSenderParts;
    procedure Log(Level:TLogLevel;const Text:string);
  public
    constructor Create(Session:TSessionController;const Capture:IScreenCapture;
      const Encoder:IVideoEncoder;Codec:TVideoCodec;Logger:ILogger=nil);
    destructor Destroy;override;
    procedure ChangeDisplayMode(const Control:IDisplayModeControl;NativeId:Cardinal;
      const Input:IRemoteInputInjector;CanControl:TResolutionInputPermission;Factory:TResolutionCaptureFactory;
      Profile:TVideoQualityProfile);
    procedure ApplyProfile(Profile:TVideoQualityProfile);
    procedure SetProcessResources(const Value:TProcessResourceStatistics);
    procedure Poll;
    procedure RequestEncoder(const Encoder: IVideoEncoder; Codec: TVideoCodec; Revision: Cardinal);
    function EncoderSelectionResult(out Revision: Cardinal; out ErrorText: string): Boolean;
    function ActiveCodecProfile:TVideoCodecProfile;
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
procedure ChangeScreenCaptureDisplayMode(const Control:IDisplayModeControl;NativeId:Cardinal;
  const Input:IRemoteInputInjector;CanControl:TResolutionInputPermission;Factory:TResolutionCaptureFactory;
  const Sink:ICaptureFrameSink;Pipeline:TAdaptiveVideoEncodingPipeline;
  Changes:TDesktopChangeVideoFrameSink;Profile:TVideoQualityProfile;var Worker:TCaptureWorker);
procedure SuspendScreenCapture(var Worker:TCaptureWorker);
procedure ResumeScreenCapture(const Capture:IScreenCapture;const Sink:ICaptureFrameSink;
  Pipeline:TAdaptiveVideoEncodingPipeline;Changes:TDesktopChangeVideoFrameSink;
  Profile:TVideoQualityProfile;var Worker:TCaptureWorker);
function ScreenVideoProfileConfiguration(Profile:TVideoQualityProfile):TVideoProfileConfiguration;
procedure ApplyScreenVideoProfile(Profile:TVideoQualityProfile;
  Pipeline:TAdaptiveVideoEncodingPipeline;Rate:TVideoBitrateAdaptationController;
  Changes:TDesktopChangeVideoFrameSink;Pressure:TBackpressureVideoFrameSink;
  var Resolution:TVideoResolutionAdaptationController);
implementation
uses Math, LetsAssistVideoRecovery, LetsAssistVideoSessionPipeline;
function ScreenVideoProfileConfiguration(Profile:TVideoQualityProfile):TVideoProfileConfiguration;

begin
  Result:=VideoQualityProfileConfiguration(Profile);

end;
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
    Pipeline.AttachCaptureSizeControl(Capture);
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
procedure ApplyScreenVideoProfile(Profile:TVideoQualityProfile;
  Pipeline:TAdaptiveVideoEncodingPipeline;Rate:TVideoBitrateAdaptationController;
  Changes:TDesktopChangeVideoFrameSink;Pressure:TBackpressureVideoFrameSink;
  var Resolution:TVideoResolutionAdaptationController);
var Configuration:TVideoProfileConfiguration;Next:TVideoResolutionAdaptationController;Bitrate:Cardinal;
begin
  if not Assigned(Pipeline) or not Assigned(Rate) or not Assigned(Changes) or
    not Assigned(Pressure) then raise Exception.Create('Video sender is not ready');
  Configuration:=ScreenVideoProfileConfiguration(Profile);
  Next:=TVideoResolutionAdaptationController.Create(Configuration.MaxWidth,
    Configuration.MaxHeight,Configuration.TargetBitrateBitsPerSecond);
  Resolution.Free;Resolution:=Next;
  Bitrate:=Rate.SetProfileLimits(Configuration.TargetBitrateBitsPerSecond,
    Max(300000,Configuration.TargetBitrateBitsPerSecond div 4));
  Pipeline.RequestProfile(Configuration,Bitrate);
  Changes.SetProfileFrameRates(Configuration.FramesPerSecond,Configuration.IdleFramesPerSecond);
  Changes.SetTargetBitrateBitsPerSecond(Bitrate);
  Pressure.SetTargetBitrateBitsPerSecond(Bitrate);
end;
procedure SuspendScreenCapture(var Worker:TCaptureWorker);
begin
  if Assigned(Worker) then Worker.StopAndWait(False); { No EOS or encoder drain. }
  FreeAndNil(Worker);
end;
procedure ResumeScreenCapture(const Capture:IScreenCapture;const Sink:ICaptureFrameSink;
  Pipeline:TAdaptiveVideoEncodingPipeline;Changes:TDesktopChangeVideoFrameSink;
  Profile:TVideoQualityProfile;var Worker:TCaptureWorker);
begin
  if Assigned(Worker) then raise Exception.Create('Capture must be suspended before changing its display');
  Pipeline.AttachCaptureSizeControl(Capture);
  { Native desktop geometry can change while encoded pixel dimensions remain
    identical. Recreate the encoder even in that case, on the new worker. }
  Pipeline.RequestEncoderRestart;
  Pipeline.RequestKeyFrame;
  Changes.RequestRefreshFrame;
  Worker:=TCaptureWorker.Create(Capture,Sink,ScreenVideoProfileConfiguration(Profile).FramesPerSecond);
  try Worker.StartCapture;except FreeAndNil(Worker);raise;end;
end;
procedure ChangeScreenCaptureDisplayMode(const Control:IDisplayModeControl;NativeId:Cardinal;
  const Input:IRemoteInputInjector;CanControl:TResolutionInputPermission;Factory:TResolutionCaptureFactory;
  const Sink:ICaptureFrameSink;Pipeline:TAdaptiveVideoEncodingPipeline;
  Changes:TDesktopChangeVideoFrameSink;Profile:TVideoQualityProfile;var Worker:TCaptureWorker);
var
  Capture: IScreenCapture;
  procedure RestartCapture;
  begin
    try
      Capture := Factory();
      ResumeScreenCapture(Capture, Sink, Pipeline, Changes, Profile, Worker);
    except
      { Restore the original desktop before retrying if capture recreation
        failed. If this also fails, the host must terminate the video session. }
      Control.Restore;
      Capture := Factory();
      ResumeScreenCapture(Capture, Sink, Pipeline, Changes, Profile, Worker);
      raise;
    end;
  end;
begin
  if not Assigned(Control) or not Assigned(Worker) or not Assigned(Factory) then
    raise Exception.Create('Screen resolution control is unavailable');
  SuspendScreenCapture(Worker);
  try
    if Assigned(Input) then Input.SetEnabled(False); { Release held keys/buttons before changing geometry. }
    Control.Apply(NativeId);
  finally
    try
      RestartCapture;
    finally
      { Control can be revoked or the session closed while the native change
        blocks. Never restore permission from the snapshot taken beforehand. }
      if Assigned(Input) then
        Input.SetEnabled(Assigned(Worker) and Assigned(CanControl) and CanControl());
    end;
  end;
end;
procedure TScreenSender.ChangeDisplayMode(const Control: IDisplayModeControl;
  NativeId: Cardinal; const Input: IRemoteInputInjector; CanControl: TResolutionInputPermission;
  Factory: TResolutionCaptureFactory; Profile: TVideoQualityProfile);
begin
  try
    ChangeScreenCaptureDisplayMode(Control, NativeId, Input, CanControl, Factory,
      FSink, FPipeline, FChange, Profile, FWorker);
  finally
    ResetVideoSenderAfterCaptureRestart(FAdaptation,Parts,GetTickCount64);
    FNextFlow:=GetTickCount64+VIDEO_FLOW_TELEMETRY_INTERVAL_MS;
    Log(llInfo,'Video display transition: encoder restart requested, new observation baselines, fresh key frame, local pacing sampled every second for five seconds');
  end;
end;
procedure TScreenSender.ApplyProfile(Profile:TVideoQualityProfile);
begin

 ApplyScreenVideoProfile(Profile,FPipeline,FRate,FChange,FBackpressure,FResolution);
end;
constructor TScreenSender.Create(Session:TSessionController;const Capture:IScreenCapture;
  const Encoder:IVideoEncoder;Codec:TVideoCodec;Logger:ILogger);
var Profile:TVideoProfileConfiguration;Framer:TVideoPacketFramer;
  PacketSink:IEncodedVideoPacketSink;ConfigSink:IVideoEncoderConfigurationSink;
  Latest:IVideoEncoder;InitialBitrate:Cardinal;

begin
  inherited Create;
  FSession:=Session;FLogger:=Logger;
  Profile:=ScreenVideoProfileConfiguration(vqpQuality);

  Session.StartVideoSend;
  Framer:=TVideoPacketFramer.Create(TSessionVideoWireSink.Create(Session),Session.CodecSelectionNegotiated);
  PacketSink:=Framer;ConfigSink:=Framer;
  FLatest:=TLatestFrameVideoEncoder.Create(Encoder);Latest:=FLatest;
  FRate:=TVideoBitrateAdaptationController.Create(Profile.TargetBitrateBitsPerSecond,
    Max(300000,Profile.TargetBitrateBitsPerSecond div 4),20000,True,
    VIDEO_INITIAL_TARGET_BITRATE);
  FResolution:=TVideoResolutionAdaptationController.Create(Profile.MaxWidth,Profile.MaxHeight,Profile.TargetBitrateBitsPerSecond);

  InitialBitrate:=FRate.Statistics.CurrentBitrateBitsPerSecond;

  BuildScreenCapturePipeline(Session,Capture,Latest,ConfigSink,PacketSink,Profile,
    InitialBitrate,Codec,nil,nil,FPipeline,FBackpressure,FChange,FSink,FWorker);

  FWorker.StartCapture;
  FStarted:=GetTickCount64;
  FAdaptation.RateSnapshot.TimestampMilliseconds:=FStarted;FAdaptation.RateSnapshotValid:=True;
  FAdaptation.FlowRateSnapshot:=FAdaptation.RateSnapshot;FAdaptation.FlowRateSnapshotValid:=True;
  FAdaptation.FlowTransportSnapshot:=Session.VideoTransportSendStatistics;FAdaptation.FlowTransportSnapshotValid:=True;
  FNextPoll:=FStarted+VIDEO_TELEMETRY_INTERVAL_MS;FNextFlow:=FStarted+VIDEO_FLOW_TELEMETRY_INTERVAL_MS;

end;
destructor TScreenSender.Destroy;
begin
  if Assigned(FWorker) then FWorker.StopAndWait(False);
  FreeAndNil(FWorker);

  if Assigned(FLatest) then
    try FLatest.Reset;except end;
  FSink:=nil;
  FreeAndNil(FRate);FreeAndNil(FResolution);inherited Destroy;
end;
function TScreenSender.Parts:TVideoSenderParts;
begin
 Result.Session:=FSession;Result.Worker:=FWorker;Result.Pipeline:=FPipeline;
 Result.Latest:=FLatest;Result.Changes:=FChange;Result.Pressure:=FBackpressure;
 Result.Rate:=FRate;Result.Resolution:=FResolution;

end;
procedure TScreenSender.Log(Level:TLogLevel;const Text:string);
begin if Assigned(FLogger) then FLogger.Log(Level,Text);end;
procedure TScreenSender.SetProcessResources(const Value:TProcessResourceStatistics);
begin FResources:=Value;end;
procedure TScreenSender.Poll;
var Stats:TCaptureWorkerStatistics;NowTick:QWord;Activity:TVideoSenderActivity;ErrorText:string;
begin
 if not Assigned(FWorker) then
   raise EVideoEncoder.Create('Screen capture restart failed');
 Stats:=FWorker.Statistics;
 ErrorText:=Stats.LastError;
 if Stats.State<>cwsFailed then ErrorText:=FLatest.Statistics.LastError;
 if (Stats.State=cwsFailed) or (ErrorText<>'') then begin
  // Report before disconnect archives the log, including failures after the
  // last changed picture (no subsequent submission to observe the error).
  Log(llError,'Screen video failed: '+ErrorText);
  raise EVideoEncoder.Create('Screen video failed: '+ErrorText);
 end;
 NowTick:=GetTickCount64;
 if FSession.CanSendVideoSenderActivity and (NowTick>=FNextActivity) then begin
  Activity:=BuildVideoSenderActivity(NowTick,Stats,FChange.Statistics,
    FPipeline.Statistics,FSession.PendingVideoBytes);

  try FSession.SendVideoSenderActivity(Activity);
  except on E:Exception do Log(llWarning,'Video sender activity could not be sent: '+E.Message);end;
  FNextActivity:=NowTick+VIDEO_SENDER_ACTIVITY_INTERVAL_MS;
 end;

 if NowTick>=FNextFlow then begin
  ObserveVideoSenderFlow(FAdaptation,Parts,NowTick,FStarted,@Log);
  FNextFlow:=NowTick+VIDEO_FLOW_TELEMETRY_INTERVAL_MS;
 end;
 if NowTick>=FNextPoll then begin
  ObserveVideoSenderSample(FAdaptation,Parts,NowTick,FStarted,FResources,FWorker.Statistics.BackendName,@Log);
  FNextPoll:=NowTick+VIDEO_TELEMETRY_INTERVAL_MS;
 end;
end;
procedure TScreenSender.RequestEncoder(const Encoder: IVideoEncoder; Codec: TVideoCodec; Revision: Cardinal);
begin FPipeline.RequestEncoder(Encoder,Codec,Revision);FChange.RequestRefreshFrame;FWorker.WakeCapture;end;
function TScreenSender.ActiveCodecProfile:TVideoCodecProfile;
var Name:string;Stats:TLatestFrameVideoEncoderStatistics;
begin
 Result:=vcpNone;
 if not Assigned(FLatest) then Exit;
 Stats:=FLatest.Statistics;
 if (Stats.FramesEncoded=0) or (Stats.LastError<>'') then Exit;
 Name:=FLatest.EncoderName;
 if Pos('libx265',Name)>0 then Result:=vcpHevcSoftware
 else if Pos('libx264',Name)>0 then Result:=vcpH264Software
 else if Pos('h264_videotoolbox',Name)>0 then Result:=vcpH264Hardware
 else if Pos('hevc_videotoolbox',Name)>0 then Result:=vcpHevcHardware;
end;
function TScreenSender.EncoderSelectionResult(out Revision: Cardinal; out ErrorText: string): Boolean;
begin
 Result:=FPipeline.EncoderSelectionResult(Revision,ErrorText);
 if FWorker.Statistics.State=cwsFailed then begin
   ErrorText:=FWorker.Statistics.LastError;Result:=True;
 end;
 if FLatest.Statistics.LastError<>'' then begin
   ErrorText:=FLatest.Statistics.LastError;Result:=True;
 end;
end;
procedure TScreenSender.RequestKeyFrame;
begin FPipeline.RequestKeyFrame;FChange.RequestRefreshFrame;FWorker.WakeCapture;end;
procedure TScreenSender.ReceiverFeedback(const Feedback:TVideoReceiverFeedback);
var Tick:QWord;
begin

 Tick:=GetTickCount64;ApplyVideoSenderFeedback(FAdaptation,Parts,Feedback,Tick,Tick);
end;
end.
