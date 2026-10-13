program MacVideoFallbackTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads,Classes,SysUtils,Dynlibs,LetsAssistFallbackVideoEncoder,MacCaptureSurface,LetsAssistCaptureIntf,LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf,LetsAssistVideoDecoderIntf,LetsAssistFFmpegH264Encoder,
  LetsAssistVideoEncodingPipeline,LetsAssistVideoProtocol,LetsAssistVideoSessionPipeline,
  MacVideoDecoder,LetsAssistLatestVideoFrame,LetsAssistAsyncVideoDecoder,LetsAssistLatestFrameVideoEncoder;
type
  TPackets=class(TInterfacedObject,IEncodedVideoPacketSink)
    Last:TEncodedVideoPacket;
    Count:Integer;
    Reject:Boolean;
    procedure ConsumePacket(const Packet:TEncodedVideoPacket);
  end;
  TWire=class(TInterfacedObject,IVideoWireSink)
    Parser:TVideoStreamParser;
    Decoder:IVideoDecoder;
    Frames:IDecodedVideoFrameSink;
    Headers,Keys:Integer;
    First:Boolean;
    procedure ConsumeVideoWireData(const Data:TBytes);
  end;
var
  Lib,CaptureLib,FixtureLib:TLibHandle;
  Fault:procedure(Mode,AfterCalls:LongInt);cdecl;
  FaultCount:function:LongInt;cdecl;
  CreateSurface:function(W,H,Seed:Cardinal):Pointer;cdecl;
  ReleaseSurface:procedure(Buffer:Pointer);cdecl;
  BgraSurface:function(Buffer,Pixels:Pointer;Bytes:QWord;Stride:Cardinal;Error:PAnsiChar;Capacity:Cardinal):LongInt;cdecl;
  Runtime:string;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure TPackets.ConsumePacket(const Packet:TEncodedVideoPacket);
begin
  if Reject then raise Exception.Create('sink failure');
  Last:=Packet;Last.Data:=Copy(Packet.Data);Inc(Count);
end;
procedure ParameterSets(const Message:TVideoWireMessage);
var I,N,K:Integer;Found:set of Byte;
begin
 Found:=[];I:=0;
 while I+4<Length(Message.Payload) do begin
  N:=0;
  if (Message.Payload[I]=0) and (Message.Payload[I+1]=0) then begin
   if Message.Payload[I+2]=1 then N:=3
   else if (Message.Payload[I+2]=0) and (Message.Payload[I+3]=1) then N:=4;
  end;
  if N>0 then begin
   if Message.Codec=vcH264 then K:=Message.Payload[I+N] and 31
   else K:=(Message.Payload[I+N] shr 1) and 63;
   Include(Found,K);Inc(I,N);
  end else Inc(I);
 end;
 if Message.Codec=vcH264 then Check((7 in Found) and (8 in Found) and (5 in Found),'software H.264 missing SPS/PPS/IDR')
 else Check((32 in Found) and (33 in Found) and (34 in Found) and
  ((19 in Found) or (20 in Found)),'software HEVC missing VPS/SPS/PPS/IDR');
end;
procedure TWire.ConsumeVideoWireData(const Data:TBytes);
var Message:TVideoWireMessage;Packet:TEncodedVideoPacket;Configuration:TVideoEncoderConfiguration;
begin
 Parser.Append(Data);
 while Parser.TryRead(Message) do try
  if Message.MessageType=vwmtConfiguration then begin
   Configuration:=DecodeVideoConfiguration(Message);
   Configuration.Codec:=Message.Codec;Decoder.Configure(Configuration);Inc(Headers);First:=True;
  end else if Message.MessageType=vwmtFrame then begin
   if First then begin
    Check(vwfKeyFrame in Message.Flags,'software recovery emitted delta before IDR');
    ParameterSets(Message);Inc(Keys);First:=False;
   end;
   Packet:=Default(TEncodedVideoPacket);Packet.Codec:=Message.Codec;Packet.Data:=Message.Payload;
   Packet.TimestampMilliseconds:=Message.TimestampMilliseconds;
   if vwfKeyFrame in Message.Flags then Include(Packet.Flags,vpfKeyFrame);
   Decoder.DecodePacket(Packet,Frames);
  end;
 finally ClearVideoWireMessage(Message);end;
