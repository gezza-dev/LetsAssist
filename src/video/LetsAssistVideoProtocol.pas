unit LetsAssistVideoProtocol;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistVideoEncoderIntf,
  SysUtils;

const
  VIDEO_WIRE_HEADER_SIZE = 32;
  VIDEO_WIRE_CONFIGURATION_SIZE = 20;
  VIDEO_WIRE_MAX_PAYLOAD_SIZE = 8 * 1024 * 1024;
  VIDEO_WIRE_VERSION = 1;

type
  TVideoWireMessageType = (
    vwmtConfiguration = 1,
    vwmtFrame = 2,
    vwmtEndOfStream = 3
  );

  TVideoWireFlag = (
    vwfKeyFrame
  );
  TVideoWireFlags = set of TVideoWireFlag;

  TVideoWireMessage = record
    MessageType: TVideoWireMessageType;
    Codec: TVideoCodec;
    Flags: TVideoWireFlags;
    Sequence: QWord;
    TimestampMilliseconds: QWord;
    DurationMilliseconds: Cardinal;
    Payload: TBytes;
  end;

  IVideoWireSink = interface
    ['{1DC67373-BE04-43DB-87A7-BB1677115E79}']
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

  EVideoWireProtocol = class(Exception);

  TVideoStreamParser = class
  private
    FBuffer: TBytes;
  public
    destructor Destroy; override;
    procedure Append(const AData: TBytes);
    procedure Clear;
    function BufferedByteCount: SizeInt;
    function TryRead(out AMessage: TVideoWireMessage): Boolean;
  end;

  TVideoStreamStateValidator = class
  private
    FCodec: TVideoCodec;
    FConfigured: Boolean;
    FAllowCodecChanges: Boolean;
    FNeedsKeyFrame: Boolean;
    FExpectedSequence: QWord;
    FFinished: Boolean;
  public
    procedure Accept(const AMessage: TVideoWireMessage);
    property AllowCodecChanges: Boolean read FAllowCodecChanges write FAllowCodecChanges;
    function ExpectedSequence: QWord;
    function IsFinished: Boolean;
  end;

  TVideoPacketFramer = class(TInterfacedObject, IEncodedVideoPacketSink,
    IVideoEncoderConfigurationSink)
  private
    FCodec: TVideoCodec;
    FAllowCodecChanges: Boolean;
    FConfigurationSent: Boolean;
    FFinished: Boolean;
    FNextSequence: QWord;
    FOutput: IVideoWireSink;
  public
    constructor Create(const AOutput: IVideoWireSink; AllowCodecChanges: Boolean = False);
    destructor Destroy; override;
    procedure SendConfiguration(
      const AConfiguration: TVideoEncoderConfiguration);
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    function NextSequence: QWord;
  end;

function TryReadVideoFrameTrace(const Data: TBytes; out Sequence, Timestamp: QWord): Boolean;

procedure ClearVideoWireMessage(var AMessage: TVideoWireMessage);
function DecodeVideoConfiguration(const AMessage: TVideoWireMessage):
  TVideoEncoderConfiguration;
function EncodeVideoConfiguration(
  const AConfiguration: TVideoEncoderConfiguration; ASequence: QWord): TBytes;
function EncodeVideoWireMessage(const AMessage: TVideoWireMessage): TBytes;

implementation

const
  VIDEO_MAGIC_0 = Ord('L');
  VIDEO_MAGIC_1 = Ord('A');
  VIDEO_MAGIC_2 = Ord('V');
  VIDEO_MAGIC_3 = Ord('1');

function ReadUInt32BigEndian(const AData: TBytes; AOffset: SizeInt): Cardinal;
begin
  Result := (Cardinal(AData[AOffset]) shl 24) or
    (Cardinal(AData[AOffset + 1]) shl 16) or
    (Cardinal(AData[AOffset + 2]) shl 8) or
    Cardinal(AData[AOffset + 3]);
end;

