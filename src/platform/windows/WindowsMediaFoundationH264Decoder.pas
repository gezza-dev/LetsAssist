unit WindowsMediaFoundationH264Decoder;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  MediaFoundationMinimal,
  SysUtils,
  Windows;

type
  EWindowsMediaFoundationDecoder = class(EVideoDecoder);

  TWindowsMediaFoundationH264Decoder = class(TInterfacedObject, IVideoDecoder)
  private
    FComInitialized: Boolean;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FDrained: Boolean;
    FMediaFoundationStarted: Boolean;
    FOutputInfo: TMftOutputStreamInfo;
    FTransform: IMFTransform;
    function CreateInputSample(const APacket: TEncodedVideoPacket): IMFSample;
    procedure EnsureInitialized;
    procedure InitializeMediaTypes;
    function PullOutput(const AFrameSink: IDecodedVideoFrameSink): Boolean;
    procedure SendFrame(ASample: IMFSample;
      const AFrameSink: IDecodedVideoFrameSink);
  public
    destructor Destroy; override;
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

implementation

uses
  ActiveX;

const
  MFVideoInterlace_Progressive = 2;

procedure CheckHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EWindowsMediaFoundationDecoder.CreateFmt('%s failed: 0x%.8x',
      [AOperation, Cardinal(AResult)]);
end;

function ClampByte(AValue: Integer): Byte; inline;
begin
  if AValue < 0 then
    Result := 0
  else if AValue > 255 then
    Result := 255
  else
    Result := Byte(AValue);
end;

destructor TWindowsMediaFoundationH264Decoder.Destroy;
begin
  try
    Reset;
  except
    { Destruction must not propagate a Media Foundation shutdown failure. }
  end;
  inherited Destroy;
end;

function TWindowsMediaFoundationH264Decoder.DecoderName: string;
begin
  Result := 'Windows Media Foundation H.264 software decoder';
end;

procedure TWindowsMediaFoundationH264Decoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  if FConfigured then
    Reset;
  FConfiguration := AConfiguration;
  FConfigured := True;
  FDrained := False;
end;

procedure TWindowsMediaFoundationH264Decoder.InitializeMediaTypes;
var
  InputType: IMFMediaType;
  OutputType: IMFMediaType;
begin
  CheckHResult(MFCreateMediaType(InputType), 'MFCreateMediaType(input)');
  CheckHResult(InputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video),
    'Input SetGUID(MF_MT_MAJOR_TYPE)');
  CheckHResult(InputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264),
    'Input SetGUID(MF_MT_SUBTYPE)');
  CheckHResult(InputType.SetUINT32(MF_MT_INTERLACE_MODE,
    MFVideoInterlace_Progressive), 'Input SetUINT32(MF_MT_INTERLACE_MODE)');
  CheckHResult(InputType.SetUINT64(MF_MT_FRAME_SIZE,
    PackRatio(FConfiguration.Width, FConfiguration.Height)),
    'Input SetUINT64(MF_MT_FRAME_SIZE)');
  CheckHResult(InputType.SetUINT64(MF_MT_FRAME_RATE,
    PackRatio(FConfiguration.FramesPerSecondNumerator,
    FConfiguration.FramesPerSecondDenominator)),
    'Input SetUINT64(MF_MT_FRAME_RATE)');
  CheckHResult(InputType.SetUINT64(MF_MT_PIXEL_ASPECT_RATIO,
    PackRatio(1, 1)), 'Input SetUINT64(MF_MT_PIXEL_ASPECT_RATIO)');
  CheckHResult(FTransform.SetInputType(0, InputType, 0),
    'IMFTransform.SetInputType(H.264)');

  CheckHResult(MFCreateMediaType(OutputType), 'MFCreateMediaType(output)');
  CheckHResult(OutputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video),
    'Output SetGUID(MF_MT_MAJOR_TYPE)');
  CheckHResult(OutputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12),
    'Output SetGUID(MF_MT_SUBTYPE)');
  CheckHResult(OutputType.SetUINT32(MF_MT_INTERLACE_MODE,
    MFVideoInterlace_Progressive), 'Output SetUINT32(MF_MT_INTERLACE_MODE)');
  CheckHResult(OutputType.SetUINT64(MF_MT_FRAME_SIZE,
    PackRatio(FConfiguration.Width, FConfiguration.Height)),
    'Output SetUINT64(MF_MT_FRAME_SIZE)');
  CheckHResult(OutputType.SetUINT64(MF_MT_FRAME_RATE,
    PackRatio(FConfiguration.FramesPerSecondNumerator,
    FConfiguration.FramesPerSecondDenominator)),
    'Output SetUINT64(MF_MT_FRAME_RATE)');
  CheckHResult(OutputType.SetUINT64(MF_MT_PIXEL_ASPECT_RATIO,
    PackRatio(1, 1)), 'Output SetUINT64(MF_MT_PIXEL_ASPECT_RATIO)');
  CheckHResult(OutputType.SetUINT32(MF_MT_DEFAULT_STRIDE,
    FConfiguration.Width), 'Output SetUINT32(MF_MT_DEFAULT_STRIDE)');
  CheckHResult(FTransform.SetOutputType(0, OutputType, 0),
    'IMFTransform.SetOutputType(NV12)');