end;
function FrameAt(W,H:Cardinal;Timestamp:QWord):TCaptureFrame;
var Buffer:Pointer;
begin
 Result:=Default(TCaptureFrame);Result.Width:=W;Result.Height:=H;Result.Stride:=W*4;
 Result.TimestampMilliseconds:=Timestamp;Buffer:=CreateSurface(W,H,1);
 Check(Buffer<>nil,'synthetic surface');
 Result.Surface:=TMacCaptureSurface.Create(Buffer,W,H,ReleaseSurface,BgraSurface);
end;
procedure EmitFrame(const Encoder:IVideoEncoder;const Frame:TCaptureFrame;
  Packets:TPackets;const Sink:IEncodedVideoPacketSink);
var Pump:IVideoEncoderOutputPump;Before:Integer;Deadline:QWord;
begin
 Before:=Packets.Count;Encoder.EncodeFrame(Frame,Sink);
 Supports(Encoder,IVideoEncoderOutputPump,Pump);
 Deadline:=GetTickCount64+3000;
 while (Packets.Count=Before) and (GetTickCount64<Deadline) do begin
   if Assigned(Pump) then Pump.PumpOutput(Sink);
   Sleep(2);
 end;
 Check(Packets.Count>Before,'Encoder did not provide fixture packet');
end;
function RecoveryEncoder(Codec:TVideoCodec):IVideoEncoder;
var HE,H,S:IVideoEncoder;Guard:TFallbackVideoEncoder;
begin
 if Codec=vcHevc then HE:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,vcHevc);
 H:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,vcH264);
 S:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,vcH264,True);
 Result:=BuildCodecFallbackChain(HE,H,S,True,Guard);
end;
procedure EncoderRecovery(Codec:TVideoCodec;Mode:Integer;Late:Boolean);
var
 Encoder:IVideoEncoder;Pump:IVideoEncoderOutputPump;Recovery:IVideoEncoderRecoveryState;
 Wire:TWire;WireRef:IVideoWireSink;Framer:TVideoPacketFramer;
 Pipeline:TAdaptiveVideoEncodingPipeline;CaptureSink:ICaptureFrameSink;
 Output:IEncodedVideoPacketSink;ConfigSink:IVideoEncoderConfigurationSink;
 Latest:TLatestDecodedVideoFrame;FrameSink:IDecodedVideoFrameSink;
 Frame:TCaptureFrame;Deadline,Before:QWord;I,BeforeKeys:Integer;Injected:Boolean;Expected:string;
