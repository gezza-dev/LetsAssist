unit WindowsMediaFoundationH264Encoder;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf,
  MediaFoundationMinimal,
  SysUtils,
  Windows;

type
  EWindowsMediaFoundationEncoder = class(EVideoEncoder);

  TWindowsMediaFoundationH264Encoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl)
  protected
    FComInitialized: Boolean;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FDrained: Boolean;
    FDynamicBitrateProbed: Boolean;
    FDynamicBitrateSupported: Boolean;
    FForcedKeyFrameProbed: Boolean;
    FForcedKeyFrameSupported: Boolean;
    { What the encoder took for the GOP size, or zero when it refused.
      Reported in EncoderName so a session says which cadence it ran with. }
    FGopSizeAccepted: Cardinal;
    FPendingBitrateBitsPerSecond: Cardinal;
    FKeyFrameLock: TRTLCriticalSection;
    FKeyFramePending: Boolean;
    FMediaFoundationStarted: Boolean;
    FOutputInfo: TMftOutputStreamInfo;
    FTransform: IMFTransform;
    { Applies a pending key-frame request to the transform immediately before
      the next ProcessInput, which is where the property takes effect. }
    procedure ApplyPendingKeyFrame;
    { Applies a pending bitrate change on the encoder worker thread, where the
      transform is stable. }
    procedure ApplyPendingBitrate;
    { Records once, on the encoder worker thread where the transform is
      stable, whether this MFT can arm a key frame dynamically. Callers on
      other threads read the cached answer instead of touching FTransform. }
    procedure ProbeForcedKeyFrameSupport;
    procedure ConvertBgraToNv12(const AFrame: TCaptureFrame;
      ADestination: PByte);
    function CreateInputSample(const AFrame: TCaptureFrame): IMFSample; virtual;
    procedure EnsureInitialized; virtual;
    procedure InitializeMediaTypes;
    function PullOutput(const APacketSink: IEncodedVideoPacketSink): Boolean; virtual;
    procedure SendPacket(ASample: IMFSample;
      const APacketSink: IEncodedVideoPacketSink);
  public
    constructor Create;
    destructor Destroy; override;
    function EncoderName: string; virtual;
    function RequestKeyFrame: Boolean; virtual;
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean; virtual;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink); virtual;
    procedure Drain(const APacketSink: IEncodedVideoPacketSink); virtual;
    procedure Reset; virtual;
    function IsConfigured: Boolean;
    function ProbeAvailability(out AError: string): Boolean;
  end;

implementation

uses
  ActiveX,
  WindowsMediaFoundationCodecApi;

const
  MFVideoInterlace_Progressive = 2;