function ReadUInt64BigEndian(const AData: TBytes; AOffset: SizeInt): QWord;
var
  Index: Integer;
begin
  Result := 0;
  for Index := 0 to 7 do
    Result := (Result shl 8) or QWord(AData[AOffset + Index]);
end;

procedure WriteUInt32BigEndian(var AData: TBytes; AOffset: SizeInt;
  AValue: Cardinal);
begin
  AData[AOffset] := Byte(AValue shr 24);
  AData[AOffset + 1] := Byte(AValue shr 16);
  AData[AOffset + 2] := Byte(AValue shr 8);
  AData[AOffset + 3] := Byte(AValue);
end;

procedure WriteUInt64BigEndian(var AData: TBytes; AOffset: SizeInt;
  AValue: QWord);
var
  Index: Integer;
begin
  for Index := 7 downto 0 do
  begin
    AData[AOffset + Index] := Byte(AValue);
    AValue := AValue shr 8;
  end;
end;

function TryReadVideoFrameTrace(const Data: TBytes; out Sequence, Timestamp: QWord): Boolean;
begin
  Result := (Length(Data) >= VIDEO_WIRE_HEADER_SIZE) and
    (Data[0] = VIDEO_MAGIC_0) and (Data[1] = VIDEO_MAGIC_1) and
    (Data[2] = VIDEO_MAGIC_2) and (Data[3] = VIDEO_MAGIC_3) and
    (Data[4] = VIDEO_WIRE_VERSION) and (Data[5] = Ord(vwmtFrame));
  Sequence := 0; Timestamp := 0;
  if Result then begin
    Sequence := ReadUInt64BigEndian(Data, 8);
    Timestamp := ReadUInt64BigEndian(Data, 16);
  end;
end;

procedure ClearVideoWireMessage(var AMessage: TVideoWireMessage);
begin
  if Length(AMessage.Payload) > 0 then
    FillChar(AMessage.Payload[0], Length(AMessage.Payload), 0);
  AMessage := Default(TVideoWireMessage);
end;

procedure ValidateMessage(const AMessage: TVideoWireMessage);
begin
  if Length(AMessage.Payload) > VIDEO_WIRE_MAX_PAYLOAD_SIZE then
    raise EVideoWireProtocol.Create('Video wire payload exceeds the limit');
  case AMessage.MessageType of
    vwmtConfiguration:
      if Length(AMessage.Payload) <> VIDEO_WIRE_CONFIGURATION_SIZE then
        raise EVideoWireProtocol.Create(
          'Video configuration payload has an invalid size');
    vwmtFrame:
      if Length(AMessage.Payload) = 0 then
        raise EVideoWireProtocol.Create('Video frame payload is empty');
    vwmtEndOfStream:
      if Length(AMessage.Payload) <> 0 then
        raise EVideoWireProtocol.Create('End-of-stream payload must be empty');
  else
    raise EVideoWireProtocol.Create('Unknown video wire message type');
  end;
  if (AMessage.MessageType <> vwmtFrame) and (AMessage.Flags <> []) then
    raise EVideoWireProtocol.Create('Video wire flags are invalid for this message');
end;

function EncodeVideoWireMessage(const AMessage: TVideoWireMessage): TBytes;
var
  FlagByte: Byte;
begin
  Result := nil;
  ValidateMessage(AMessage);
  SetLength(Result, VIDEO_WIRE_HEADER_SIZE + Length(AMessage.Payload));
  Result[0] := VIDEO_MAGIC_0;
  Result[1] := VIDEO_MAGIC_1;
  Result[2] := VIDEO_MAGIC_2;
  Result[3] := VIDEO_MAGIC_3;
  Result[4] := VIDEO_WIRE_VERSION;
  Result[5] := Byte(AMessage.MessageType);
  Result[6] := Byte(AMessage.Codec);
  FlagByte := 0;
  if vwfKeyFrame in AMessage.Flags then
    FlagByte := FlagByte or 1;
  Result[7] := FlagByte;
  WriteUInt64BigEndian(Result, 8, AMessage.Sequence);
  WriteUInt64BigEndian(Result, 16, AMessage.TimestampMilliseconds);
  WriteUInt32BigEndian(Result, 24, AMessage.DurationMilliseconds);
  WriteUInt32BigEndian(Result, 28, Length(AMessage.Payload));
  if Length(AMessage.Payload) > 0 then
    Move(AMessage.Payload[0], Result[VIDEO_WIRE_HEADER_SIZE],
      Length(AMessage.Payload));