begin
 Fault(0,0);Encoder:=RecoveryEncoder(Codec);
 if (Codec=vcHevc) and (Mode<>9) then Expected:='h264_videotoolbox' else Expected:='libx264';
 Supports(Encoder,IVideoEncoderOutputPump,Pump);Supports(Encoder,IVideoEncoderRecoveryState,Recovery);
 Latest:=TLatestDecodedVideoFrame.Create;FrameSink:=Latest;
 Wire:=TWire.Create;WireRef:=Wire;Wire.Parser:=TVideoStreamParser.Create;
 Wire.Decoder:=TMacVideoDecoder.Create(Runtime+'/libletsassist_video.dylib',False);
 Wire.Frames:=FrameSink;Framer:=TVideoPacketFramer.Create(WireRef,True);ConfigSink:=Framer;Output:=Framer;
 Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,ConfigSink,Output,30,6000000,1920,1088,nil,Codec);
 CaptureSink:=Pipeline;Output:=Pipeline;
 try
  if not Late then Fault(Mode,0);
  Before:=0;Deadline:=GetTickCount64+10000;I:=0;Injected:=False;
  repeat
   Frame:=FrameAt(320,240,1000+I*40);
   Pipeline.ConsumeFrame(Frame);ClearCaptureFrame(Frame);
   Pump.PumpOutput(Output);
   if Late and not Injected and (Latest.Statistics.FramesReceived>0) then begin
    Check(Pos('videotoolbox',Encoder.EncoderName)>0,'hardware unavailable for late-error fixture');
    Fault(Mode,0);Injected:=True;Before:=Latest.Statistics.FramesReceived;
   end;
   Inc(I);Sleep(10);
  until ((Pos(Expected,Encoder.EncoderName)>0) and not Recovery.NeedsReconfiguration and
    (Wire.Headers>=2) and (Latest.Statistics.FramesReceived>Before)) or
    (GetTickCount64>Deadline);
  Check(Pos(Expected,Encoder.EncoderName)>0,'encoder did not reach the next codec stage');
  Check(FaultCount()=1,'encoder injected error did not run exactly once');
  Check(Wire.Headers>=2,'fallback encoder did not order new configuration');
  Check(Wire.Keys>=1,'software encoder never emitted first IDR');
  Check(Latest.Statistics.FramesReceived>Before,'software encoder did not decode');
  BeforeKeys:=Wire.Keys;Frame:=FrameAt(640,480,20000);Pipeline.ConsumeFrame(Frame);ClearCaptureFrame(Frame);
  Deadline:=GetTickCount64+3000;
  repeat Pump.PumpOutput(Output);if Wire.Keys>BeforeKeys then Break;Sleep(2);
  until GetTickCount64>=Deadline;
  Check(Pos(Expected,Encoder.EncoderName)>0,'resolution reset retried failed hardware');
  Check(Wire.Keys=BeforeKeys+1,'resize/fallback configuration lacks IDR');
  Pipeline.Finish;
  WriteLn('PASS encoder codec=',Ord(Codec),' failure=',Mode,' late=',Late,': config+IDR, decode, resize retains active fallback: ',Encoder.EncoderName);
 finally
  ClearCaptureFrame(Frame);Wire.Decoder:=nil;Wire.Frames:=nil;Wire.Parser.Free;
  Output:=nil;CaptureSink:=nil;ConfigSink:=nil;WireRef:=nil;FrameSink:=nil;
  Pump:=nil;Recovery:=nil;Encoder:=nil;
 end;
end;
procedure DecoderRecovery(Codec:TVideoCodec;Mode:Integer;Late:Boolean);
var Encoder:IVideoEncoder;Decoder:IVideoDecoder;Packets:TPackets;PacketSink:IEncodedVideoPacketSink;
 Latest:TLatestDecodedVideoFrame;FrameSink:IDecodedVideoFrameSink;
 Frame:TCaptureFrame;Config:TVideoEncoderConfiguration;Key:IVideoEncoderKeyFrameControl;
 Count:QWord;Recovered:Boolean;Pixels:TBytes;Stride:Cardinal;Decoded:TDecodedVideoFrame;I:Integer;Backend:IVideoDecoderBackendState;Info:TVideoDecoderBackendInfo;Fixture:TFileStream;
