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
 Sink,Changes:ICaptureFrameSink;Feedback:TVideoReceiverFeedback;I:Integer;Bitrate:Cardinal;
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
   State.EncoderPacingState.IntervalMilliseconds:=250;
   State.BitratePressureState.ConsecutiveSamples:=2;
   State.HealthySamples:=6;
   Parts.Changes.SetEncoderFrameIntervalMilliseconds(250);
   Bitrate:=Parts.Rate.Statistics.CurrentBitrateBitsPerSecond;
   ResetVideoSenderAfterCaptureRestart(State,Parts,9000);
   Check((State.TransitionPacingUntil=14000) and
     (State.EncoderPacingState.IntervalMilliseconds=0) and
     (State.BitratePressureState.ConsecutiveSamples=0) and
     (State.HealthySamples=0),'Restart retained stale local adaptation');
   Check(not State.RemoteVideoFeedbackAvailable and
     (State.RemoteVideoFeedbackReceivedTick=0),'Restart reused old receiver feedback');
   Check((Parts.Rate.Statistics.CurrentBitrateBitsPerSecond=Bitrate) and
     (Parts.Rate.Statistics.Reductions=0),'Restart changed validated bitrate');
   Check(Parts.Changes.Statistics.EncoderFrameIntervalMilliseconds=0,
     'Restart retained previous geometry encoder floor');
   Feedback.CpuPercentTenths:=950;
   ApplyVideoSenderFeedback(State,Parts,Feedback,9100,9100);
   Check(Parts.Changes.Statistics.ExternalCongestionLevel=vclSevere,
     'Restart suppressed fresh real receiver pressure');
   WriteLn('PASS shared adaptation wiring: receiver-only external pacing, CPU separated from bitrate, startup freshness and recovery');
  finally Parts.Rate.Free;Changes:=nil;Sink:=nil;end;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