end;

procedure TVideoStreamStateValidator.Accept(const AMessage: TVideoWireMessage);
begin
  ValidateMessage(AMessage);
  if FFinished then
    raise EVideoWireProtocol.Create('Video message received after end of stream');
  if AMessage.Sequence <> FExpectedSequence then
    raise EVideoWireProtocol.CreateFmt(
      'Unexpected video sequence: expected %d, received %d',
      [FExpectedSequence, AMessage.Sequence]);
  if FConfigured and (AMessage.Codec<>FCodec) and
    not (FAllowCodecChanges and (AMessage.MessageType=vwmtConfiguration)) then
    raise EVideoWireProtocol.Create('Video codec changed within the stream');
  case AMessage.MessageType of
    vwmtConfiguration:
      begin
        DecodeVideoConfiguration(AMessage);
        if FAllowCodecChanges then FNeedsKeyFrame:=True;
        FCodec:=AMessage.Codec;
        FConfigured := True;
      end;
    vwmtFrame:
      begin
        if not FConfigured then raise EVideoWireProtocol.Create('Video frame received before configuration');
        if FNeedsKeyFrame and not (vwfKeyFrame in AMessage.Flags) then
          raise EVideoWireProtocol.Create('Codec configuration must be followed by a key frame');
        FNeedsKeyFrame:=False;
      end;
    vwmtEndOfStream:
      begin
        if not FConfigured then
          raise EVideoWireProtocol.Create(
            'Video end of stream received before configuration');
        FFinished := True;
      end;
  end;
  Inc(FExpectedSequence);
end;

function TVideoStreamStateValidator.ExpectedSequence: QWord;
begin
  Result := FExpectedSequence;
end;

function TVideoStreamStateValidator.IsFinished: Boolean;
begin
  Result := FFinished;
end;

function EncodeVideoConfiguration(
  const AConfiguration: TVideoEncoderConfiguration; ASequence: QWord): TBytes;
var
  Message: TVideoWireMessage;
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  Message := Default(TVideoWireMessage);
  try
    Message.MessageType := vwmtConfiguration;
    Message.Codec := AConfiguration.Codec;
    Message.Sequence := ASequence;
    SetLength(Message.Payload, VIDEO_WIRE_CONFIGURATION_SIZE);
    WriteUInt32BigEndian(Message.Payload, 0, AConfiguration.Width);
    WriteUInt32BigEndian(Message.Payload, 4, AConfiguration.Height);
    WriteUInt32BigEndian(Message.Payload, 8,
      AConfiguration.FramesPerSecondNumerator);
    WriteUInt32BigEndian(Message.Payload, 12,
      AConfiguration.FramesPerSecondDenominator);
    WriteUInt32BigEndian(Message.Payload, 16,
      AConfiguration.TargetBitrateBitsPerSecond);
    Result := EncodeVideoWireMessage(Message);
  finally
    ClearVideoWireMessage(Message);
  end;
end;

function DecodeVideoConfiguration(const AMessage: TVideoWireMessage):
  TVideoEncoderConfiguration;
