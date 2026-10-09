program VideoReceiverControlTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLog, LetsAssistProtocol, LetsAssistVideoReceiverControl,
  LetsAssistLatestVideoFrame, LetsAssistAsyncVideoDecoder, LetsAssistVideoSenderAdaptation, LetsAssistVideoEncodingPipeline;
type
  TPeer=class
    Feedback:TVideoReceiverFeedback;
    Sends,Requests:Integer;
    FailSend,FailRequest:Boolean;
    Logs:string;
    procedure Send(const Value:TVideoReceiverFeedback);
    procedure Request;
    procedure Log(Level:TLogLevel;const Text:string);
  end;
procedure TPeer.Send(const Value:TVideoReceiverFeedback);
begin Inc(Sends);Feedback:=Value;if FailSend then raise Exception.Create('fixture send failure');end;
procedure TPeer.Request;
begin Inc(Requests);if FailRequest then raise Exception.Create('fixture request failure');end;
procedure TPeer.Log(Level:TLogLevel;const Text:string);
begin Logs:=Logs+Text+LineEnding;end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var P:TPeer;C:TSessionVideoReceiverControl;Frames:TLatestVideoFrameStatistics;
  Presenter:TVideoPresentationFeedback;Decoder:TAsyncVideoDecoderStatistics;
  Activity:TVideoSenderActivity;Count:Integer;
