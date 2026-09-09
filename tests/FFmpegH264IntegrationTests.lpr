program FFmpegH264IntegrationTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf,
  LetsAssistVideoDecoderIntf, LetsAssistFFmpegH264Encoder,
  LetsAssistLatestFrameVideoEncoder, LetsAssistFallbackVideoEncoder, WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationH264Decoder, WindowsH264Bitstream;
type
  TCountPackets = class(TInterfacedObject, IEncodedVideoPacketSink)
    Count: Integer;
    procedure ConsumePacket(const P: TEncodedVideoPacket);
  end;
  TFrames = class(TInterfacedObject, IDecodedVideoFrameSink)
    Count: Integer;
    Last: QWord;
    CheckColors: Boolean;
    procedure ConsumeDecodedFrame(const F: TDecodedVideoFrame);
  end;
  TPackets = class(TInterfacedObject, IEncodedVideoPacketSink)
    Decoder: IVideoDecoder;
    Frames: IDecodedVideoFrameSink;
    Count, Keys: Integer;
    Expected: array of QWord;
    Recovery: TEncodedVideoPacket;
    procedure ConsumePacket(const P: TEncodedVideoPacket);
  end;
procedure Require(B: Boolean; const S: string);
begin if not B then raise Exception.Create(S); end;
procedure TCountPackets.ConsumePacket(const P: TEncodedVideoPacket);
begin if Length(P.Data)>0 then Inc(Count); end;
procedure TFrames.ConsumeDecodedFrame(const F: TDecodedVideoFrame);
var Left, Right: SizeInt;
begin
  ValidateDecodedVideoFrame(F);
  if CheckColors then begin
    Left:=SizeInt(F.Height div 2)*F.Stride+(F.Width div 4)*4;
    Right:=SizeInt(F.Height div 2)*F.Stride+(F.Width*3 div 4)*4;
    Require((F.Pixels[Left+2]>F.Pixels[Left]+60) and
      (F.Pixels[Right]>F.Pixels[Right+2]+60),'BGRA color order/range');
  end;
  Require((Count=0) or (F.TimestampMilliseconds>Last),'Decoded timestamp order');
  Last:=F.TimestampMilliseconds;
  Inc(Count);
end;
procedure TPackets.ConsumePacket(const P: TEncodedVideoPacket);
var Info: TH264BitstreamInfo;
begin
  if (vpfEndOfStream in P.Flags) and (Length(P.Data)=0) then Exit;
  Require(Count<Length(Expected),'Extra packet');
  Require(P.TimestampMilliseconds=Expected[Count],'Input/packet timestamp mismatch');
  Require(AnalyzeH264Bitstream(P.Data,Info) and (Info.Format=hbfAnnexB),'AnnexB');
  if Count=0 then Require(Info.HasSequenceParameterSet and Info.HasPictureParameterSet and Info.HasIdr,'Initial SPS/PPS/IDR');
  if vpfKeyFrame in P.Flags then begin
    Require(Info.HasIdr,'Key flag without IDR');
    Inc(Keys);
    if Count=45 then Recovery:=P;
  end;
  Inc(Count);
  Decoder.DecodePacket(P,Frames);
end;
procedure RunCase(W,H: Cardinal);
var E: TFFmpegH264Encoder; Encoder: IVideoEncoder; D: IVideoDecoder;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames; FrameSink: IDecodedVideoFrameSink;
    F: TCaptureFrame; C: TVideoEncoderConfiguration; I,X,Y: Integer; Offset: SizeInt;
    Requested,Accepted,Limit: Cardinal; BeginTick: QWord; Failed: Boolean;