begin
  if AMessage.MessageType <> vwmtConfiguration then
    raise EVideoWireProtocol.Create('Message is not video configuration');
  ValidateMessage(AMessage);
  Result := Default(TVideoEncoderConfiguration);
  Result.Codec := AMessage.Codec;
  Result.Width := ReadUInt32BigEndian(AMessage.Payload, 0);
  Result.Height := ReadUInt32BigEndian(AMessage.Payload, 4);
  Result.FramesPerSecondNumerator :=
    ReadUInt32BigEndian(AMessage.Payload, 8);
  Result.FramesPerSecondDenominator :=
    ReadUInt32BigEndian(AMessage.Payload, 12);
  Result.TargetBitrateBitsPerSecond :=
    ReadUInt32BigEndian(AMessage.Payload, 16);
  ValidateVideoEncoderConfiguration(Result);
end;

destructor TVideoStreamParser.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TVideoStreamParser.Append(const AData: TBytes);
var
  ExistingLength: SizeInt;
begin
  if Length(AData) = 0 then
    Exit;
  ExistingLength := Length(FBuffer);
  if QWord(ExistingLength) + QWord(Length(AData)) >
    QWord(VIDEO_WIRE_HEADER_SIZE) + VIDEO_WIRE_MAX_PAYLOAD_SIZE then
    raise EVideoWireProtocol.Create('Buffered video wire data exceeds the limit');
  SetLength(FBuffer, ExistingLength + Length(AData));
  Move(AData[0], FBuffer[ExistingLength], Length(AData));
end;

procedure TVideoStreamParser.Clear;
begin
  if Length(FBuffer) > 0 then
    FillChar(FBuffer[0], Length(FBuffer), 0);
  FBuffer := nil;
end;

function TVideoStreamParser.BufferedByteCount: SizeInt;
begin
  Result := Length(FBuffer);
end;

function TVideoStreamParser.TryRead(out AMessage: TVideoWireMessage): Boolean;
var
  FlagByte: Byte;
  PayloadLength: Cardinal;
  Remaining: SizeInt;
begin
  AMessage := Default(TVideoWireMessage);
  if Length(FBuffer) < VIDEO_WIRE_HEADER_SIZE then
    Exit(False);
  if (FBuffer[0] <> VIDEO_MAGIC_0) or (FBuffer[1] <> VIDEO_MAGIC_1) or
    (FBuffer[2] <> VIDEO_MAGIC_2) or (FBuffer[3] <> VIDEO_MAGIC_3) then
    raise EVideoWireProtocol.Create('Invalid video wire magic');
  if FBuffer[4] <> VIDEO_WIRE_VERSION then
    raise EVideoWireProtocol.CreateFmt('Unsupported video wire version: %d',
      [FBuffer[4]]);
  if (FBuffer[5] < Byte(Low(TVideoWireMessageType))) or
    (FBuffer[5] > Byte(High(TVideoWireMessageType))) then
    raise EVideoWireProtocol.Create('Invalid video wire message type');
  { Accept any codec this build's enumeration knows, the same way the message
    type is checked. Peers agree on the codec through SESSION_CAPABILITIES
    before video starts, so anything outside the enumeration is a peer sending
    a codec it was never told this build could decode. }
  if FBuffer[6] > Byte(High(TVideoCodec)) then
    raise EVideoWireProtocol.Create('Unsupported video wire codec');
  FlagByte := FBuffer[7];
  if (FlagByte and not 1) <> 0 then
    raise EVideoWireProtocol.Create('Unknown video wire flags');
  PayloadLength := ReadUInt32BigEndian(FBuffer, 28);
  if PayloadLength > VIDEO_WIRE_MAX_PAYLOAD_SIZE then
    raise EVideoWireProtocol.Create('Video wire payload exceeds the limit');
  if QWord(Length(FBuffer)) < QWord(VIDEO_WIRE_HEADER_SIZE) + PayloadLength then
    Exit(False);

  AMessage.MessageType := TVideoWireMessageType(FBuffer[5]);
  AMessage.Codec := TVideoCodec(FBuffer[6]);
  AMessage.Flags := [];
  if (FlagByte and 1) <> 0 then
    Include(AMessage.Flags, vwfKeyFrame);
  AMessage.Sequence := ReadUInt64BigEndian(FBuffer, 8);
  AMessage.TimestampMilliseconds := ReadUInt64BigEndian(FBuffer, 16);
  AMessage.DurationMilliseconds := ReadUInt32BigEndian(FBuffer, 24);
  SetLength(AMessage.Payload, PayloadLength);
  if PayloadLength > 0 then
    Move(FBuffer[VIDEO_WIRE_HEADER_SIZE], AMessage.Payload[0], PayloadLength);
  try
    ValidateMessage(AMessage);
  except
    ClearVideoWireMessage(AMessage);
    raise;
  end;

  Remaining := Length(FBuffer) - VIDEO_WIRE_HEADER_SIZE - PayloadLength;
  if Remaining > 0 then
    Move(FBuffer[VIDEO_WIRE_HEADER_SIZE + PayloadLength], FBuffer[0], Remaining);
  if Remaining < Length(FBuffer) then
    FillChar(FBuffer[Remaining], Length(FBuffer) - Remaining, 0);
  SetLength(FBuffer, Remaining);
  Result := True;