procedure CheckHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EWindowsMediaFoundationEncoder.CreateFmt('%s failed: 0x%.8x',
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

function ArithmeticShiftRight8(AValue: Integer): Integer; inline;
begin
  if AValue >= 0 then
    Result := AValue div 256
  else
    Result := -((-AValue + 255) div 256);
end;

constructor TWindowsMediaFoundationH264Encoder.Create;
begin
  inherited Create;
  InitCriticalSection(FKeyFrameLock);
end;

destructor TWindowsMediaFoundationH264Encoder.Destroy;
begin
  try
    Reset;
  except
    { Destruction must not propagate a Media Foundation shutdown failure. }
  end;
  DoneCriticalSection(FKeyFrameLock);
  inherited Destroy;
end;

function TWindowsMediaFoundationH264Encoder.RequestKeyFrame: Boolean;
begin
  EnterCriticalSection(FKeyFrameLock);
  try
    { An encoder that has not been initialised yet emits a key frame on its
      first output anyway, so an unprobed encoder honours the request. }
    if FForcedKeyFrameProbed and not FForcedKeyFrameSupported then
      Exit(False);
    FKeyFramePending := True;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
  Result := True;
end;

procedure TWindowsMediaFoundationH264Encoder.ProbeForcedKeyFrameSupport;
var
  BitrateSupported: Boolean;
  Supported: Boolean;
begin
  Supported := SupportsH264ForcedKeyFrame(FTransform);
  BitrateSupported := SupportsH264MeanBitRate(FTransform);
  EnterCriticalSection(FKeyFrameLock);
  try
    FForcedKeyFrameProbed := True;
    FForcedKeyFrameSupported := Supported;
    FDynamicBitrateProbed := True;
    FDynamicBitrateSupported := BitrateSupported;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
end;

function TWindowsMediaFoundationH264Encoder.SetTargetBitrate(
  ABitsPerSecond: Cardinal): Boolean;
begin
  if ABitsPerSecond = 0 then
    Exit(False);
  EnterCriticalSection(FKeyFrameLock);
  try
    { An encoder that is not initialised yet will pick the rate up from its
      configuration, so the request is honoured without touching the
      transform. }
    if FDynamicBitrateProbed and not FDynamicBitrateSupported then
      Exit(False);
    FPendingBitrateBitsPerSecond := ABitsPerSecond;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
  Result := True;
end;

procedure TWindowsMediaFoundationH264Encoder.ApplyPendingBitrate;
var
  Pending: Cardinal;
begin
  EnterCriticalSection(FKeyFrameLock);
  try
    Pending := FPendingBitrateBitsPerSecond;
    FPendingBitrateBitsPerSecond := 0;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
  if (Pending = 0) or (not Assigned(FTransform)) then
    Exit;
  if TrySetH264MeanBitRate(FTransform, Pending) then
    FConfiguration.TargetBitrateBitsPerSecond := Pending;
end;

procedure TWindowsMediaFoundationH264Encoder.ApplyPendingKeyFrame;
var
  Pending: Boolean;
begin
  EnterCriticalSection(FKeyFrameLock);
  try
    Pending := FKeyFramePending;
    FKeyFramePending := False;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
  if Pending and Assigned(FTransform) then
    TryForceH264KeyFrame(FTransform);
end;

function TWindowsMediaFoundationH264Encoder.EncoderName: string;
begin
  Result := 'Windows Media Foundation H.264 software encoder';
  { Said, because a session that ran with the encoder's own cadence and one
    that ran with ours are different sessions and their logs must not read
    the same. }
  if FGopSizeAccepted > 0 then
    Result := Result + Format(' (GOP %d frames)', [FGopSizeAccepted])
  else if FConfigured then
    Result := Result + ' (GOP chosen by the encoder)';
end;

procedure TWindowsMediaFoundationH264Encoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  if FConfigured then
    Reset;
  FConfiguration := AConfiguration;
  FConfigured := True;
  FDrained := False;
end;

procedure TWindowsMediaFoundationH264Encoder.InitializeMediaTypes;
var
  InputType: IMFMediaType;
  OutputType: IMFMediaType;
begin
  CheckHResult(MFCreateMediaType(OutputType), 'MFCreateMediaType(output)');
  CheckHResult(OutputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video),
    'Output SetGUID(MF_MT_MAJOR_TYPE)');
  CheckHResult(OutputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264),
    'Output SetGUID(MF_MT_SUBTYPE)');
  CheckHResult(OutputType.SetUINT32(MF_MT_AVG_BITRATE,
    FConfiguration.TargetBitrateBitsPerSecond),
    'Output SetUINT32(MF_MT_AVG_BITRATE)');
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
  { Before the output type, which is where Microsoft says to set it. Left
    alone the encoder chooses, and it chose one key frame every five and a
    half seconds - each one seven times the size of an ordinary frame, and
    large enough to block the send queue while it drains. Nothing here fails
    if the encoder refuses: what is lost is the saving, not the session. }
  FGopSizeAccepted := 0;
  TrySetH264GopSize(FTransform, H264_GOP_SIZE_FRAMES, FGopSizeAccepted);
  CheckHResult(FTransform.SetOutputType(0, OutputType, 0),
    'IMFTransform.SetOutputType(H.264)');

  CheckHResult(MFCreateMediaType(InputType), 'MFCreateMediaType(input)');
  CheckHResult(InputType.SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video),
    'Input SetGUID(MF_MT_MAJOR_TYPE)');
  CheckHResult(InputType.SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12),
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
  CheckHResult(InputType.SetUINT32(MF_MT_DEFAULT_STRIDE,
    FConfiguration.Width), 'Input SetUINT32(MF_MT_DEFAULT_STRIDE)');
  CheckHResult(FTransform.SetInputType(0, InputType, 0),
    'IMFTransform.SetInputType(NV12)');
end;

procedure TWindowsMediaFoundationH264Encoder.EnsureInitialized;
var
  ComStatus: HRESULT;
  TransformAttributes: IMFAttributes;
