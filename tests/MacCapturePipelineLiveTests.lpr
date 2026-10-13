program MacCapturePipelineLiveTests;
{ Opt-in real ScreenCaptureKit test: temporary moving window + excluded session
  indicator, retained-surface pipeline, idle/resume and native encoder.
  No captured pixels are written to disk; logs contain counters only. }
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, Interfaces, Forms, Controls, ExtCtrls, Graphics, SysUtils,
 MacScreenCapture, MacSessionIndicator, LetsAssistCaptureIntf, LetsAssistCaptureWorker,
 LetsAssistVideoEncoderIntf, LetsAssistFFmpegH264Encoder,
 LetsAssistLatestFrameVideoEncoder, LetsAssistVideoEncodingPipeline;
type
 TPackets=class(TInterfacedObject,IEncodedVideoPacketSink,IVideoEncoderConfigurationSink)
  Count:LongInt;
  procedure ConsumePacket(const P:TEncodedVideoPacket);
  procedure SendConfiguration(const C:TVideoEncoderConfiguration);
 end;
 TProbe=class(TForm)
 public
  Timer:TTimer;Tick,LastPhase,ResumePackets:Integer;Started:QWord;
  procedure OnTick(Sender:TObject);
 end;
var Capture:IScreenCapture;Native:TMacCaptureAccess;Enc,Latest:IVideoEncoder;
 Pipeline:TAdaptiveVideoEncodingPipeline;Pipe,Changes:ICaptureFrameSink;
 Change:TDesktopChangeVideoFrameSink;Worker:TCaptureWorker;
 Packets:TPackets;PacketSink:IEncodedVideoPacketSink;Config:IVideoEncoderConfigurationSink;
 LatestObject:TLatestFrameVideoEncoder;Probe:TProbe;Runtime:string;Codec:TVideoCodec;Failed:Boolean;Indicator:TMacSessionIndicator;
procedure TPackets.ConsumePacket(const P:TEncodedVideoPacket);begin InterlockedIncrement(Count);end;
procedure TPackets.SendConfiguration(const C:TVideoEncoderConfiguration);begin end;
procedure TProbe.OnTick(Sender:TObject);
var Stats:TCaptureWorkerStatistics;Phase,PacketCount:Integer;
begin
 Inc(Tick);Phase:=(GetTickCount64-Started) div 2000;
 PacketCount:=InterlockedCompareExchange(Packets.Count,0,0);
 if Phase<>LastPhase then begin
  if Odd(LastPhase) then begin
   WriteLn('RESUME phase=',LastPhase,' packets=',PacketCount-ResumePackets);
   if PacketCount-ResumePackets<30 then Failed:=True;
  end;
  ResumePackets:=PacketCount;LastPhase:=Phase;
 end;
 if Odd(Phase) then begin Left:=600+(Tick mod 120)*2;
 if Odd(Tick) then Color:=clRed else Color:=clBlue; end;
 if GetTickCount64-Started>10000 then begin
  Timer.Enabled:=False;
  Stats:=Worker.Statistics;
  WriteLn('PIPELINE captured=',Stats.FramesCaptured,' unavailable=',Stats.FramesUnavailable,' packets=',Packets.Count,' ticks=',Tick,' state=',CaptureWorkerStateName(Stats.State),' error=',Stats.LastError);
  WriteLn('LATEST queued=',LatestObject.Statistics.FramesQueued,' encoded=',LatestObject.Statistics.FramesEncoded,' error=',LatestObject.Statistics.LastError,' submitted=',Pipeline.Statistics.FramesSubmitted);
  Failed:=Failed or (Stats.State=cwsFailed) or (Stats.LastError<>'') or
    (LatestObject.Statistics.LastError<>'') or (Packets.Count<80) or
    (Stats.FramesCaptured<80);
  Worker.StopAndWait;
  Application.Terminate;
 end;
end;
begin
 Runtime:=ParamStr(1);
 if Runtime='' then raise Exception.Create('Pass the tested bundle Frameworks directory');
 Codec:=vcH264;if ParamStr(2)='hevc' then Codec:=vcHevc;
 Application.Initialize;Probe:=TProbe.CreateNew(nil);
 Probe.SetBounds(600,300,240,180);Probe.BorderStyle:=bsNone;Probe.Show;
 Native:=TMacCaptureAccess.Create(Runtime+'/libletsassist_capture.dylib');
 if not Native.ScreenPermission(False) then Halt(2);
 Indicator:=TMacSessionIndicator.Create(Native);Indicator.Show(False); { Capture-only fixture: no remote-control grant. }
 Capture:=TMacScreenCapture.Create(Native,Native.CaptureDisplays[0].NativeId,60,False,Indicator.WindowId);
 Enc:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,Codec);
 LatestObject:=TLatestFrameVideoEncoder.Create(Enc);Latest:=LatestObject;
 Packets:=TPackets.Create;PacketSink:=Packets;Config:=Packets;
 Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Latest,Config,PacketSink,60,2000000,2560,1440,nil,Codec);
 Pipeline.AttachCaptureSizeControl(Capture);Pipe:=Pipeline;
 Change:=TDesktopChangeVideoFrameSink.Create(Pipe,0,60,10,1000);Changes:=Change;
 Worker:=TCaptureWorker.Create(Capture,Changes,60);Worker.StartCapture;
 Probe.Started:=GetTickCount64;Probe.Timer:=TTimer.Create(Probe);Probe.Timer.Interval:=17;Probe.Timer.OnTimer:=@Probe.OnTick;
 Application.Run;
 Worker.Free;Changes:=nil;Pipe:=nil;Latest:=nil;Enc:=nil;Capture:=nil;Indicator.Free;Native.Free;Probe.Free;
 if Failed then Halt(1);
 WriteLn('PASS live capture pipeline: excluded indicator, idle/resume, retained surfaces and output progress');
end.
