program MediaFoundationH264Tests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  LetsAssistCaptureIntf,
  LetsAssistCaptureWorker,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline,
  LetsAssistVideoProtocol,
  SysUtils,
  WindowsMediaFoundationH264Encoder;

type
  TSyntheticVideoCapture = class(TInterfacedObject, IScreenCapture)
  private
    FActive: Boolean;
    FFrameNumber: Cardinal;
  public
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  TH264PacketCollector = class(TInterfacedObject, IEncodedVideoPacketSink)
  private
    FBytes: QWord;
    FEndPackets: Cardinal;
    FFramePackets: Cardinal;
    FHasPictureParameterSet: Boolean;
    FHasSequenceParameterSet: Boolean;
    FKeyFrames: Cardinal;
  public
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

  TParsingVideoWireSink = class(TInterfacedObject, IVideoWireSink)
  private
    FBytes: QWord;
    FConfigurations: Cardinal;
    FEndMessages: Cardinal;
    FFrames: Cardinal;
    FKeyFrames: Cardinal;
    FParser: TVideoStreamParser;
    FValidator: TVideoStreamStateValidator;
  public
    constructor Create;
    destructor Destroy; override;
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

function CreateTestFrame(AFrameNumber: Cardinal): TCaptureFrame; forward;

function TSyntheticVideoCapture.BackendName: string;
begin
  Result := 'Synthetic 320x240 BGRA video';
end;

procedure TSyntheticVideoCapture.Start;
begin
  FFrameNumber := 0;
  FActive := True;
end;

procedure TSyntheticVideoCapture.Stop;
begin
  FActive := False;
end;

function TSyntheticVideoCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
begin
  if not FActive then
    raise Exception.Create('Synthetic video capture is not active');
  AFrame := CreateTestFrame(FFrameNumber);
  Inc(FFrameNumber);
  Result := True;
end;

function TSyntheticVideoCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

procedure TH264PacketCollector.ConsumePacket(
  const APacket: TEncodedVideoPacket);
var
  Index: Integer;
  NalType: Byte;
begin
  if APacket.Codec <> vcH264 then
    raise Exception.Create('Media Foundation returned a non-H.264 packet');
  if vpfEndOfStream in APacket.Flags then
  begin
    Inc(FEndPackets);
    Exit;
  end;
  if Length(APacket.Data) = 0 then
    raise Exception.Create('Media Foundation returned an empty frame packet');
  Inc(FFramePackets);
  Inc(FBytes, Length(APacket.Data));
  for Index := 0 to Length(APacket.Data) - 5 do
  begin
    if (APacket.Data[Index] = 0) and (APacket.Data[Index + 1] = 0) and
      (((APacket.Data[Index + 2] = 1)) or
      ((APacket.Data[Index + 2] = 0) and
      (APacket.Data[Index + 3] = 1))) then
    begin
      if APacket.Data[Index + 2] = 1 then
        NalType := APacket.Data[Index + 3] and $1F
      else
        NalType := APacket.Data[Index + 4] and $1F;
      if NalType = 7 then
        FHasSequenceParameterSet := True
      else if NalType = 8 then
        FHasPictureParameterSet := True;
    end;
  end;
  if vpfKeyFrame in APacket.Flags then
    Inc(FKeyFrames);
end;

constructor TParsingVideoWireSink.Create;
begin
  inherited Create;
  FParser := TVideoStreamParser.Create;
  FValidator := TVideoStreamStateValidator.Create;
end;

destructor TParsingVideoWireSink.Destroy;
begin
  FValidator.Free;
  FParser.Free;
  inherited Destroy;
end;

procedure TParsingVideoWireSink.ConsumeVideoWireData(const AData: TBytes);
var
  Message: TVideoWireMessage;
begin
  FParser.Append(AData);
  while FParser.TryRead(Message) do
  begin
    try
      FValidator.Accept(Message);
      case Message.MessageType of
        vwmtConfiguration:
          Inc(FConfigurations);
        vwmtFrame:
          begin
            Inc(FFrames);
            Inc(FBytes, Length(Message.Payload));
            if vwfKeyFrame in Message.Flags then
              Inc(FKeyFrames);
          end;
        vwmtEndOfStream:
          Inc(FEndMessages);
      end;
    finally
      ClearVideoWireMessage(Message);
    end;
  end;
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function CreateTestFrame(AFrameNumber: Cardinal): TCaptureFrame;
const
  WIDTH = 320;
  HEIGHT = 240;
var
  Offset: QWord;
  X: Cardinal;
  Y: Cardinal;
begin
  Result := Default(TCaptureFrame);
  Result.Width := WIDTH;
  Result.Height := HEIGHT;
  Result.Stride := WIDTH * 4;
  Result.PixelFormat := cpfBgra32;
  Result.TimestampMilliseconds := QWord(AFrameNumber) * 33;
  SetLength(Result.Pixels, Result.Stride * Result.Height);
  for Y := 0 to HEIGHT - 1 do
    for X := 0 to WIDTH - 1 do
    begin
      Offset := QWord(Y) * Result.Stride + QWord(X) * 4;
      Result.Pixels[Offset] := Byte((X + AFrameNumber * 3) and $FF);
      Result.Pixels[Offset + 1] := Byte((Y + AFrameNumber * 5) and $FF);
      Result.Pixels[Offset + 2] := Byte((X + Y + AFrameNumber * 7) and $FF);
      Result.Pixels[Offset + 3] := $FF;
    end;
