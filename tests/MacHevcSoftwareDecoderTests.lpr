program MacHevcSoftwareDecoderTests;
{$mode objfpc}{$H+}{$interfaces com}
uses cthreads,Classes,SysUtils,LetsAssistVideoDecoderIntf,LetsAssistVideoEncoderIntf,
 MacVideoDecoder,LetsAssistLatestVideoFrame;
procedure Check(B:Boolean;const M:string);begin if not B then raise Exception.Create(M);end;
var Decoder:IVideoDecoder;Backend:IVideoDecoderBackendState;Latest:TLatestDecodedVideoFrame;
 Sink:IDecodedVideoFrameSink;File_:TFileStream;Packet:TEncodedVideoPacket;
 Config:TVideoEncoderConfiguration;Frame:TDecodedVideoFrame;Bytes:TBytes;Stride:Cardinal;Sequence:QWord;
begin
 try
  Decoder:=TMacVideoDecoder.Create(ParamStr(1),False);
  Config:=DefaultH264EncoderConfiguration(320,240,30,6000000);Config.Codec:=vcHevc;
  Decoder.Configure(Config);Latest:=TLatestDecodedVideoFrame.Create;Sink:=Latest;
  Packet:=Default(TEncodedVideoPacket);Packet.Codec:=vcHevc;Packet.Flags:=[vpfKeyFrame];Packet.TimestampMilliseconds:=1000;
  File_:=TFileStream.Create(ParamStr(2),fmOpenRead or fmShareDenyWrite);
  try Check((File_.Size>0) and (File_.Size<1024*1024),'Invalid synthetic HEVC fixture');
    SetLength(Packet.Data,File_.Size);File_.ReadBuffer(Packet.Data[0],Length(Packet.Data));
  finally File_.Free;end;
  Decoder.DecodePacket(Packet,Sink);
  Check(Latest.TryTakeLatest(Frame,Sequence),'Builtin software HEVC decoder produced no frame');
  try
    Check((Frame.Width=320) and (Frame.Height=240),'HEVC software dimensions');
    Frame.Surface.Materialize(Bytes,Stride);
    Check((Stride=1280) and (Length(Bytes)=307200),'HEVC software BGRA materialization');
  finally ClearDecodedVideoFrame(Frame);end;
  Check(Supports(Decoder,IVideoDecoderBackendState,Backend) and
    (Backend.DecoderBackendInfo.Kind=vdbSoftware),'HEVC did not use the CPU decoder');
  WriteLn('PASS FFmpeg native HEVC CPU decode, 320x240 synthetic hardware bitstream, BGRA output, no x265 encoder required');
  Backend:=nil;Sink:=nil;Decoder:=nil;
 except on E:Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);Halt(1);end;end;
end.