begin
 Fault(0,0);Packets:=TPackets.Create;PacketSink:=Packets;
 Encoder:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,Codec,Codec=vcH264);
 Decoder:=TMacVideoDecoder.Create(Runtime+'/libletsassist_video.dylib');
 Config:=DefaultH264EncoderConfiguration(320,240,30,6000000);Config.Codec:=Codec;
 Encoder.Configure(Config);
 Latest:=TLatestDecodedVideoFrame.Create;FrameSink:=Latest;
 try
  if not Late then Fault(Mode,0);
  Decoder.Configure(Config);
  Frame:=FrameAt(320,240,1000);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
  Check(Packets.Count>0,'software encoder buffered first frame');
  if (Codec=vcHevc) and (Mode=4) and not Late and (ParamStr(2)<>'') then begin
    Fixture:=TFileStream.Create(ParamStr(2),fmCreate);
    try Fixture.WriteBuffer(Packets.Last.Data[0],Length(Packets.Last.Data));finally Fixture.Free;end;
  end;
  Check(vpfKeyFrame in Packets.Last.Flags,'software startup missing keyframe');
  Decoder.DecodePacket(Packets.Last,FrameSink);
  if Late then begin
   Count:=Latest.Statistics.FramesReceived;Fault(Mode,0);
   Frame:=FrameAt(320,240,1040);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
   Check(not (vpfKeyFrame in Packets.Last.Flags),'late-error fixture needs dependent frame');
   Recovered:=False;
   try Decoder.DecodePacket(Packets.Last,FrameSink);
   except on E:EVideoDecoderRecoveryNeeded do Recovered:=True;end;
   Check(Recovered,'late decoder failure did not request shared keyframe recovery');
   Supports(Encoder,IVideoEncoderKeyFrameControl,Key);Key.RequestKeyFrame;
   Frame:=FrameAt(320,240,1080);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
   Decoder.DecodePacket(Packets.Last,FrameSink);
   Check(Latest.Statistics.FramesReceived>Count,'decoder did not recover at new IDR');
  end;
  Check(FaultCount()=1,'decoder injected failure did not run exactly once');
  Check(Decoder.DecoderName='FFmpeg software','decoder did not retain software');
  Check(Supports(Decoder,IVideoDecoderBackendState,Backend),'Decoder backend diagnostics');
  Info:=Backend.DecoderBackendInfo;
  Check(Info.Configured and (Info.Kind=vdbSoftware) and (Info.Codec=Codec),
    'Monitor must report actual software decoder after fallback');
  Check(Latest.TryTakeLatest(Decoded,Count),'no software frame');
  Decoded.Surface.Materialize(Pixels,Stride);
  Check((Length(Pixels)=320*240*4) and (Stride=320*4),'software BGRA dimensions');
  for I:=0 to 319 do Check((Abs(Pixels[I*4]-Pixels[I*4+1])<=2) and
    (Abs(Pixels[I*4+1]-Pixels[I*4+2])<=2),'software conversion changed neutral gray');
  ClearDecodedVideoFrame(Decoded);
  Decoder.Configure(Config);Check(Decoder.DecoderName='FFmpeg software','decoder config retried failed hardware');
  Fault(8,0);Frame:=FrameAt(320,240,1120);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
  Recovered:=False;
  try Decoder.DecodePacket(Packets.Last,FrameSink);
  except on E:EVideoDecoderRecoveryNeeded do raise Exception.Create('software decoder looped recovery');
    on E:EVideoDecoder do Recovered:=True;end;
  Check(Recovered,'software decoder error concealed');
  WriteLn('PASS decoder codec=',Ord(Codec),' failure=',Mode,' late=',Late,': first IDR retry / shared recovery, BGRA, fatal software error');
 finally ClearCaptureFrame(Frame);Key:=nil;FrameSink:=nil;Decoder:=nil;PacketSink:=nil;Encoder:=nil;end;
end;
procedure AsyncRecovery(Codec:TVideoCodec);
var Encoder:IVideoEncoder;Packets:TPackets;PacketSink:IEncodedVideoPacketSink;
 Native:IVideoDecoder;Decoder:IVideoDecoder;Async:TAsyncVideoDecoder;
 Latest:TLatestDecodedVideoFrame;Frames:IDecodedVideoFrameSink;
 Configuration:TVideoEncoderConfiguration;Frame:TCaptureFrame;Deadline:QWord;Key:IVideoEncoderKeyFrameControl;
