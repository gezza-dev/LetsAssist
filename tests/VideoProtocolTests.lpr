program VideoProtocolTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoProtocol,
  SysUtils;

type
  TWireCollector = class(TInterfacedObject, IVideoWireSink)
  public
    Data: TBytes;
    procedure ConsumeVideoWireData(const AData: TBytes);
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

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TestConfigurationVector;
const
  EXPECTED_HEX =
    '4C41563101010000010203040506070800000000000000000000000000000014' +
    '00000780000004380000001E00000001003D0900';
var
  Configuration: TVideoEncoderConfiguration;
  Data: TBytes;
  Hex: string;
  Index: Integer;
begin
  Configuration := DefaultH264EncoderConfiguration(1920, 1080, 30, 4000000);
  Data := EncodeVideoConfiguration(Configuration, $0102030405060708);
  Hex := '';
  for Index := 0 to High(Data) do
    Hex := Hex + IntToHex(Data[Index], 2);
  Check(Hex = EXPECTED_HEX, 'Video configuration wire vector mismatch');
end;

procedure TestFragmentationAndCoalescing(Codec: TVideoCodec);
var
  Collector: TWireCollector;
  CollectorInterface: IVideoWireSink;
  Configuration: TVideoEncoderConfiguration;
  EndPacket: TEncodedVideoPacket;
  FramePacket: TEncodedVideoPacket;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Index: Integer;
  Message: TVideoWireMessage;
  OneByte: TBytes;
  Parser: TVideoStreamParser;
  Validator: TVideoStreamStateValidator;
begin
  Collector := TWireCollector.Create;
  CollectorInterface := Collector;
  FramerObject := TVideoPacketFramer.Create(CollectorInterface);
  Framer := FramerObject;
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Configuration.Codec:=Codec;
  FramerObject.SendConfiguration(Configuration);
  FramePacket := Default(TEncodedVideoPacket);
  FramePacket.Codec := Codec;
  FramePacket.Flags := [vpfKeyFrame];
  FramePacket.TimestampMilliseconds := 33;
  FramePacket.DurationMilliseconds := 33;
  FramePacket.Data := TBytes.Create(0, 0, 0, 1, $67, $42, 0, $1E);
  Framer.ConsumePacket(FramePacket);
  EndPacket := Default(TEncodedVideoPacket);
  EndPacket.Codec := Codec;
  EndPacket.Flags := [vpfEndOfStream];
  Framer.ConsumePacket(EndPacket);
  Check(FramerObject.NextSequence = 3, 'Video framer sequence is invalid');

  Parser := TVideoStreamParser.Create;
  Validator := TVideoStreamStateValidator.Create;
  try
    SetLength(OneByte, 1);
    for Index := 0 to High(Collector.Data) do
    begin
      OneByte[0] := Collector.Data[Index];
      Parser.Append(OneByte);
    end;
    Check(Parser.TryRead(Message), 'Fragmented configuration was not parsed');
    try
      Check(Message.Sequence = 0, 'Configuration sequence mismatch');
      Configuration := DecodeVideoConfiguration(Message);
      Check((Configuration.Width = 320) and (Configuration.Height = 240),
        'Decoded video configuration mismatch');
      Check(Message.Codec=Codec,'Wire codec lost');
      Validator.Accept(Message);
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(Parser.TryRead(Message), 'Coalesced frame was not parsed');
    try
      Check(Message.MessageType = vwmtFrame, 'Parsed message is not a frame');
      Check(vwfKeyFrame in Message.Flags, 'Frame key flag was lost');
      Check((Message.Sequence = 1) and (Message.TimestampMilliseconds = 33),
        'Frame metadata mismatch');
      Check(Length(Message.Payload) = 8, 'Frame payload size mismatch');
      Check(Message.Codec=Codec,'Wire codec lost');
      Validator.Accept(Message);
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(Parser.TryRead(Message), 'End of stream was not parsed');
    try
      Check((Message.MessageType = vwmtEndOfStream) and
        (Message.Sequence = 2), 'End-of-stream metadata mismatch');
      Check(Message.Codec=Codec,'Wire codec lost');
      Validator.Accept(Message);
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(not Parser.TryRead(Message), 'Parser produced an extra message');
    Check(Parser.BufferedByteCount = 0, 'Parser retained consumed bytes');
    Check(Validator.IsFinished and (Validator.ExpectedSequence = 3),
      'Video stream state validation did not finish correctly');
  finally
    Validator.Free;
    Parser.Free;
    ClearEncodedVideoPacket(EndPacket);
    ClearEncodedVideoPacket(FramePacket);
    Framer := nil;
    FramerObject := nil;
    CollectorInterface := nil;
  end;
