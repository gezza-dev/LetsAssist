program VideoSenderAdaptationTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, LetsAssistCaptureIntf, LetsAssistCaptureWorker,
 LetsAssistProtocol, LetsAssistVideoEncodingPipeline, LetsAssistVideoSenderAdaptation;
type
 TNullSink=class(TInterfacedObject,ICaptureFrameSink)
  procedure ConsumeFrame(const Frame:TCaptureFrame);
 end;
procedure TNullSink.ConsumeFrame(const Frame:TCaptureFrame);begin end;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
var Parts:TVideoSenderParts;State:TVideoSenderAdaptationState;
 Sink,Changes:ICaptureFrameSink;Feedback:TVideoReceiverFeedback;I:Integer;
begin
 try
  Parts:=Default(TVideoSenderParts);State:=Default(TVideoSenderAdaptationState);
  Sink:=TNullSink.Create;
  Parts.Changes:=TDesktopChangeVideoFrameSink.Create(Sink,0,30,5);
  Changes:=Parts.Changes;
  Parts.Rate:=TVideoBitrateAdaptationController.Create(6000000,1500000,20000,True);
  try
   // Local encoder pressure must never masquerade as receiver starvation.
   State.LastSenderCongestionLevel:=vclSevere;
   Feedback:=Default(TVideoReceiverFeedback);
   Feedback.DecodedFramesPerSecondTenths:=300;Feedback.DisplayedFramesPerSecondTenths:=300;
   ApplyVideoSenderFeedback(State,Parts,Feedback,1000,1000);
   Check(Parts.Changes.Statistics.ExternalCongestionLevel=vclClear,'Local encoder pressure entered receiver-only pacing');
   Check(not Parts.Changes.Statistics.ReceiverStarvedPacingActive,'Healthy receiver classified as starved by sender');
   State.LastSenderCongestionLevel:=vclClear;
   Feedback.CpuPercentTenths:=950;
   ApplyVideoSenderFeedback(State,Parts,Feedback,2000,2000);
   Check(State.LastReceiverCongestionLevel=vclSevere,'Receiver CPU did not enter pacing');
   Check(Parts.Rate.Statistics.Reductions=0,'Receiver CPU directly reduced network bitrate');
   Feedback.CpuPercentTenths:=0;
   for I:=3 to 8 do ApplyVideoSenderFeedback(State,Parts,Feedback,I*1000,I*1000);
   Check(Parts.Rate.StartupReceiverReady(8000),'Fresh distinct healthy feedback not available to startup');
   Check(not Parts.Rate.StartupReceiverReady(20000),'Expired feedback still permits startup increases');
   Check(State.RemoteVideoFeedbackAvailable and (State.RemoteVideoFeedbackReceivedTick=8000),'Feedback freshness not retained');
   Check(Parts.Changes.Statistics.ExternalCongestionLevel=vclClear,'Recovered receiver remained under external pressure');
   WriteLn('PASS shared adaptation wiring: receiver-only external pacing, CPU separated from bitrate, startup freshness and recovery');
  finally Parts.Rate.Free;Changes:=nil;Sink:=nil;end;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