begin
  if Assigned(FTransform) then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is not configured');
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if (ComStatus < 0) and
    (Cardinal(ComStatus) <> Cardinal(RPC_E_CHANGED_MODE)) then
    CheckHResult(ComStatus, 'CoInitializeEx');
  FComInitialized := ComStatus >= 0;
  try
    CheckHResult(MFStartup(MF_VERSION, MFSTARTUP_FULL), 'MFStartup');
    FMediaFoundationStarted := True;
    CheckHResult(CoCreateInstance(CLSID_CMSH264EncoderMFT, nil,
      CLSCTX_INPROC_SERVER, IMFTransform, FTransform),
      'CoCreateInstance(CMSH264EncoderMFT)');
    CheckHResult(FTransform.GetAttributes(TransformAttributes),
      'Encoder IMFTransform.GetAttributes');
    CheckHResult(TransformAttributes.SetUINT32(MF_LOW_LATENCY, 1),
      'Encoder SetUINT32(MF_LOW_LATENCY)');
    InitializeMediaTypes;
    FOutputInfo := Default(TMftOutputStreamInfo);
    CheckHResult(FTransform.GetOutputStreamInfo(0, FOutputInfo),
      'IMFTransform.GetOutputStreamInfo');
    if FOutputInfo.Alignment <> 0 then
      raise EWindowsMediaFoundationEncoder.CreateFmt(
        'Unsupported H.264 output alignment: %d', [FOutputInfo.Alignment]);
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0),
      'MFT_MESSAGE_NOTIFY_BEGIN_STREAMING');
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0),
      'MFT_MESSAGE_NOTIFY_START_OF_STREAM');
    ProbeForcedKeyFrameSupport;
  except
    Reset;
    raise;
  end;
end;

procedure TWindowsMediaFoundationH264Encoder.ConvertBgraToNv12(
  const AFrame: TCaptureFrame; ADestination: PByte);
var
  Blue: Integer;
  Green: Integer;
  Pixel: PByte;
  Red: Integer;
  UValue: Integer;
  UvOffset: QWord;
  VValue: Integer;
  X: Cardinal;
  Y: Cardinal;
  YValue: Integer;
  BlockX: Cardinal;
  BlockY: Cardinal;
  SampleX: Cardinal;
  SampleY: Cardinal;
  SumBlue: Integer;
  SumGreen: Integer;
  SumRed: Integer;
begin
  for Y := 0 to AFrame.Height - 1 do
    for X := 0 to AFrame.Width - 1 do
    begin
      Pixel := @AFrame.Pixels[QWord(Y) * AFrame.Stride + QWord(X) * 4];
      Blue := Pixel[0];
      Green := Pixel[1];
      Red := Pixel[2];
      YValue := ((66 * Red + 129 * Green + 25 * Blue + 128) shr 8) + 16;
      ADestination[QWord(Y) * AFrame.Width + X] := ClampByte(YValue);
    end;

  UvOffset := QWord(AFrame.Width) * AFrame.Height;
  for BlockY := 0 to (AFrame.Height div 2) - 1 do
    for BlockX := 0 to (AFrame.Width div 2) - 1 do
    begin
      SumBlue := 0;
      SumGreen := 0;
      SumRed := 0;
      for SampleY := 0 to 1 do
        for SampleX := 0 to 1 do
        begin
          Pixel := @AFrame.Pixels[
            QWord(BlockY * 2 + SampleY) * AFrame.Stride +
            QWord(BlockX * 2 + SampleX) * 4];
          Inc(SumBlue, Pixel[0]);
          Inc(SumGreen, Pixel[1]);
          Inc(SumRed, Pixel[2]);
        end;
      Blue := SumBlue div 4;
      Green := SumGreen div 4;
      Red := SumRed div 4;
      UValue := ArithmeticShiftRight8(
        -38 * Red - 74 * Green + 112 * Blue + 128) + 128;
      VValue := ArithmeticShiftRight8(
        112 * Red - 94 * Green - 18 * Blue + 128) + 128;
      ADestination[UvOffset + QWord(BlockY) * AFrame.Width + BlockX * 2] :=
        ClampByte(UValue);
      ADestination[UvOffset + QWord(BlockY) * AFrame.Width + BlockX * 2 + 1] :=
        ClampByte(VValue);
    end;
end;

function TWindowsMediaFoundationH264Encoder.CreateInputSample(
  const AFrame: TCaptureFrame): IMFSample;