end;

procedure TestStateRejection;
var
  Message: TVideoWireMessage;
  Rejected: Boolean;
  Validator: TVideoStreamStateValidator;
begin
  Validator := TVideoStreamStateValidator.Create;
  Message := Default(TVideoWireMessage);
  try
    Message.MessageType := vwmtFrame;
    Message.Codec := vcH264;
    SetLength(Message.Payload, 1);
    Rejected := False;
    try
      Validator.Accept(Message);
    except
      on E: EVideoWireProtocol do
        Rejected := True;
    end;
    Check(Rejected, 'Video state accepted a frame before configuration');
  finally
    ClearVideoWireMessage(Message);
    Validator.Free;
  end;
end;

procedure TestCodecChangeRejected;
var C: TVideoEncoderConfiguration; Parser: TVideoStreamParser;
    V: TVideoStreamStateValidator; M: TVideoWireMessage;
    Rejected: Boolean; T: TVideoWireMessageType;
begin
  for T:=Low(TVideoWireMessageType) to High(TVideoWireMessageType) do begin
    Parser:=TVideoStreamParser.Create;V:=TVideoStreamStateValidator.Create;
    try
      C:=DefaultH264EncoderConfiguration(320,240,30,500000);C.Codec:=vcHevc;
      Parser.Append(EncodeVideoConfiguration(C,0));Check(Parser.TryRead(M),'HEVC configuration');
      V.Accept(M);ClearVideoWireMessage(M);
      M:=Default(TVideoWireMessage);M.MessageType:=T;M.Codec:=vcH264;M.Sequence:=1;
      if T=vwmtFrame then M.Payload:=TBytes.Create(1)
      else if T=vwmtConfiguration then begin
        C.Codec:=vcH264;Parser.Append(EncodeVideoConfiguration(C,1));
        Check(Parser.TryRead(M),'Replacement configuration');
      end;
      Rejected:=False;
      try V.Accept(M);except on EVideoWireProtocol do Rejected:=True;end;
      Check(Rejected,'Midstream codec change accepted');
    finally ClearVideoWireMessage(M);V.Free;Parser.Free;end;
  end;
end;

procedure TestMidstreamReconfiguration;
var
  Collector: TWireCollector;
  CollectorInterface: IVideoWireSink;
  Configuration: TVideoEncoderConfiguration;
  EndPacket: TEncodedVideoPacket;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Message: TVideoWireMessage;
  Parser: TVideoStreamParser;
  Validator: TVideoStreamStateValidator;
begin
  Collector := TWireCollector.Create;
  CollectorInterface := Collector;
  FramerObject := TVideoPacketFramer.Create(CollectorInterface);
  Framer := FramerObject;
  Parser := TVideoStreamParser.Create;
  Validator := TVideoStreamStateValidator.Create;
  EndPacket := Default(TEncodedVideoPacket);
  try
    Configuration := DefaultH264EncoderConfiguration(320, 240, 10, 2000000);
    FramerObject.SendConfiguration(Configuration);
    Configuration.TargetBitrateBitsPerSecond := 1500000;
    FramerObject.SendConfiguration(Configuration);
    EndPacket.Codec := vcH264;
    EndPacket.Flags := [vpfEndOfStream];
    Framer.ConsumePacket(EndPacket);
    Check(FramerObject.NextSequence = 3,
      'Video reconfiguration sequence is invalid');
    Parser.Append(Collector.Data);
    Check(Parser.TryRead(Message),
      'Initial video configuration was not parsed');
    try
      Validator.Accept(Message);
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(Parser.TryRead(Message), 'Video reconfiguration was not parsed');
    try
      Validator.Accept(Message);
      Configuration := DecodeVideoConfiguration(Message);
      Check(Configuration.TargetBitrateBitsPerSecond = 1500000,
        'Reconfigured video bitrate was not preserved');
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(Parser.TryRead(Message),
      'Reconfigured video end of stream was not parsed');
    try
      Validator.Accept(Message);
    finally
      ClearVideoWireMessage(Message);
    end;
    Check(Validator.IsFinished and (Validator.ExpectedSequence = 3),
      'Reconfigured video stream state did not finish correctly');
  finally
    ClearEncodedVideoPacket(EndPacket);
    Validator.Free;
    Parser.Free;
    Framer := nil;
    FramerObject := nil;
    CollectorInterface := nil;
  end;
