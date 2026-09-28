program MacVideoQualityNativeTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads, SysUtils, Math, LetsAssistCaptureIntf, LetsAssistCaptureWorker, LetsAssistVideoEncoderIntf,
  LetsAssistFFmpegH264Encoder, MacVideoDecoder, LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncodingPipeline, LetsAssistScreenSender;
type
  TProbe=class(TInterfacedObject,IEncodedVideoPacketSink,IDecodedVideoFrameSink,IVideoEncoderConfigurationSink)
    Decoder:IVideoDecoder;
    Config:TVideoEncoderConfiguration;
    Frames,Keys:Integer;
    function Pending:QWord;
    procedure SendConfiguration(const Value:TVideoEncoderConfiguration);
    procedure ConsumePacket(const Packet:TEncodedVideoPacket);
    procedure ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
  end;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
function TProbe.Pending:QWord;
begin Result:=0;end;
procedure TProbe.SendConfiguration(const Value:TVideoEncoderConfiguration);
begin Config:=Value;Decoder.Configure(Value);end;
procedure TProbe.ConsumePacket(const Packet:TEncodedVideoPacket);
begin
  if vpfKeyFrame in Packet.Flags then Inc(Keys);
  Decoder.DecodePacket(Packet,Self);
end;
procedure TProbe.ConsumeDecodedFrame(const Frame:TDecodedVideoFrame);
var I:SizeInt;
begin
  Check((Frame.Width=Config.Width) and (Frame.Height=Config.Height),'Decoded dimensions');
  I:=(Frame.Height div 2)*Frame.Stride+(Frame.Width div 2)*4;
  Check(Abs(Integer(Frame.Pixels[I])-128)<=6,'Neutral gray level after reconfiguration');
  Check(Abs(Integer(Frame.Pixels[I])-Integer(Frame.Pixels[I+2]))<=2,'Neutral gray chroma after reconfiguration');
  Inc(Frames);
end;
procedure Test(Codec:TVideoCodec;Portrait:Boolean);
const Profiles:array[0..3] of TVideoQualityProfile=(vqpQuality,vqpDataSaver,vqpBalanced,vqpQuality);
var Encoder:IVideoEncoder;Pump:IVideoEncoderOutputPump;Probe:TProbe;
    Packets:IEncodedVideoPacketSink;ConfigSink:IVideoEncoderConfigurationSink;
    Pipeline:TAdaptiveVideoEncodingPipeline;Pressure:TBackpressureVideoFrameSink;
    Changes:TDesktopChangeVideoFrameSink;PipelineRef,PressureRef,ChangesRef:ICaptureFrameSink;
    Rate:TVideoBitrateAdaptationController;Resolution:TVideoResolutionAdaptationController;
    Frame:TCaptureFrame;Profile:TVideoProfileConfiguration;I,N,Before,BeforeKeys:Integer;Deadline:QWord;
begin
  Encoder:=TFFmpegH264Encoder.Create(ParamStr(1),nil,False,Codec);
  Check(Supports(Encoder,IVideoEncoderOutputPump,Pump),'Native output pump');
  Probe:=TProbe.Create;Packets:=Probe;ConfigSink:=Probe;
  Probe.Decoder:=TMacVideoDecoder.Create(ParamStr(1),False);
  Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,ConfigSink,Packets,24,8000000,2560,1440,nil,Codec);
  PipelineRef:=Pipeline;
  Pressure:=TBackpressureVideoFrameSink.Create(PipelineRef,@Probe.Pending,512*1024);PressureRef:=Pressure;
  Changes:=TDesktopChangeVideoFrameSink.Create(PressureRef,0);ChangesRef:=Changes;
  Rate:=TVideoBitrateAdaptationController.Create(8000000,2000000);
  Resolution:=nil;Frame:=Default(TCaptureFrame);
  try
    Frame.Width:=2560;Frame.Height:=1440;
    if Portrait then begin Frame.Width:=1200;Frame.Height:=1920;end;
    Frame.PixelFormat:=cpfBgra32;Frame.Stride:=Frame.Width*4;
    SetLength(Frame.Pixels,Frame.Stride*Frame.Height);FillChar(Frame.Pixels[0],Length(Frame.Pixels),128);
    for N:=0 to Frame.Width*Frame.Height-1 do Frame.Pixels[N*4+3]:=255;
    for I:=0 to High(Profiles) do begin
      Profile:=VideoQualityProfileConfiguration(Profiles[I]);
      ApplyScreenVideoProfile(Profiles[I],Pipeline,Rate,Changes,Pressure,Resolution);
      Before:=Probe.Frames;BeforeKeys:=Probe.Keys;Frame.TimestampMilliseconds:=1000+QWord(I)*1000;
      Pipeline.ConsumeFrame(Frame);
      Deadline:=GetTickCount64+5000;
      repeat Pump.PumpOutput(Packets);Sleep(5);until (Probe.Frames>Before) or (GetTickCount64>=Deadline);
      Check(Probe.Frames>Before,'Native decoder did not receive reconfigured frame');
      Check(Probe.Keys>BeforeKeys,'Profile change must start with a keyframe');
      Check((Probe.Config.Width<=Profile.MaxWidth) and (Probe.Config.Height<=Profile.MaxHeight),'Profile dimension ceiling');
      Check(Abs(Probe.Config.Width*Double(Frame.Height)/Frame.Width-Probe.Config.Height)<=2,'Portrait/landscape aspect ratio');
      Check(Probe.Config.FramesPerSecondNumerator=Profile.FramesPerSecond,'Profile FPS');
      Check(Probe.Config.TargetBitrateBitsPerSecond<=Profile.TargetBitrateBitsPerSecond,'Profile bitrate ceiling');
      if I>=2 then Check(Probe.Config.TargetBitrateBitsPerSecond=2000000,'Quality increase must preserve congestion bitrate');
    end;
    Pipeline.Finish;
    WriteLn('PASS native codec ',Ord(Codec),' portrait=',Portrait,' Quality/Data saver/Balanced/Quality reconfigure and decode');
  finally
    ClearCaptureFrame(Frame);Resolution.Free;Rate.Free;
    ChangesRef:=nil;PressureRef:=nil;PipelineRef:=nil;
    ConfigSink:=nil;Packets:=nil;Pump:=nil;Encoder:=nil;
  end;
end;
var Codec:TVideoCodec;
begin
  try for Codec:=Low(TVideoCodec) to High(TVideoCodec) do begin Test(Codec,False);Test(Codec,True);end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
