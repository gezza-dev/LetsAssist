program CodecFallbackChainTests;
{$mode objfpc}{$H+}{$interfaces com}
uses {$IFDEF UNIX}cthreads,{$ENDIF}SysUtils,LetsAssistCaptureWorker,LetsAssistCaptureIntf,LetsAssistVideoEncoderIntf,
 LetsAssistFallbackVideoEncoder,LetsAssistVideoEncodingPipeline,LetsAssistLatestFrameVideoEncoder;
type
 TEncoder=class(TInterfacedObject,IVideoEncoder,IVideoEncoderOutputPump)
  Codec:TVideoCodec;Name:string;FailConfigure,FailPump:Boolean;FailAfter,Calls,Configurations:Integer;
  Configured:Boolean;
  function EncoderName:string;
  procedure Configure(const C:TVideoEncoderConfiguration);
  procedure EncodeFrame(const F:TCaptureFrame;const S:IEncodedVideoPacketSink);
  function PumpOutput(const S:IEncodedVideoPacketSink):Boolean;
  procedure Drain(const S:IEncodedVideoPacketSink);
  procedure Reset;
  function IsConfigured:Boolean;
 end;
 TWire=class(TInterfacedObject,IVideoEncoderConfigurationSink,IEncodedVideoPacketSink)
  Codec:TVideoCodec;Headers,Frames,H264,Hevc:Integer;
  procedure SendConfiguration(const C:TVideoEncoderConfiguration);
  procedure ConsumePacket(const P:TEncodedVideoPacket);
 end;
procedure Check(B:Boolean;const M:string);begin if not B then raise Exception.Create(M);end;
function TEncoder.EncoderName:string;begin Result:=Name;end;
procedure TEncoder.Configure(const C:TVideoEncoderConfiguration);
begin Inc(Configurations);if FailConfigure then raise EVideoEncoder.Create('configure failure');
 Check(C.Codec=Codec,'Wrong codec submitted to native adapter');Configured:=True;end;
procedure TEncoder.EncodeFrame(const F:TCaptureFrame;const S:IEncodedVideoPacketSink);
var P:TEncodedVideoPacket;
begin
 Inc(Calls);if (FailAfter>0) and (Calls>=FailAfter) then raise EVideoEncoder.Create('encode failure');
 P:=Default(TEncodedVideoPacket);P.Codec:=Codec;P.Flags:=[vpfKeyFrame];P.TimestampMilliseconds:=F.TimestampMilliseconds;
 SetLength(P.Data,4);P.Data[3]:=1;S.ConsumePacket(P);
end;
function TEncoder.PumpOutput(const S:IEncodedVideoPacketSink):Boolean;
begin Result:=False;if FailPump then begin FailPump:=False;raise EVideoEncoder.Create('output failure');end;end;
procedure TEncoder.Drain(const S:IEncodedVideoPacketSink);begin end;
procedure TEncoder.Reset;begin Configured:=False;end;
function TEncoder.IsConfigured:Boolean;begin Result:=Configured;end;
procedure TWire.SendConfiguration(const C:TVideoEncoderConfiguration);begin Codec:=C.Codec;Inc(Headers);end;
procedure TWire.ConsumePacket(const P:TEncodedVideoPacket);
begin Check((Headers>0) and (P.Codec=Codec),'New codec packets arrived before configuration');
 Check(vpfKeyFrame in P.Flags,'Replacement did not start at keyframe');Inc(Frames);
 if Codec=vcH264 then Inc(H264) else Inc(Hevc);end;
procedure Scenario(Index:Integer);
var HE,H,S:TEncoder;HER,HR,SR,Raw,E:IVideoEncoder;Guard:TFallbackVideoEncoder;
 Wire:TWire;Packets:IEncodedVideoPacketSink;Config:IVideoEncoderConfigurationSink;
 Pipe:TAdaptiveVideoEncodingPipeline;Capture:ICaptureFrameSink;Frame:TCaptureFrame;
 Latest:TLatestFrameVideoEncoder;Pump:IVideoEncoderOutputPump;I,Before:Integer;Failed:Boolean;