var
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  BufferSize: DWORD;
  Duration100Nanoseconds: Int64;
  MaximumLength: DWORD;
  CpuFrame: TCaptureFrame;
  Materialized: Boolean;
begin
  CpuFrame := AFrame;
  Materialized := Length(CpuFrame.Pixels) = 0;
  if Materialized then
    MaterializeCaptureFrame(CpuFrame);
  try
  if (CpuFrame.Width <> FConfiguration.Width) or
    (CpuFrame.Height <> FConfiguration.Height) then
    raise EWindowsMediaFoundationEncoder.Create(
      'Capture frame dimensions do not match the H.264 configuration');
  if CpuFrame.PixelFormat <> cpfBgra32 then
    raise EWindowsMediaFoundationEncoder.Create('H.264 input must be BGRA32');
  if CpuFrame.Stride < CpuFrame.Width * 4 then
    raise EWindowsMediaFoundationEncoder.Create('BGRA input stride is invalid');
  if QWord(Length(CpuFrame.Pixels)) <
    QWord(CpuFrame.Stride) * CpuFrame.Height then
    raise EWindowsMediaFoundationEncoder.Create('BGRA input buffer is truncated');

  BufferSize := FConfiguration.Width * FConfiguration.Height * 3 div 2;
  CheckHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
    'MFCreateMemoryBuffer(input)');
  BufferData := nil;
  MaximumLength := 0;
  CheckHResult(Buffer.Lock(BufferData, @MaximumLength, nil),
    'IMFMediaBuffer.Lock(input)');
  try
    if MaximumLength < BufferSize then
      raise EWindowsMediaFoundationEncoder.Create('NV12 input buffer is too small');
    ConvertBgraToNv12(CpuFrame, BufferData);
  finally
    CheckHResult(Buffer.Unlock, 'IMFMediaBuffer.Unlock(input)');
  end;
  CheckHResult(Buffer.SetCurrentLength(BufferSize),
    'IMFMediaBuffer.SetCurrentLength(input)');
  CheckHResult(MFCreateSample(Result), 'MFCreateSample(input)');
  CheckHResult(Result.AddBuffer(Buffer), 'IMFSample.AddBuffer(input)');
  CheckHResult(Result.SetSampleTime(
    Int64(CpuFrame.TimestampMilliseconds) * 10000),
    'IMFSample.SetSampleTime(input)');
  Duration100Nanoseconds :=
    (Int64(FConfiguration.FramesPerSecondDenominator) * 10000000) div
    FConfiguration.FramesPerSecondNumerator;
  CheckHResult(Result.SetSampleDuration(Duration100Nanoseconds),
    'IMFSample.SetSampleDuration(input)');
  finally
    if Materialized then
      ClearCaptureFrame(CpuFrame);
  end;
end;

procedure TWindowsMediaFoundationH264Encoder.SendPacket(ASample: IMFSample;
  const APacketSink: IEncodedVideoPacketSink);
var
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  CleanPoint: DWORD;
  CurrentLength: DWORD;
  Duration: Int64;
  Packet: TEncodedVideoPacket;
  SampleTime: Int64;
begin
  CheckHResult(ASample.ConvertToContiguousBuffer(Buffer),
    'IMFSample.ConvertToContiguousBuffer(output)');
  CheckHResult(Buffer.GetCurrentLength(CurrentLength),
    'IMFMediaBuffer.GetCurrentLength(output)');
  if CurrentLength = 0 then
    Exit;
  BufferData := nil;
  CheckHResult(Buffer.Lock(BufferData, nil, nil), 'IMFMediaBuffer.Lock(output)');
  Packet := Default(TEncodedVideoPacket);
  try
    Packet.Codec := vcH264;
    SetLength(Packet.Data, CurrentLength);
    Move(BufferData^, Packet.Data[0], CurrentLength);
    SampleTime := 0;
    if ASample.GetSampleTime(SampleTime) >= 0 then
      Packet.TimestampMilliseconds := QWord(SampleTime div 10000);
    Duration := 0;
    if ASample.GetSampleDuration(Duration) >= 0 then
      Packet.DurationMilliseconds := Cardinal(Duration div 10000);
    CleanPoint := 0;
    if (ASample.GetUINT32(MFSampleExtension_CleanPoint, CleanPoint) >= 0) and
      (CleanPoint <> 0) then
      Include(Packet.Flags, vpfKeyFrame);
    APacketSink.ConsumePacket(Packet);
  finally
    CheckHResult(Buffer.Unlock, 'IMFMediaBuffer.Unlock(output)');
    ClearEncodedVideoPacket(Packet);
  end;