begin
  E:=TFFmpegH264Encoder.Create; Encoder:=E;
  D:=TWindowsMediaFoundationH264Decoder.Create(False);
  C:=DefaultH264EncoderConfiguration(W,H,30,2000000);
  Encoder.Configure(C);D.Configure(C);
  FS:=TFrames.Create;FS.CheckColors:=True;FrameSink:=FS;
  PS:=TPackets.Create;Sink:=PS;PS.Decoder:=D;PS.Frames:=FrameSink;
  SetLength(PS.Expected,90);
  for I:=0 to 89 do PS.Expected[I]:=1000+I*33+I div 3;
  F:=Default(TCaptureFrame);F.Width:=W;F.Height:=H;F.Stride:=W*4+32;
  SetLength(F.Pixels,QWord(F.Stride)*H);
  FillChar(F.Pixels[0],Length(F.Pixels),80);
  for Y:=0 to H-1 do for X:=0 to W-1 do begin
    Offset:=SizeInt(Y)*F.Stride+X*4;
    F.Pixels[Offset+1]:=30;
    if X<Integer(W div 2) then begin F.Pixels[Offset]:=20;F.Pixels[Offset+2]:=200;end
    else begin F.Pixels[Offset]:=200;F.Pixels[Offset+2]:=20;end;
  end;
  BeginTick:=GetTickCount64;
  for I:=0 to 89 do begin
    F.TimestampMilliseconds:=PS.Expected[I];
    F.Pixels[(I*41) mod (W*4)]:=I;
    if I=30 then Require(E.SetTargetBitrate(1000000),'Bitrate down');
    if I=60 then Require(E.SetTargetBitrate(4000000),'Bitrate up');
    if I=45 then Require(E.RequestKeyFrame,'Key request');
    Encoder.EncodeFrame(F,Sink);
    if I in [0,30,60] then begin
      E.NativeState(Requested,Accepted,Limit);
      Require((Requested=Accepted) and (Limit=32),'Native bitrate acceptance');
      WriteLn('Native ',W,' frame=',I,' requested=',Requested,' accepted=',Accepted,' limit=',Limit);
    end;
  end;
  Encoder.Drain(Sink);D.Drain(FrameSink);
  WriteLn('Counts packets=',PS.Count,' frames=',FS.Count,' keys=',PS.Keys);
  Require((PS.Count=90) and (FS.Count=90) and (PS.Keys=2),'Frame/key accounting');
  Require(FS.Last=PS.Expected[89],'Decoded last timestamp');
  Require(Length(PS.Recovery.Data)>0,'Requested IDR was not immediate');
  D.Reset;D.Configure(C);
  FS.Count:=0;FS.Last:=0;
  D.DecodePacket(PS.Recovery,FrameSink);D.Drain(FrameSink);
  Require(FS.Count=1,'Fresh decoder recovery');
  Encoder.Reset;Require(not Encoder.IsConfigured,'Reset state');
  Encoder.Configure(C);
  E.NativeState(Requested,Accepted,Limit);
  Require(Limit=32,'Reopen');
  Failed:=False;
  F.Stride:=1;
  try Encoder.EncodeFrame(F,Sink);except on EVideoEncoder do Failed:=True;end;
  Require(Failed,'Invalid stride accepted');
  Encoder.Reset;
  WriteLn('PASS ',W,'x',H,' encode/MF decode, timestamps, IDR recovery, rates, reopen; elapsed_ms=',GetTickCount64-BeginTick);
  PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;FrameSink:=nil;D:=nil;Encoder:=nil;
end;
procedure MissingLibraryFallback;
var E: IVideoEncoder; F: TCaptureFrame; C: TVideoEncoderConfiguration;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames;
    FrameSink: IDecodedVideoFrameSink; Fallback: TFallbackVideoEncoder; I: Integer;
begin
  C:=DefaultH264EncoderConfiguration(640,360,30,1000000);
  Fallback:=TFallbackVideoEncoder.Create(TFFmpegH264Encoder.Create(
    ExtractFilePath(ParamStr(0))+'missing-ffmpeg.dll'),TWindowsMediaFoundationH264Encoder.Create);
  E:=Fallback;E.Configure(C);
  FS:=TFrames.Create;FrameSink:=FS;PS:=TPackets.Create;Sink:=PS;
  PS.Decoder:=TWindowsMediaFoundationH264Decoder.Create(False);PS.Decoder.Configure(C);PS.Frames:=FrameSink;
  SetLength(PS.Expected,3);for I:=0 to 2 do PS.Expected[I]:=1000+I*40;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),90);
  for I:=0 to 2 do begin F.TimestampMilliseconds:=PS.Expected[I];E.EncodeFrame(F,Sink);end;
  E.Drain(Sink);PS.Decoder.Drain(FrameSink);
  Require(Fallback.UsingFallback and (FS.Count=3),'Missing dependency fallback');
  PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;FrameSink:=nil;E:=nil;
  WriteLn('PASS missing optional DLL falls back to existing software encoder');
end;
procedure WorkerLifecycle;
var Worker: TLatestFrameVideoEncoder; E: IVideoEncoder;
    Collector: TCountPackets; Sink: IEncodedVideoPacketSink;
    F: TCaptureFrame; Cycle,I: Integer; Deadline: QWord;
    Stats: TLatestFrameVideoEncoderStatistics;
begin
  Worker:=TLatestFrameVideoEncoder.Create(TFFmpegH264Encoder.Create);
  E:=Worker;
  Collector:=TCountPackets.Create;Sink:=Collector;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),100);
  for Cycle:=1 to 3 do begin
    E.Configure(DefaultH264EncoderConfiguration(640,360,30,2000000));
    for I:=0 to 3 do begin
      F.TimestampMilliseconds:=1000+I*40;
      E.EncodeFrame(F,Sink);
      Deadline:=GetTickCount64+10000;
      repeat
        Stats:=Worker.Statistics;
        Require(Stats.LastError='',Stats.LastError);
        if Stats.FramesEncoded>=QWord(I+1) then Break;
        Sleep(2);
      until GetTickCount64>=Deadline;
      Require(Stats.FramesEncoded=QWord(I+1),'Worker frame timeout');
    end;
    Sleep(100);
    Require(Worker.Statistics.FramesEncoded=4,'Idle submitted duplicate frames');
    E.Drain(Sink);
    Require(Collector.Count=Cycle*4,'Worker drain packet accounting');
    E.Reset;
  end;
  E:=nil;Sink:=nil;
  WriteLn('PASS worker owner-thread open/drain/reset/reconnect and idle without duplicate frames');
end;
begin
  try
    RunCase(1920,1080);RunCase(3840,2160);MissingLibraryFallback;WorkerLifecycle;
    WriteLn('All FFmpeg H264 integration tests passed.');
  except on E: Exception do begin WriteLn(E.ClassName,': ',E.Message);Halt(1);end;end;
end.