end;

procedure Run;
var
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Frame: TCaptureFrame;
  FrameNumber: Cardinal;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 30, 500000);
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  try
    Encoder.Configure(Configuration);
    Check(Encoder.IsConfigured, 'Media Foundation encoder did not configure');
    for FrameNumber := 0 to 11 do
    begin
      Frame := CreateTestFrame(FrameNumber);
      try
        Encoder.EncodeFrame(Frame, CollectorInterface);
      finally
        ClearCaptureFrame(Frame);
      end;
    end;
    Encoder.Drain(CollectorInterface);
    Check(Collector.FFramePackets > 0,
      'Media Foundation produced no H.264 frame packets');
    Check(Collector.FBytes > 0,
      'Media Foundation produced no H.264 bytes');
    Check(Collector.FKeyFrames > 0,
      'Media Foundation produced no H.264 key frame');
    Check(Collector.FHasSequenceParameterSet,
      'Media Foundation output contains no Annex B SPS');
    Check(Collector.FHasPictureParameterSet,
      'Media Foundation output contains no Annex B PPS');
    Check(Collector.FEndPackets = 1,
      'Media Foundation drain did not emit one end packet');
    WriteLn(Format('LetsAssist Media Foundation H.264 encode: OK ' +
      '(%d packets, %d bytes, %d key frames)', [Collector.FFramePackets,
      Collector.FBytes, Collector.FKeyFrames]));
    Encoder.Reset;
    Check(not Encoder.IsConfigured,
      'Media Foundation encoder did not reset');
  finally
    Encoder := nil;
    CollectorInterface := nil;
  end;
end;

procedure RunWorkerPipeline;
var
  Backend: IScreenCapture;
  Collector: TH264PacketCollector;
  CollectorInterface: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Pipeline: TVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  Worker: TCaptureWorker;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 10, 500000);
  Backend := TSyntheticVideoCapture.Create;
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  Collector := TH264PacketCollector.Create;
  CollectorInterface := Collector;
  Pipeline := TVideoEncodingPipeline.Create(Encoder, Configuration,
    CollectorInterface);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    Worker.StartCapture;
    Sleep(550);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'H.264 capture worker did not stop cleanly');
    Check(Statistics.FramesCaptured >= 4,
      'H.264 capture worker encoded too few frames');
    Check(Collector.FFramePackets > 0,
      'Worker pipeline produced no H.264 frame packets');
    Check(Collector.FEndPackets = 1,
      'Worker pipeline did not drain on its capture thread');
    Check(not Encoder.IsConfigured,
      'Worker pipeline did not reset Media Foundation on its capture thread');
    WriteLn(Format('LetsAssist capture-to-H.264 worker pipeline: OK ' +
      '(%d captured, %d encoded packets)', [Statistics.FramesCaptured,
      Collector.FFramePackets]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    CollectorInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

procedure RunFramedWorkerPipeline;
var
  Backend: IScreenCapture;
  Configuration: TVideoEncoderConfiguration;
  Encoder: IVideoEncoder;
  Framer: IEncodedVideoPacketSink;
  FramerObject: TVideoPacketFramer;
  Pipeline: TVideoEncodingPipeline;
  PipelineInterface: ICaptureFrameSink;
  Statistics: TCaptureWorkerStatistics;
  WireSink: TParsingVideoWireSink;
  WireSinkInterface: IVideoWireSink;
  Worker: TCaptureWorker;
begin
  Configuration := DefaultH264EncoderConfiguration(320, 240, 10, 500000);
  Backend := TSyntheticVideoCapture.Create;
  Encoder := TWindowsMediaFoundationH264Encoder.Create;
  WireSink := TParsingVideoWireSink.Create;
  WireSinkInterface := WireSink;
  FramerObject := TVideoPacketFramer.Create(WireSinkInterface);
  Framer := FramerObject;
  FramerObject.SendConfiguration(Configuration);
  Pipeline := TVideoEncodingPipeline.Create(Encoder, Configuration, Framer);
  PipelineInterface := Pipeline;
  Worker := TCaptureWorker.Create(Backend, PipelineInterface, 10, 3);
  try
    Worker.StartCapture;
    Sleep(550);
    Worker.StopAndWait;
    Statistics := Worker.Statistics;
    Check(Statistics.State = cwsStopped,
      'Framed H.264 capture worker did not stop cleanly');
    Check(WireSink.FConfigurations = 1,
      'Framed H.264 pipeline did not deliver one configuration');
    Check(WireSink.FFrames > 0,
      'Framed H.264 pipeline delivered no frames');
    Check(WireSink.FBytes > 0,
      'Framed H.264 pipeline delivered no payload bytes');
    Check(WireSink.FKeyFrames > 0,
      'Framed H.264 pipeline delivered no key frame');
    Check(WireSink.FEndMessages = 1,
      'Framed H.264 pipeline did not deliver end of stream');
    WriteLn(Format('LetsAssist framed capture-to-H.264 pipeline: OK ' +
      '(%d wire frames, %d bytes)', [WireSink.FFrames, WireSink.FBytes]));
  finally
    Worker.Free;
    PipelineInterface := nil;
    Pipeline := nil;
    Framer := nil;
    FramerObject := nil;
    WireSinkInterface := nil;
    Encoder := nil;
    Backend := nil;
  end;
end;

begin
  try
    Run;
    RunWorkerPipeline;
    RunFramedWorkerPipeline;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