end;

function TWindowsMediaFoundationH264Encoder.PullOutput(
  const APacketSink: IEncodedVideoPacketSink): Boolean;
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
      BufferSize := FConfiguration.Width * FConfiguration.Height * 4;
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
  CheckHResult(TransformStatus, 'IMFTransform.ProcessOutput');
  if TransformProvidesSample then
  begin
    if not Assigned(OutputData.Sample) then
      raise EWindowsMediaFoundationEncoder.Create(
        'H.264 transform returned no output sample');
    Pointer(OutputSample) := OutputData.Sample;
    OutputData.Sample := nil;
  end;
  SendPacket(OutputSample, APacketSink);
  Result := True;
end;

procedure TWindowsMediaFoundationH264Encoder.EncodeFrame(
  const AFrame: TCaptureFrame; const APacketSink: IEncodedVideoPacketSink);
var
  InputSample: IMFSample;
  Status: HRESULT;
begin
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Encoded packet sink is required');
  if FDrained then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is already drained');
  EnsureInitialized;
  ApplyPendingBitrate;
  ApplyPendingKeyFrame;
  InputSample := CreateInputSample(AFrame);
  Status := FTransform.ProcessInput(0, InputSample, 0);
  if IsMediaFoundationResult(Status, MF_E_NOTACCEPTING_VALUE) then
  begin
    while PullOutput(APacketSink) do
      ;
    Status := FTransform.ProcessInput(0, InputSample, 0);
  end;
  CheckHResult(Status, 'IMFTransform.ProcessInput');
  while PullOutput(APacketSink) do
    ;
end;

procedure TWindowsMediaFoundationH264Encoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
var
  EndPacket: TEncodedVideoPacket;
begin
  if FDrained then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is not configured');
  if Assigned(FTransform) then
  begin
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0),
      'MFT_MESSAGE_NOTIFY_END_OF_STREAM');
    CheckHResult(FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0),
      'MFT_MESSAGE_COMMAND_DRAIN');
    while PullOutput(APacketSink) do
      ;
  end;
  EndPacket := Default(TEncodedVideoPacket);
  try
    EndPacket.Codec := vcH264;
    EndPacket.Flags := [vpfEndOfStream];
    APacketSink.ConsumePacket(EndPacket);
  finally
    ClearEncodedVideoPacket(EndPacket);
  end;
  FDrained := True;
end;

procedure TWindowsMediaFoundationH264Encoder.Reset;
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
  { The next transform is probed again: a software fallback may not offer the
    same dynamic properties as the hardware MFT it replaces. }
  EnterCriticalSection(FKeyFrameLock);
  try
    FForcedKeyFrameProbed := False;
    FForcedKeyFrameSupported := False;
    FKeyFramePending := False;
    FDynamicBitrateProbed := False;
    FDynamicBitrateSupported := False;
    FPendingBitrateBitsPerSecond := 0;
  finally
    LeaveCriticalSection(FKeyFrameLock);
  end;
end;

function TWindowsMediaFoundationH264Encoder.ProbeAvailability(
  out AError: string): Boolean;
var
  Configuration: TVideoEncoderConfiguration;
begin
  { Probe a separate instance on its owner thread. Configure alone is lazy;
    EnsureInitialized also checks activation, media types and stream startup.
    The hardware subclass supplies its existing native initialization path. }
  AError := '';
  Result := False;
  Configuration := Default(TVideoEncoderConfiguration);
  Configuration.Codec := vcH264;
  Configuration.Width := 320;
  Configuration.Height := 240;
  Configuration.FramesPerSecondNumerator := 30;
  Configuration.FramesPerSecondDenominator := 1;
  Configuration.TargetBitrateBitsPerSecond := 2000000;
  try
    try
      Configure(Configuration);
      EnsureInitialized;
      Result := Assigned(FTransform);
    finally
      Reset;
    end;
  except
    on E: Exception do
    begin
      AError := E.Message;
      Result := False;
    end;
  end;
end;

function TWindowsMediaFoundationH264Encoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

end.
