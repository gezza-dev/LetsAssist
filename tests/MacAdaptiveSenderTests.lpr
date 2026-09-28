program MacAdaptiveSenderTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, LetsAssistVideoReceiverControl, LetsAssistAsyncVideoDecoder, SysUtils, LetsAssistLog, LetsAssistProcessMetrics,
  LetsAssistCursorProtocol, LetsAssistVideoProtocol, LetsAssistVideoRecovery,
  LetsAssistVideoSenderAdaptation, LetsAssistVideoEncodingPipeline, LetsAssistCaptureIntf, LetsAssistCrypto, LetsAssistSession,
  LetsAssistProtocol, LetsAssistVideoEncoderIntf, LetsAssistVideoDecoderIntf,
  LetsAssistVideoSessionPipeline, LetsAssistLatestVideoFrame, LetsAssistScreenSender,
  LetsAssistFFmpegH264Encoder, MacVideoDecoder, MacDeviceIdentity, MacFileCredential,
  MacSessionTransport, LetsAssistAutomaticSessionFlow;
type
  TProbe=class(TObject,ILogger,ILetsAssistSessionObserver)
    FlowSamples,AdaptiveSamples,ActivityReports,IdleReports:Integer;
    ReceiverSide:Boolean;
    procedure Log(Level:TLogLevel;const Text:string);
    procedure SessionStateChanged(State:TSessionState;const Detail:string);
    procedure SessionMessage(Kind:TMessageType;const Detail:string);
    procedure SessionClipboardTextReceived(const Text:UTF8String);
    procedure SessionLogLinesReceived(const Text:UTF8String);
    procedure SessionRemoteCursorStateReceived(const State:TRemoteCursorState);
    procedure SessionVideoReceiverFeedbackReceived(const Feedback:TVideoReceiverFeedback);
    procedure SessionVideoSenderActivityReceived(const Activity:TVideoSenderActivity);
  end;
  TPatternCapture=class(TInterfacedObject,IScreenCapture)
    Active:Boolean;
    function BackendName:string;
    procedure Start;
    procedure Stop;
    function IsActive:Boolean;
    function CaptureFrame(out Frame:TCaptureFrame):Boolean;
  end;
function TPatternCapture.BackendName:string;begin Result:='Synthetic receiver fixture';end;
procedure TPatternCapture.Start;begin Active:=True;end;
procedure TPatternCapture.Stop;begin Active:=False;end;
function TPatternCapture.IsActive:Boolean;begin Result:=Active;end;
function TPatternCapture.CaptureFrame(out Frame:TCaptureFrame):Boolean;
var I:Integer;
begin
  Frame:=Default(TCaptureFrame);Result:=Active;if not Result then Exit;
  Frame.Width:=320;Frame.Height:=240;Frame.Stride:=1280;Frame.TimestampMilliseconds:=GetTickCount64;
  SetLength(Frame.Pixels,320*240*4);FillChar(Frame.Pixels[0],Length(Frame.Pixels),128);
  for I:=0 to 320*240-1 do Frame.Pixels[I*4+3]:=255;
end;
var Crypto:TOpaqueCryptoLibrary;Credential:TMacFileCredential;
  ST,CT:TMacSessionTransport;Server,Client:TSessionController;
  Flow:TAutomaticSessionFlow;Sender:TScreenSender;Capture:IScreenCapture;Encoder:IVideoEncoder;
  Decoder:IVideoDecoder;Frames:IDecodedVideoFrameSink;Latest:TLatestDecodedVideoFrame;
  Pipeline:TSessionVideoReceivePipeline;Deadline,StartSample:QWord;Password:string;Cycle:Integer;
  Probe:TProbe;Frame:TDecodedVideoFrame;Generation:QWord;Async:TAsyncVideoDecoder;
  Codec:TVideoCodec;Recovery:TSessionVideoReceiverControl;LastActivity:TVideoSenderActivity;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure TProbe.Log(Level:TLogLevel;const Text:string);
begin
 if Pos('Video flow 1s:',Text)=1 then Inc(FlowSamples);
 if Pos('Video latency:',Text)=1 then Inc(AdaptiveSamples);
 if Pos('Video bitrate adapted:',Text)=1 then WriteLn(Text);
end;
procedure TProbe.SessionStateChanged(State:TSessionState;const Detail:string);begin end;
procedure TProbe.SessionMessage(Kind:TMessageType;const Detail:string);begin end;
procedure TProbe.SessionClipboardTextReceived(const Text:UTF8String);begin end;
procedure TProbe.SessionLogLinesReceived(const Text:UTF8String);begin end;
procedure TProbe.SessionRemoteCursorStateReceived(const State:TRemoteCursorState);begin end;
procedure TProbe.SessionVideoReceiverFeedbackReceived(const Feedback:TVideoReceiverFeedback);
begin if Assigned(Sender) then Sender.ReceiverFeedback(Feedback);end;
procedure TProbe.SessionVideoSenderActivityReceived(const Activity:TVideoSenderActivity);
begin
 Inc(ActivityReports);if Activity.Idle then Inc(IdleReports);
 LastActivity:=Activity;
 if Assigned(Recovery) then Recovery.NoteSenderActivity(Activity,GetTickCount64);