end;

procedure TestNegotiatedCodecBoundaries;
var V:TVideoStreamStateValidator;Parser:TVideoStreamParser;C:TVideoEncoderConfiguration;
 M:TVideoWireMessage;Rejected:Boolean;
begin
 V:=TVideoStreamStateValidator.Create;V.AllowCodecChanges:=True;
 Parser:=TVideoStreamParser.Create;
 try
  C:=DefaultH264EncoderConfiguration(320,240,30,500000);
  Parser.Append(EncodeVideoConfiguration(C,0));Check(Parser.TryRead(M),'Initial configuration');
  V.Accept(M);ClearVideoWireMessage(M);
  M:=Default(TVideoWireMessage);M.MessageType:=vwmtFrame;M.Codec:=vcHevc;M.Sequence:=1;
  M.Flags:=[vwfKeyFrame];M.Payload:=TBytes.Create(1,2,3);
  Rejected:=False;try V.Accept(M);except on E:EVideoWireProtocol do Rejected:=True;end;
  Check(Rejected and (V.ExpectedSequence=1),'Codec changed without an ordered configuration');
  ClearVideoWireMessage(M);C.Codec:=vcHevc;
  Parser.Append(EncodeVideoConfiguration(C,1));Check(Parser.TryRead(M),'Switch configuration');
  V.Accept(M);ClearVideoWireMessage(M);
  M:=Default(TVideoWireMessage);M.MessageType:=vwmtFrame;M.Codec:=vcHevc;M.Sequence:=2;M.Payload:=TBytes.Create(1,2,3);
  Rejected:=False;try V.Accept(M);except on E:EVideoWireProtocol do Rejected:=True;end;
  Check(Rejected and (V.ExpectedSequence=2),'Codec switch started from a dependent frame');
  M.Flags:=[vwfKeyFrame];V.Accept(M);ClearVideoWireMessage(M);
  M:=Default(TVideoWireMessage);M.MessageType:=vwmtEndOfStream;M.Codec:=vcHevc;M.Sequence:=3;
  V.Accept(M);Check(V.IsFinished and (V.ExpectedSequence=4),'Codec switch reset the sequence');
  ClearVideoWireMessage(M);C.Codec:=vcH264;
  Parser.Append(EncodeVideoConfiguration(C,4));Check(Parser.TryRead(M),'After-EOS configuration');
  Rejected:=False;try V.Accept(M);except on E:EVideoWireProtocol do Rejected:=True;end;
  Check(Rejected,'Codec selection reopened a finished stream');ClearVideoWireMessage(M);
 finally Parser.Free;V.Free;end;
end;

procedure TestMalformedHeader;
var
  Data: TBytes;
  Message: TVideoWireMessage;
  Parser: TVideoStreamParser;
  Rejected: Boolean;
begin
  SetLength(Data, VIDEO_WIRE_HEADER_SIZE);
  Data[0] := Ord('B');
  Parser := TVideoStreamParser.Create;
  try
    Parser.Append(Data);
    Rejected := False;
    try
      Parser.TryRead(Message);
    except
      on E: EVideoWireProtocol do
        Rejected := True;
    end;
    Check(Rejected, 'Video parser accepted invalid magic');
  finally
    Parser.Free;
  end;
end;

begin
  try
    TestConfigurationVector;
    TestFragmentationAndCoalescing(vcH264);
    TestFragmentationAndCoalescing(vcHevc);
    TestMidstreamReconfiguration;
    TestMalformedHeader;
    TestStateRejection;
    TestCodecChangeRejected;
    TestNegotiatedCodecBoundaries;
    WriteLn('LetsAssist video wire protocol tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