begin
 Fault(0,0);Encoder:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,Codec,Codec=vcH264);
 Configuration:=DefaultH264EncoderConfiguration(320,240,30,6000000);Configuration.Codec:=Codec;
 Encoder.Configure(Configuration);Packets:=TPackets.Create;PacketSink:=Packets;
 Native:=TMacVideoDecoder.Create(Runtime+'/libletsassist_video.dylib');Async:=TAsyncVideoDecoder.Create(Native);Decoder:=Async;
 Latest:=TLatestDecodedVideoFrame.Create;Frames:=Latest;Async.Configure(Configuration);
 try
  Frame:=FrameAt(320,240,1000);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
  Async.DecodePacket(Packets.Last,Frames);Deadline:=GetTickCount64+5000;
  while (Latest.Statistics.FramesReceived=0) and (GetTickCount64<Deadline) do Sleep(10);
  Check(Latest.Statistics.FramesReceived>0,'async decoder initial frame');
  if Native.DecoderName='FFmpeg software' then begin WriteLn('SKIP async late hardware error codec=',Ord(Codec));Exit;end;
  Fault(5,0);Frame:=FrameAt(320,240,1040);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
  Async.DecodePacket(Packets.Last,Frames);Deadline:=GetTickCount64+5000;
  while not Async.AwaitingKeyFrame and (GetTickCount64<Deadline) do Sleep(10);
  Check(Async.AwaitingKeyFrame and (Async.Statistics.BackendRecoveryRequests=1),
    'native failure did not enter shared async recovery');
  Check(Async.Statistics.LastError='','async recovery became fatal');
  Supports(Encoder,IVideoEncoderKeyFrameControl,Key);Key.RequestKeyFrame;
  Frame:=FrameAt(320,240,1080);EmitFrame(Encoder,Frame,Packets,PacketSink);ClearCaptureFrame(Frame);
  Async.DecodePacket(Packets.Last,Frames);Deadline:=GetTickCount64+5000;
  while (Latest.Statistics.FramesReceived<2) and (GetTickCount64<Deadline) do Sleep(10);
  Check((Latest.Statistics.FramesReceived=2) and not Async.AwaitingKeyFrame,
    'shared async decoder did not resume exactly once at IDR');
  Deadline:=GetTickCount64+1000;
  while (Async.Statistics.DecoderBackend.Kind<>vdbSoftware) and (GetTickCount64<Deadline) do Sleep(2);
  Check(Async.Statistics.DecoderBackend.Kind=vdbSoftware,'Async monitor snapshot after fallback');
  Async.Reset;Check(not Async.Statistics.DecoderBackend.Configured,'Reset clears monitor decoder state');
  WriteLn('PASS async decoder codec=',Ord(Codec),': bounded backlog drop, shared keyframe request, resume on software IDR');
 finally
  ClearCaptureFrame(Frame);Key:=nil;Decoder:=nil;Native:=nil;Frames:=nil;PacketSink:=nil;Encoder:=nil;
 end;
end;
procedure AsyncEncoderRecovery(Codec:TVideoCodec);
var Native:IVideoEncoder;Encoder:IVideoEncoder;LatestEncoder:TLatestFrameVideoEncoder;
 Wire:TWire;WireRef:IVideoWireSink;Framer:TVideoPacketFramer;
 Config:IVideoEncoderConfigurationSink;Packets:IEncodedVideoPacketSink;
 Pipeline:TAdaptiveVideoEncodingPipeline;CaptureSink:ICaptureFrameSink;
 Latest:TLatestDecodedVideoFrame;Frames:IDecodedVideoFrameSink;
 Frame:TCaptureFrame;I:Integer;Deadline:QWord;
begin
 Fault(1,0);Native:=RecoveryEncoder(Codec);
 LatestEncoder:=TLatestFrameVideoEncoder.Create(Native);Encoder:=LatestEncoder;
 Latest:=TLatestDecodedVideoFrame.Create;Frames:=Latest;
 Wire:=TWire.Create;WireRef:=Wire;Wire.Parser:=TVideoStreamParser.Create;
 Wire.Decoder:=TMacVideoDecoder.Create(Runtime+'/libletsassist_video.dylib',False);Wire.Frames:=Frames;
 Framer:=TVideoPacketFramer.Create(WireRef,True);Config:=Framer;Packets:=Framer;
 Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,Config,Packets,30,6000000,1920,1088,nil,Codec);
 CaptureSink:=Pipeline;
 try
  I:=0;Deadline:=GetTickCount64+5000;
  repeat
   Frame:=FrameAt(320,240,1000+I*40);Pipeline.ConsumeFrame(Frame);ClearCaptureFrame(Frame);
   Inc(I);Sleep(20);
  until (Latest.Statistics.FramesReceived>0) or (GetTickCount64>Deadline);
  Pipeline.Finish;
  Check((Latest.Statistics.FramesReceived>0) and (FaultCount()=1),'async encoder fallback failed');
  Check(LatestEncoder.Statistics.LastError='','native failure escaped encoder recovery');
  Check(LatestEncoder.Statistics.InputCompletionKnown,'active backend input completion not exposed');
  Check((Wire.Headers>=2) and (Wire.Keys>=1),'async configuration/IDR missing');
  WriteLn('PASS async encoder codec=',Ord(Codec),': native owner, notifications, shared reopen, software input completion');
 finally
  ClearCaptureFrame(Frame);CaptureSink:=nil;Config:=nil;Packets:=nil;Encoder:=nil;Native:=nil;
  Wire.Parser.Free;Wire.Decoder:=nil;Wire.Frames:=nil;WireRef:=nil;Frames:=nil;
 end;