begin
 P:=TPeer.Create;C:=TSessionVideoReceiverControl.Create(100,@P.Request,@P.Send,@P.Log);
 try
  Frames:=Default(TLatestVideoFrameStatistics);Presenter:=Default(TVideoPresentationFeedback);
  Check(not C.FeedbackDue(1099) and C.FeedbackDue(1100),'Feedback cadence');
  Frames.FramesReceived:=25;Frames.FramesDisplayed:=20;Frames.FramesReplaced:=2;
  Frames.LastDisplayQueueLatencyMilliseconds:=7;
  C.SendSample(1100,Frames,Presenter,3,4,123);
  Check((P.Feedback.DecodedFramesPerSecondTenths=250) and
    (P.Feedback.DisplayedFramesPerSecondTenths=200),'Original Windows rate calculation');
  Check((P.Feedback.DisplayQueueMilliseconds=10) and
    (P.Feedback.StaleFramesReplacedSinceLastReport=6) and (P.Feedback.CpuPercentTenths=123),'Queue sum, discarded packets, CPU');
  Presenter.Active:=True;Presenter.FramesPresented:=35;Presenter.FramesReplaced:=5;
  Presenter.LastQueueAgeMilliseconds:=18;Frames.FramesReceived:=50;Frames.FramesDisplayed:=49;
  C.SendSample(2100,Frames,Presenter,12,1,0);
  Check((P.Feedback.DisplayedFramesPerSecondTenths=150) and
    (P.Feedback.DisplayQueueMilliseconds=30) and (P.Feedback.StaleFramesReplacedSinceLastReport=4),'Native presentation counters');
  Count:=P.Sends;C.TargetRecreated;Presenter.FramesPresented:=40;
  C.SendSample(3100,Frames,Presenter,60000,50000,0);Check(P.Sends=Count,'Target rebind must defer exactly one sample');
  Presenter.FramesPresented:=45;C.SendSample(4100,Frames,Presenter,0,0,0);
  Check((P.Sends=Count+1) and (P.Feedback.DisplayedFramesPerSecondTenths=50) and
    (P.Feedback.StaleFramesReplacedSinceLastReport=0),'Rebind must update baselines and consume losses');
  Frames:=Default(TLatestVideoFrameStatistics);Presenter:=Default(TVideoPresentationFeedback);
  C.SendSample(5100,Frames,Presenter,0,0,0);
  Check((P.Feedback.DisplayedFramesPerSecondTenths=0) and
    (P.Feedback.DecodedFramesPerSecondTenths=0) and
    (P.Feedback.StaleFramesReplacedSinceLastReport=0),'Counter rollback underflow');
  C.SendSample(1,Frames,Presenter,0,0,0);Check(P.Feedback.DecodedFramesPerSecondTenths=0,'Clock rollback');
  Frames.LastDisplayQueueLatencyMilliseconds:=70000;Frames.FramesReplaced:=70000;
  C.SendSample(6100,Frames,Presenter,10,50,65535);
  Check((P.Feedback.DisplayQueueMilliseconds=65535) and
    (P.Feedback.StaleFramesReplacedSinceLastReport=65535),'Protocol saturation');
  P.FailSend:=True;C.SendSample(7100,Frames,Presenter,0,0,0);
  Check(not C.FeedbackDue(8099),'Failed send must preserve cadence');
  Check(Pos('Video receiver feedback was not sent: fixture send failure',P.Logs)>0,'Send failure log');
 finally C.Free;end;
 C:=TSessionVideoReceiverControl.Create(100,@P.Request,@P.Send,@P.Log);
 try
  P.FailSend:=False;Frames:=Default(TLatestVideoFrameStatistics);
  Decoder:=Default(TAsyncVideoDecoderStatistics);
  C.Observe(100,Frames,Decoder);C.Observe(6099,Frames,Decoder);Check(P.Requests=0,'Early watchdog');
  C.Observe(6100,Frames,Decoder);Check(P.Requests=1,'Watchdog not triggered');
  C.Observe(16100,Frames,Decoder);C.Observe(26100,Frames,Decoder);C.Observe(36100,Frames,Decoder);
  Check((P.Requests=3) and (C.Statistics.AutomaticRequestsIssued=3),'Bounded watchdog');
  Decoder.KeyFrameRequests:=1;Decoder.PacketsDroppedOnOverflow:=10;
  C.Observe(36200,Frames,Decoder);C.Observe(36300,Frames,Decoder);Check(P.Requests=4,'Duplicate decoder recovery');
  P.FailRequest:=True;Decoder.KeyFrameRequests:=2;Decoder.PacketsDroppedOnBackendRecovery:=1;
  C.Observe(36400,Frames,Decoder);Check(P.Requests=5,'Backend recovery after overflow');
  Check(Pos('Decoder recovery key-frame request failed: fixture request failure',P.Logs)>0,'Recovery error log');
  P.FailRequest:=False;Frames.FramesReceived:=1;Frames.LastFrameTimestampMilliseconds:=123;
  C.Observe(36500,Frames,Decoder);Activity:=Default(TVideoSenderActivity);Activity.Idle:=True;Activity.LastFrameTimestampMilliseconds:=123;
  C.NoteSenderActivity(Activity,42000);C.Observe(42100,Frames,Decoder);
  Check(C.Statistics.HealthyIdle and (P.Requests=5),'Fresh idle watermark triggered recovery');
  C.Observe(48200,Frames,Decoder);Check(P.Requests=6,'Expired idle must permit bounded recovery');
  P.FailRequest:=True;C.Observe(58200,Frames,Decoder);
  Check(Pos('Automatic video recovery request failed: fixture request failure',P.Logs)>0,'Watchdog error log');
 finally C.Free;end;
 { Cold Metal target: pre-visible replacements must not poison the next
   interval. Genuine decoder loss after the one deferred sample still paces. }
 C:=TSessionVideoReceiverControl.Create(100,@P.Request,@P.Send,@P.Log);
 try
  Frames:=Default(TLatestVideoFrameStatistics);Presenter:=Default(TVideoPresentationFeedback);
  Presenter.Active:=True;Frames.FramesReceived:=40;Presenter.FramesPresented:=1;
  Presenter.FramesReplaced:=33;Presenter.LastQueueAgeMilliseconds:=50;
  Count:=P.Sends;C.TargetRecreated;
  C.SendSample(1100,Frames,Presenter,9,0,0);
  Check(P.Sends=Count,'Cold target emitted pre-visible pressure');
  Frames.FramesReceived:=80;Presenter.FramesPresented:=40;Presenter.FramesReplaced:=34;
  Presenter.LastQueueAgeMilliseconds:=20;
  C.SendSample(2100,Frames,Presenter,5,0,0);
  Check((P.Sends=Count+1) and (P.Feedback.StaleFramesReplacedSinceLastReport=1) and
    (P.Feedback.DisplayedFramesPerSecondTenths=390) and
    (ReceiverFeedbackCongestionLevel(P.Feedback)=vclClear),'Cold target baselines leaked initial replacements');
  C.SendSample(3100,Frames,Presenter,0,12,0);
  Check((P.Sends=Count+2) and (ReceiverFeedbackCongestionLevel(P.Feedback)=vclSevere),
    'One-sample deferral hid subsequent real decoder stall');
 finally C.Free;end;
 C:=TSessionVideoReceiverControl.Create(0,@P.Request,@P.Send,@P.Log);
 try
  Check(C.Statistics.AutomaticRequestsIssued=0,'State leaked across sessions');
  Count:=P.Sends;C.Poll(1000,Default(TLatestVideoFrameStatistics),nil,Default(TVideoPresentationFeedback),0,False);
  Check((P.Sends=Count) and not C.FeedbackDue(1001),'Unnegotiated feedback or tight retry');
 finally C.Free;P.Free;end;
 WriteLn('PASS shared video receiver: Windows feedback/rates, CPU, queues/loss, presenter rebind, saturation, rollback, cadence, errors, watchdog, decoder recovery, idle watermark and reconnect');
end.