end;
procedure Pump;
begin ST.Pump;CT.Pump;Flow.Advance(Server);if Sender<>nil then Sender.Poll;Sleep(2);end;
procedure WaitState(Session:TSessionController;State:TSessionState);
begin
  Deadline:=GetTickCount64+15000;
  repeat Pump;if Session.State=State then Exit;until GetTickCount64>=Deadline;
  raise Exception.Create('Session timeout: '+SessionStateName(Session.State));
end;
begin
  try
    Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1)+'/libletsassist_crypto.dylib');
    Credential:=EnsureMacDeviceIdentity(ParamStr(3),Crypto);
    ST:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',Credential,True);
    CT:=TMacSessionTransport.Create(nil,ParamStr(1)+'/libmsquic.dylib',nil);
    for Cycle:=1 to 2 do begin
    if Cycle=1 then Codec:=vcH264 else Codec:=vcHevc;
    Probe:=TProbe.Create;
    Server:=TSessionController.Create(ST,nil,'Receiver fixture',Crypto,ST,nil,nil,Cycle=2,Cycle=2,nil,
      LETSASSIST_CAPABILITY_SCREEN_CAPTURE or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC or LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY);
    Client:=TSessionController.Create(CT,nil,'Viewer fixture',Crypto,CT,nil,nil,Cycle=2,Cycle=2,nil,
      LETSASSIST_CAPABILITY_SCREEN_VIEW or LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC or LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY);
    Flow:=TAutomaticSessionFlow.Create;
    Client.SetObserver(Probe);Server.SetObserver(Probe);
      Password:=Crypto.GenerateTemporaryPassword;Server.Listen(45993,Password);
      Client.Connect('127.0.0.1',45993);WaitState(Client,ssAwaitingPassword);
      Client.SupplyTemporaryPassword(Password);Password:='';WaitState(Client,ssReady);
      Latest:=TLatestDecodedVideoFrame.Create;Frames:=Latest;
      Async:=TAsyncVideoDecoder.Create(TMacVideoDecoder.Create(ParamStr(2)+'/libletsassist_video.dylib',False));Decoder:=Async;
      Pipeline:=TSessionVideoReceivePipeline.Create(Decoder,Frames,Codec);
      Client.SetVideoObserver(Pipeline);Client.AnnounceVideoReceiveReady;
      Deadline:=GetTickCount64+5000;
      repeat Pump;until Server.CanStartVideoSend or (GetTickCount64>=Deadline);
      Check(Server.CanStartVideoSend,'Decoder readiness gate');
      Capture:=TPatternCapture.Create;
      Encoder:=TFFmpegH264Encoder.Create(ParamStr(2)+'/libletsassist_video.dylib',nil,False,Codec);
      Sender:=TScreenSender.Create(Server,Capture,Encoder,Codec,Probe);
      Deadline:=GetTickCount64+10000;
      repeat Pump;Check(not Pipeline.Failed,Pipeline.ErrorDetail);until (Latest.Statistics.FramesReceived>0) or (GetTickCount64>=Deadline);
      Check(Latest.Statistics.FramesReceived>0,'First encoded frame across authenticated QUIC');
      Recovery:=TSessionVideoReceiverControl.Create(GetTickCount64,@Client.RequestVideoKeyFrame,
        @Client.SendVideoReceiverFeedback,@Probe.Log);
      StartSample:=GetTickCount64;Deadline:=StartSample+12000;
      repeat
        Pump;
        Check(not Pipeline.Failed,Pipeline.ErrorDetail);
        if Latest.TryTakeLatest(Frame,Generation) then ClearDecodedVideoFrame(Frame);
        Recovery.Poll(GetTickCount64,Latest.Statistics,Async,
          Default(TVideoPresentationFeedback),0,Client.CanSendVideoReceiverFeedback);
      until GetTickCount64>=Deadline;
      Check(Probe.FlowSamples>=10,'Shared one-second startup flow was not sampled');
      Check(Probe.AdaptiveSamples>=2,'Shared five-second adaptation was not sampled');
      Check((Probe.ActivityReports>=10) and (Probe.IdleReports>0),'Sender did not certify idle desktop');
      Check(Recovery.Statistics.AutomaticRequestsIssued=0,'Healthy idle triggered unnecessary recovery');
      Check(LastActivity.LastFrameTimestampMilliseconds<=Latest.Statistics.LastFrameTimestampMilliseconds,
        'Idle watermark not delivered to decoder');
      Sender.ApplyProfile(vqpDataSaver);Sender.ApplyProfile(vqpBalanced);Sender.ApplyProfile(vqpQuality);
      Sender.RequestKeyFrame;
      Deadline:=GetTickCount64+1200;repeat Pump;until GetTickCount64>=Deadline;
      Recovery.Free;Recovery:=nil;
      Client.Disconnect('receiver fixture complete');WaitState(Server,ssIdle);
      FreeAndNil(Sender);Capture:=nil;Encoder:=nil;
      WaitState(Client,ssIdle);Client.SetVideoObserver(nil);FreeAndNil(Pipeline);Frames:=nil;Decoder:=nil;
      WriteLn('PASS adaptive codec ',Ord(Codec),': shared 1s/5s sampling, progressive startup, receiver feedback, idle activity watermark, watchdog, profile changes, QUIC and native decode');
      Client.SetObserver(nil);Server.SetObserver(nil);Flow.Free;Client.Free;Server.Free;Probe.Free;
    end;
    CT.Free;ST.Free;Credential.Free;Crypto.Free;
  except on E:Exception do begin WriteLn(StdErr,E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end.
