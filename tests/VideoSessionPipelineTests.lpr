program VideoSessionPipelineTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoProtocol,
  LetsAssistVideoSessionPipeline,
  SysUtils;

type
  TWireCollector = class(TInterfacedObject, IVideoWireSink)
  public
    Data: TBytes;
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

  TFrameSink = class(TInterfacedObject, IDecodedVideoFrameSink)
  public
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

  TMockDecoder = class(TInterfacedObject, IVideoDecoder)
  public
    ConfigureCount: Cardinal;
    Configured: Boolean;
    Drained: Boolean;
    PacketCount: Cardinal;
    ResetCount: Cardinal;
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TWireCollector.ConsumeVideoWireData(const AData: TBytes);
var
  Existing: SizeInt;
begin
  Existing := Length(Data);
  SetLength(Data, Existing + Length(AData));
  if Length(AData) > 0 then
    Move(AData[0], Data[Existing], Length(AData));
end;

procedure TFrameSink.ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
begin
end;

function TMockDecoder.DecoderName: string;
begin
  Result := 'mock';
end;

procedure TMockDecoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  if Configured then
    Reset;
  Inc(ConfigureCount);
  Configured := True;
end;

procedure TMockDecoder.DecodePacket(const APacket: TEncodedVideoPacket;
  const AFrameSink: IDecodedVideoFrameSink);
begin
  if not Configured then
    raise Exception.Create('Decoder packet arrived before configuration');
  Inc(PacketCount);
end;

procedure TMockDecoder.Drain(const AFrameSink: IDecodedVideoFrameSink);
begin
  Drained := True;
end;

procedure TMockDecoder.Reset;
begin
  Inc(ResetCount);
  Configured := False;
end;

function TMockDecoder.IsConfigured: Boolean;
begin
  Result := Configured;
end;

procedure TestValidFragmentedStream(Codec: TVideoCodec);
var
  Configuration: TVideoEncoderConfiguration;
  Collector: TWireCollector;
  CollectorIntf: IVideoWireSink;
  Decoder: TMockDecoder;
  DecoderIntf: IVideoDecoder;
  EndPacket: TEncodedVideoPacket;
  FramePacket: TEncodedVideoPacket;
  FrameSink: IDecodedVideoFrameSink;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Index: SizeInt;
  OneByte: TBytes;
  Pipeline: TSessionVideoReceivePipeline;
begin
  Collector := TWireCollector.Create;
  CollectorIntf := Collector;
  FramerObject := TVideoPacketFramer.Create(CollectorIntf);
  Framer := FramerObject;
  Configuration:=DefaultH264EncoderConfiguration(320,240,30,500000);
  Configuration.Codec:=Codec;FramerObject.SendConfiguration(Configuration);
  Configuration.TargetBitrateBitsPerSecond:=400000;FramerObject.SendConfiguration(Configuration);
  FramePacket := Default(TEncodedVideoPacket);
  FramePacket.Codec := Codec;
  FramePacket.Flags := [vpfKeyFrame];
  FramePacket.Data := TBytes.Create(0, 0, 0, 1, $65, 1, 2, 3);
  Framer.ConsumePacket(FramePacket);
  EndPacket := Default(TEncodedVideoPacket);
  EndPacket.Codec := Codec;
  EndPacket.Flags := [vpfEndOfStream];
  Framer.ConsumePacket(EndPacket);

  Decoder := TMockDecoder.Create;
  DecoderIntf := Decoder;
  FrameSink := TFrameSink.Create;
  Pipeline := TSessionVideoReceivePipeline.Create(DecoderIntf, FrameSink, Codec);
  try
    SetLength(OneByte, 1);
    for Index := 0 to High(Collector.Data) do
    begin
      OneByte[0] := Collector.Data[Index];
      Pipeline.VideoTransportDataReceived(OneByte);
    end;
    Pipeline.VideoTransportClosed;
    Check(Pipeline.Finished and not Pipeline.Failed,
      'Valid fragmented video session did not finish');
    Check((not Decoder.Configured) and Decoder.Drained and
      (Decoder.ConfigureCount = 2) and (Decoder.PacketCount = 1) and
      (Decoder.ResetCount = 2),
      'Video decoder calls are invalid');
  finally
    Pipeline.Free;
    FrameSink := nil;
    DecoderIntf := nil;
    ClearEncodedVideoPacket(EndPacket);
    ClearEncodedVideoPacket(FramePacket);
    Framer := nil;
    FramerObject := nil;
    CollectorIntf := nil;
  end;
end;

procedure TestProtocolFailuresStayInsideCallback;
var
  BadData: TBytes;
  DecoderIntf: IVideoDecoder;
  FrameSink: IDecodedVideoFrameSink;
  Pipeline: TSessionVideoReceivePipeline;
begin
  DecoderIntf := TMockDecoder.Create;
  FrameSink := TFrameSink.Create;
  Pipeline := TSessionVideoReceivePipeline.Create(DecoderIntf, FrameSink);
  try
    SetLength(BadData, VIDEO_WIRE_HEADER_SIZE);
    BadData[0] := Ord('X');
    Pipeline.VideoTransportDataReceived(BadData);
    Check(Pipeline.Failed, 'Malformed video wire data was accepted');
  finally
    Pipeline.Free;
    FrameSink := nil;
    DecoderIntf := nil;
  end;

  DecoderIntf := TMockDecoder.Create;
  FrameSink := TFrameSink.Create;
  Pipeline := TSessionVideoReceivePipeline.Create(DecoderIntf, FrameSink);
  try
    Pipeline.VideoTransportClosed;
    Check(Pipeline.Failed, 'Premature video stream close was accepted');
  finally
    Pipeline.Free;
    FrameSink := nil;
    DecoderIntf := nil;
  end;
end;

procedure TestUnnegotiatedCodec;
var Decoder: TMockDecoder; DecoderIntf: IVideoDecoder;
    Sink: IDecodedVideoFrameSink; Pipeline: TSessionVideoReceivePipeline;
    C: TVideoEncoderConfiguration; Codec: TVideoCodec;
begin
  for Codec:=Low(TVideoCodec) to High(TVideoCodec) do begin
    Decoder:=TMockDecoder.Create;DecoderIntf:=Decoder;Sink:=TFrameSink.Create;
    Pipeline:=TSessionVideoReceivePipeline.Create(DecoderIntf,Sink,Codec);
    try
      C:=DefaultH264EncoderConfiguration(320,240,30,500000);
      if Codec=vcH264 then C.Codec:=vcHevc;
      Pipeline.VideoTransportDataReceived(EncodeVideoConfiguration(C,0));
      Check(Pipeline.Failed and (Decoder.ConfigureCount=0),'Unnegotiated codec reached decoder');
    finally Pipeline.Free;DecoderIntf:=nil;Sink:=nil;end;
  end;
end;

begin
  try
    TestUnnegotiatedCodec;
    TestValidFragmentedStream(vcH264);
    TestValidFragmentedStream(vcHevc);
    TestProtocolFailuresStayInsideCallback;
    WriteLn('LetsAssist video session pipeline tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
