program MacSoftwareCodecBenchmarks;
{$mode objfpc}{$H+}{$interfaces com}
{ Synthetic moving desktop; no capture, input, credentials or user files.
  Capacity measurement, not a network/session FPS guarantee. }
uses cthreads,SysUtils,LetsAssistCaptureIntf,LetsAssistVideoEncoderIntf,LetsAssistFFmpegH264Encoder;
type TSink=class(TInterfacedObject,IEncodedVideoPacketSink)
 Bytes:QWord;Count,Keys:Integer;
 procedure ConsumePacket(const Packet:TEncodedVideoPacket);
end;
procedure TSink.ConsumePacket(const Packet:TEncodedVideoPacket);
begin Inc(Bytes,Length(Packet.Data));Inc(Count);if vpfKeyFrame in Packet.Flags then Inc(Keys);end;
procedure Run(const LibraryPath:string;Codec:TVideoCodec;W,H,Rate,N:Cardinal);
var Encoder:IVideoEncoder;Sink:TSink;Packets:IEncodedVideoPacketSink;
 Configuration:TVideoEncoderConfiguration;Frame:TCaptureFrame;
 I,X,Y,P,Left:Cardinal;Value:Byte;Started,Elapsed,Cost,Total,Peak,First:QWord;
begin
 Encoder:=TFFmpegH264Encoder.Create(LibraryPath,nil,False,Codec,True);
 Sink:=TSink.Create;Packets:=Sink;
 Configuration:=DefaultH264EncoderConfiguration(W,H,30,Rate);Configuration.Codec:=Codec;
 Encoder.Configure(Configuration);Frame:=Default(TCaptureFrame);
 Frame.Width:=W;Frame.Height:=H;Frame.Stride:=W*4;SetLength(Frame.Pixels,QWord(W)*H*4);
 Total:=0;Peak:=0;First:=0;Started:=GetTickCount64;
 for I:=0 to N-1 do begin
  Left:=(W div 8)+(I*19) mod (W div 3);
  for Y:=0 to H-1 do for X:=0 to W-1 do begin
   Value:=30+((X*110 div W+Y*60 div H) mod 180);
   if (X>=Left) and (X<Left+W div 2) and (Y>H div 5) and (Y<H*4 div 5) then begin
    Value:=45;if (Y mod 28<10) and ((X-Left) mod 13<4) then Value:=220;
   end;
   P:=(Y*W+X)*4;Frame.Pixels[P]:=Value;Frame.Pixels[P+1]:=Value;Frame.Pixels[P+2]:=Value;Frame.Pixels[P+3]:=255;
  end;
  Frame.TimestampMilliseconds:=1000+I*33;Cost:=GetTickCount64;
  Encoder.EncodeFrame(Frame,Packets);Cost:=GetTickCount64-Cost;
  if I=0 then First:=Cost;Inc(Total,Cost);if Cost>Peak then Peak:=Cost;
  if Sink.Count<>Integer(I+1) then raise Exception.Create('Software encoder buffered/dropped frame');
 end;
 Encoder.Drain(Packets);Elapsed:=GetTickCount64-Started;
 if Sink.Keys=0 then raise Exception.Create('No initial IDR');
 WriteLn(Ord(Codec),',',W,',',H,',',Rate,',',N,',',First,',',Total/N:0:2,',',Peak,',',N*1000/(Total+1):0:2,',',(Total-First)/(N-1):0:2,',',(N-1)*1000/(Total-First+1):0:2,',',N*1000/(Elapsed+1):0:2,',',Sink.Bytes*8*1000/(Elapsed+1):0:0,',',Sink.Bytes*8*30/N:0:0);
 Packets:=nil;Encoder:=nil;ClearCaptureFrame(Frame);
end;
var Codec:TVideoCodec;Size,R:Integer;N:Cardinal;
const Widths:array[0..1]of Cardinal=(1280,2560);Heights:array[0..1]of Cardinal=(720,1440);
 Rates:array[0..1]of Cardinal=(2000000,6000000);
begin
 try
  N:=StrToIntDef(ParamStr(2),30);if (N<2) or (N>300) then raise Exception.Create('Frame count must be 2..300');
  WriteLn('codec,width,height,target_bps,frames,first_ms,encode_avg_ms,encode_max_ms,codec_capacity_fps,steady_encode_avg_ms,steady_codec_capacity_fps,total_capacity_fps,wall_bps,stream_bps_at_30fps');
  for Codec:=vcH264 to vcHevc do for Size:=0 to 1 do for R:=0 to 1 do Run(ParamStr(1),Codec,Widths[Size],Heights[Size],Rates[R],N);
 except on E:Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);Halt(1);end;end;
end.