end;

constructor TVideoPacketFramer.Create(const AOutput: IVideoWireSink; AllowCodecChanges: Boolean);
begin
  inherited Create;
  if not Assigned(AOutput) then
    raise EArgumentNilException.Create('Video wire output is required');
  FOutput := AOutput;
  FAllowCodecChanges:=AllowCodecChanges;
end;

destructor TVideoPacketFramer.Destroy;
begin
  FOutput := nil;
  inherited Destroy;
end;

procedure TVideoPacketFramer.SendConfiguration(
  const AConfiguration: TVideoEncoderConfiguration);
var
  Data: TBytes;
begin
  if FFinished then
    raise EVideoWireProtocol.Create('Video stream is already finished');
  if FConfigurationSent and (FCodec<>AConfiguration.Codec) and not FAllowCodecChanges then
    raise EVideoWireProtocol.Create('Video codec cannot change within a stream');
  Data := EncodeVideoConfiguration(AConfiguration, FNextSequence);
  try
    FOutput.ConsumeVideoWireData(Data);
  finally
    if Length(Data) > 0 then
      FillChar(Data[0], Length(Data), 0);
    Data := nil;
  end;
  Inc(FNextSequence);
  FConfigurationSent := True;
  FCodec := AConfiguration.Codec;
end;

procedure TVideoPacketFramer.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  Data: TBytes;
  Message: TVideoWireMessage;
begin
  if not FConfigurationSent then
    raise EVideoWireProtocol.Create('Video configuration must be sent first');
  if APacket.Codec<>FCodec then
    raise EVideoWireProtocol.Create('Encoded packet codec differs from configuration');
  if FFinished then
    raise EVideoWireProtocol.Create('Video stream is already finished');
  Message := Default(TVideoWireMessage);
  try
    Message.Codec := APacket.Codec;
    Message.Sequence := FNextSequence;
    Message.TimestampMilliseconds := APacket.TimestampMilliseconds;
    Message.DurationMilliseconds := APacket.DurationMilliseconds;
    if vpfEndOfStream in APacket.Flags then
      Message.MessageType := vwmtEndOfStream
    else
    begin
      Message.MessageType := vwmtFrame;
      if vpfKeyFrame in APacket.Flags then
        Include(Message.Flags, vwfKeyFrame);
      Message.Payload := Copy(APacket.Data);
    end;
    Data := EncodeVideoWireMessage(Message);
    try
      FOutput.ConsumeVideoWireData(Data);
    finally
      if Length(Data) > 0 then
        FillChar(Data[0], Length(Data), 0);
      Data := nil;
    end;
    Inc(FNextSequence);
    if Message.MessageType = vwmtEndOfStream then
      FFinished := True;
  finally
    ClearVideoWireMessage(Message);
  end;
end;

function TVideoPacketFramer.NextSequence: QWord;
begin
  Result := FNextSequence;
end;

end.