end;

procedure TWindowsMediaFoundationH264Decoder.EnsureInitialized;
var
  ComStatus: HRESULT;
  TransformAttributes: IMFAttributes;
begin
  if Assigned(FTransform) then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder is not configured');
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if (ComStatus < 0) and
    (Cardinal(ComStatus) <> Cardinal(RPC_E_CHANGED_MODE)) then
    CheckHResult(ComStatus, 'CoInitializeEx');
  FComInitialized := ComStatus >= 0;
  try
    CheckHResult(MFStartup(MF_VERSION, MFSTARTUP_FULL), 'MFStartup');
    FMediaFoundationStarted := True;
    CheckHResult(CoCreateInstance(CLSID_CMSH264DecoderMFT, nil,
      CLSCTX_INPROC_SERVER, IMFTransform, FTransform),
      'CoCreateInstance(CMSH264DecoderMFT)');
    CheckHResult(FTransform.GetAttributes(TransformAttributes),
      'Decoder IMFTransform.GetAttributes');
    CheckHResult(TransformAttributes.SetUINT32(MF_LOW_LATENCY, 1),
      'Decoder SetUINT32(MF_LOW_LATENCY)');
    InitializeMediaTypes;
    FOutputInfo := Default(TMftOutputStreamInfo);
    CheckHResult(FTransform.GetOutputStreamInfo(0, FOutputInfo),
      'IMFTransform.GetOutputStreamInfo');
    if FOutputInfo.Alignment <> 0 then
      raise EWindowsMediaFoundationDecoder.CreateFmt(
        'Unsupported H.264 decoder output alignment: %d',
        [FOutputInfo.Alignment]);
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0),
      'MFT_MESSAGE_NOTIFY_BEGIN_STREAMING');
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0),
      'MFT_MESSAGE_NOTIFY_START_OF_STREAM');
  except
    Reset;
    raise;
  end;
end;

function TWindowsMediaFoundationH264Decoder.CreateInputSample(
  const APacket: TEncodedVideoPacket): IMFSample;
var
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  BufferSize: DWORD;
begin
  if APacket.Codec <> vcH264 then
    raise EWindowsMediaFoundationDecoder.Create('Decoder input is not H.264');
  if Length(APacket.Data) = 0 then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder input is empty');
  if Length(APacket.Data) > High(DWORD) then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder input is too large');
  BufferSize := Length(APacket.Data);
  CheckHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
    'MFCreateMemoryBuffer(input)');
  BufferData := nil;
  CheckHResult(Buffer.Lock(BufferData, nil, nil),
    'IMFMediaBuffer.Lock(input)');
  try
    Move(APacket.Data[0], BufferData^, BufferSize);
  finally
    CheckHResult(Buffer.Unlock, 'IMFMediaBuffer.Unlock(input)');
  end;
  CheckHResult(Buffer.SetCurrentLength(BufferSize),
    'IMFMediaBuffer.SetCurrentLength(input)');
  CheckHResult(MFCreateSample(Result), 'MFCreateSample(input)');
  CheckHResult(Result.AddBuffer(Buffer), 'IMFSample.AddBuffer(input)');
  CheckHResult(Result.SetSampleTime(Int64(APacket.TimestampMilliseconds) * 10000),
    'IMFSample.SetSampleTime(input)');
  CheckHResult(Result.SetSampleDuration(Int64(APacket.DurationMilliseconds) *
    10000), 'IMFSample.SetSampleDuration(input)');