end;
procedure FatalErrors(Codec:TVideoCodec);
var Encoder:IVideoEncoder;Packets:TPackets;Sink:IEncodedVideoPacketSink;Frame:TCaptureFrame;
 Config:TVideoEncoderConfiguration;Failed:Boolean;
begin
 Encoder:=TFFmpegH264Encoder.Create(Runtime+'/libletsassist_video.dylib',nil,False,Codec,Codec=vcH264);
 Packets:=TPackets.Create;Sink:=Packets;Config:=DefaultH264EncoderConfiguration(320,240,30,6000000);
 Config.Codec:=Codec;Encoder.Configure(Config);Fault(7,0);Frame:=FrameAt(320,240,1000);
 Failed:=False;try Encoder.EncodeFrame(Frame,Sink);except on E:EVideoEncoder do Failed:=True;end;
 Check(Failed and (FaultCount()=1),'software encoder error concealed');
 ClearCaptureFrame(Frame);Encoder.Reset;Encoder.Configure(Config);Fault(0,0);
 Packets.Reject:=True;Frame:=FrameAt(320,240,2000);Failed:=False;
 try Encoder.EncodeFrame(Frame,Sink);except on E:Exception do Failed:=E.Message='sink failure';end;
 Check(Failed,'sink failure concealed');ClearCaptureFrame(Frame);
 Sink:=nil;Encoder:=nil;WriteLn('PASS fatal software encoder and sink errors codec=',Ord(Codec));
end;
var Codec:TVideoCodec;Mode:Integer;Detail:string;HasHardware:Boolean;
begin
 try
 Runtime:=ParamStr(1);Lib:=LoadLibrary(Runtime+'/libletsassist_video.dylib');
 CaptureLib:=LoadLibrary(Runtime+'/libletsassist_capture.dylib');FixtureLib:=LoadLibrary(Runtime+'/libsurface_fixture.dylib');
 Pointer(Fault):=GetProcedureAddress(Lib,'la_test_set_fault');Pointer(FaultCount):=GetProcedureAddress(Lib,'la_test_fault_count');
 Pointer(CreateSurface):=GetProcedureAddress(FixtureLib,'la_fixture_capture_surface');
 Pointer(ReleaseSurface):=GetProcedureAddress(CaptureLib,'la_capture_surface_release');
 Pointer(BgraSurface):=GetProcedureAddress(CaptureLib,'la_capture_surface_bgra');
 Check(Assigned(Fault) and Assigned(CreateSurface) and Assigned(BgraSurface),'fixture symbols');
 Check(TMacVideoDecoder.SoftwareEncoding(Runtime+'/libletsassist_video.dylib')=1,'software catalog');
 WriteLn('PASS x264-only software encoder catalog; HEVC CPU decoder retained');
 for Codec:=vcH264 to vcHevc do begin
  Fault(0,0);
  if Codec=vcH264 then HasHardware:=TMacVideoDecoder.HardwareH264Encoding(Runtime+'/libletsassist_video.dylib',Detail)
  else HasHardware:=TMacVideoDecoder.HardwareHevcEncoding(Runtime+'/libletsassist_video.dylib',Detail);
  EncoderRecovery(Codec,1,False);
  if HasHardware then begin
   for Mode:=2 to 3 do begin EncoderRecovery(Codec,Mode,False);EncoderRecovery(Codec,Mode,True);end;
   EncoderRecovery(Codec,9,False);
  end
  else WriteLn('SKIP hardware send/receive codec=',Ord(Codec),': ',Detail);
  if (Codec=vcH264) or HasHardware then for Mode:=4 to 6 do begin DecoderRecovery(Codec,Mode,False);if Mode>4 then DecoderRecovery(Codec,Mode,True);end;
  if (Codec=vcH264) or HasHardware then AsyncRecovery(Codec);
  AsyncEncoderRecovery(Codec);if Codec=vcH264 then FatalErrors(Codec);
 end;
 UnloadLibrary(FixtureLib);UnloadLibrary(CaptureLib);UnloadLibrary(Lib);
 except on E:Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);DumpExceptionBackTrace(StdErr);Halt(1);end;end;
end.