begin
 HE:=TEncoder.Create;HE.Codec:=vcHevc;HE.Name:='hevc hardware';HER:=HE;
 H:=TEncoder.Create;H.Codec:=vcH264;H.Name:='h264 hardware';HR:=H;
 S:=TEncoder.Create;S.Codec:=vcH264;S.Name:='libx264 software';SR:=S;
 case Index of
  0,4:begin HE.FailAfter:=2;H.FailAfter:=2;end;
  1:begin HE.FailConfigure:=True;H.FailConfigure:=True;end;
  2:begin HE.FailAfter:=1;HR:=nil;end;
  3:HE.FailAfter:=1;
  5:HE.FailPump:=True;
  6:begin HE.FailAfter:=1;H.FailAfter:=1;S.FailAfter:=1;end;
 end;
 Raw:=BuildCodecFallbackChain(HER,HR,SR,Index<>3,Guard);E:=Raw;
 if Index=4 then begin Latest:=TLatestFrameVideoEncoder.Create(Raw);E:=Latest;end;
 Wire:=TWire.Create;Packets:=Wire;Config:=Wire;
 Pipe:=TAdaptiveVideoEncodingPipeline.Create(E,Config,Packets,30,6000000,640,480,nil,vcHevc);Capture:=Pipe;
 Frame:=Default(TCaptureFrame);Frame.Width:=320;Frame.Height:=240;Frame.Stride:=1280;
 SetLength(Frame.Pixels,Frame.Stride*Frame.Height);Failed:=False;
 try
  try
   for I:=1 to 16 do begin
    Frame.TimestampMilliseconds:=GetTickCount64+I;Pipe.ConsumeFrame(Frame);
    if (Index=5) and Supports(Raw,IVideoEncoderOutputPump,Pump) then Pump.PumpOutput(Pipe);
    if Index=4 then Sleep(15);
   end;
  except on X:EVideoEncoder do Failed:=True;end;
  if Index in [3,6] then begin Check(Failed,'Legacy stream/software failure was hidden');Exit;end;
  Check(not Failed,'Shared fallback failed');Check(Wire.H264>0,'No H.264 fallback pictures');
  if Index in [0,1,2,4] then begin
   Check(Pos('libx264',Raw.EncoderName)>0,'Hardware chain did not reach x264');
   Check((Index in [1,2]) or (Wire.Hevc>0),'Initial HEVC output missing');
   if Index in [0,4] then Check(H.Calls>=2,'H.264 hardware stage skipped');
  end;
  if Index=5 then Check(Pos('h264 hardware',Raw.EncoderName)>0,'Output failure skipped H.264 hardware');
  Before:=HE.Configurations;
  Frame.Width:=640;Frame.Height:=480;Frame.Stride:=2560;SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
  Frame.TimestampMilliseconds:=GetTickCount64+100;Pipe.ConsumeFrame(Frame);if Index=4 then Sleep(30);
  Check(HE.Configurations=Before,'Resize retried failed HEVC hardware');
  if Index in [0,1,2,4] then Check(Pos('libx264',Raw.EncoderName)>0,'Resize lost sticky x264 fallback');
  Check(Wire.Headers>=2,'Missing ordered replacement configuration');
 finally
  if not Failed then Pipe.Finish else try Pipe.Finish;except end;Capture:=nil;Packets:=nil;Config:=nil;Pump:=nil;E:=nil;Raw:=nil;HER:=nil;HR:=nil;SR:=nil;
 end;
end;
var I:Integer;
begin
 try for I:=0 to 6 do Scenario(I);
 WriteLn('PASS shared HEVC hardware -> H.264 hardware -> x264: startup/late/output failures, missing stage, ordered codec configuration/keyframe, async worker, resize, legacy rejection and fatal software errors');
 except on E:Exception do begin WriteLn(E.ClassName,': ',E.Message);Halt(1);end;end;
end.