end;

procedure TWindowsMediaFoundationH264Decoder.SendFrame(ASample: IMFSample;
  const AFrameSink: IDecodedVideoFrameSink);
var
  Blue: Integer;
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  CurrentLength: DWORD;
  Frame: TDecodedVideoFrame;
  Green: Integer;
  OutputOffset: QWord;
  Red: Integer;
  SampleTime: Int64;
  UValue: Integer;
  UvOffset: QWord;
  VValue: Integer;
  X: Cardinal;
  Y: Cardinal;
  YValue: Integer;
begin
  CheckHResult(ASample.ConvertToContiguousBuffer(Buffer),
    'IMFSample.ConvertToContiguousBuffer(output)');
  CheckHResult(Buffer.GetCurrentLength(CurrentLength),
    'IMFMediaBuffer.GetCurrentLength(output)');
  if QWord(CurrentLength) <
    QWord(FConfiguration.Width) * FConfiguration.Height * 3 div 2 then
    raise EWindowsMediaFoundationDecoder.Create('NV12 decoder output is truncated');
  BufferData := nil;
  CheckHResult(Buffer.Lock(BufferData, nil, nil),
    'IMFMediaBuffer.Lock(output)');
  Frame := Default(TDecodedVideoFrame);
  try
    Frame.PixelFormat := vpfBgra32;
    Frame.Width := FConfiguration.Width;
    Frame.Height := FConfiguration.Height;
    Frame.Stride := Frame.Width * 4;
    SampleTime := 0;
    if ASample.GetSampleTime(SampleTime) >= 0 then
      Frame.TimestampMilliseconds := QWord(SampleTime div 10000);
    SetLength(Frame.Pixels, QWord(Frame.Stride) * Frame.Height);
    UvOffset := QWord(Frame.Width) * Frame.Height;
    for Y := 0 to Frame.Height - 1 do
      for X := 0 to Frame.Width - 1 do
      begin
        YValue := Integer(BufferData[QWord(Y) * Frame.Width + X]) - 16;
        UValue := Integer(BufferData[UvOffset + QWord(Y div 2) * Frame.Width +
          (X and not 1)]) - 128;
        VValue := Integer(BufferData[UvOffset + QWord(Y div 2) * Frame.Width +
          (X and not 1) + 1]) - 128;
        if YValue < 0 then
          YValue := 0;
        Blue := (298 * YValue + 516 * UValue + 128) shr 8;
        Green := (298 * YValue - 100 * UValue - 208 * VValue + 128) shr 8;
        Red := (298 * YValue + 409 * VValue + 128) shr 8;
        OutputOffset := QWord(Y) * Frame.Stride + QWord(X) * 4;
        Frame.Pixels[OutputOffset] := ClampByte(Blue);
        Frame.Pixels[OutputOffset + 1] := ClampByte(Green);
        Frame.Pixels[OutputOffset + 2] := ClampByte(Red);
        Frame.Pixels[OutputOffset + 3] := $FF;
      end;
    ValidateDecodedVideoFrame(Frame);
    AFrameSink.ConsumeDecodedFrame(Frame);
  finally
    CheckHResult(Buffer.Unlock, 'IMFMediaBuffer.Unlock(output)');
    ClearDecodedVideoFrame(Frame);
  end;
end;

function TWindowsMediaFoundationH264Decoder.PullOutput(
  const AFrameSink: IDecodedVideoFrameSink): Boolean;
var
  Buffer: IMFMediaBuffer;
  BufferSize: DWORD;
  OutputData: TMftOutputDataBuffer;
  OutputSample: IMFSample;
  Status: DWORD;
  TransformProvidesSample: Boolean;
  TransformStatus: HRESULT;
begin
  Result := False;
  OutputData := Default(TMftOutputDataBuffer);
  TransformProvidesSample :=
    (FOutputInfo.Flags and MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) <> 0;
  if not TransformProvidesSample then
  begin
    BufferSize := FOutputInfo.Size;
    if BufferSize = 0 then
      BufferSize := FConfiguration.Width * FConfiguration.Height * 3 div 2;
    CheckHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
      'MFCreateMemoryBuffer(output)');
    CheckHResult(MFCreateSample(OutputSample), 'MFCreateSample(output)');
    CheckHResult(OutputSample.AddBuffer(Buffer), 'IMFSample.AddBuffer(output)');
    OutputData.Sample := Pointer(OutputSample);
  end;
  Status := 0;
  TransformStatus := FTransform.ProcessOutput(0, 1, OutputData, Status);
  if IsMediaFoundationResult(TransformStatus,
    MF_E_TRANSFORM_NEED_MORE_INPUT_VALUE) then
    Exit(False);
  if IsMediaFoundationResult(TransformStatus,
    MF_E_TRANSFORM_STREAM_CHANGE_VALUE) then
  begin
    InitializeMediaTypes;
    CheckHResult(FTransform.GetOutputStreamInfo(0, FOutputInfo),
      'IMFTransform.GetOutputStreamInfo(stream change)');
    Exit(True);
  end;
  CheckHResult(TransformStatus, 'IMFTransform.ProcessOutput');
  if TransformProvidesSample then
  begin
    if not Assigned(OutputData.Sample) then
      raise EWindowsMediaFoundationDecoder.Create(
        'H.264 decoder returned no output sample');
    Pointer(OutputSample) := OutputData.Sample;
    OutputData.Sample := nil;
  end;
  SendFrame(OutputSample, AFrameSink);
  Result := True;
end;

procedure TWindowsMediaFoundationH264Decoder.DecodePacket(
  const APacket: TEncodedVideoPacket;
  const AFrameSink: IDecodedVideoFrameSink);
var
  InputSample: IMFSample;
  Status: HRESULT;
begin
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  if FDrained then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder is already drained');
  EnsureInitialized;
  InputSample := CreateInputSample(APacket);
  Status := FTransform.ProcessInput(0, InputSample, 0);
  if IsMediaFoundationResult(Status, MF_E_NOTACCEPTING_VALUE) then
  begin
    while PullOutput(AFrameSink) do
      ;
    Status := FTransform.ProcessInput(0, InputSample, 0);
  end;
  CheckHResult(Status, 'IMFTransform.ProcessInput');
  while PullOutput(AFrameSink) do
    ;
end;

procedure TWindowsMediaFoundationH264Decoder.Drain(
  const AFrameSink: IDecodedVideoFrameSink);
begin
  if FDrained then
    Exit;
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  if not FConfigured then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder is not configured');
  if Assigned(FTransform) then
  begin
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0),
      'MFT_MESSAGE_NOTIFY_END_OF_STREAM');
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0),
      'MFT_MESSAGE_COMMAND_DRAIN');
    while PullOutput(AFrameSink) do
      ;
  end;
  FDrained := True;
end;

procedure TWindowsMediaFoundationH264Decoder.Reset;
begin
  if Assigned(FTransform) then
  begin
    FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
  end;
  FTransform := nil;
  if FMediaFoundationStarted then
  begin
    MFShutdown;
    FMediaFoundationStarted := False;
  end;
  if FComInitialized then
  begin
    CoUninitialize;
    FComInitialized := False;
  end;
  FOutputInfo := Default(TMftOutputStreamInfo);
  FConfiguration := Default(TVideoEncoderConfiguration);
  FConfigured := False;
  FDrained := False;
end;

function TWindowsMediaFoundationH264Decoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

end.
