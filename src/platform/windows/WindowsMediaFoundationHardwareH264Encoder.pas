unit WindowsMediaFoundationHardwareH264Encoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  D3D11DxgiMinimal,
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf,
  MediaFoundationMinimal,
  WindowsMediaFoundationCodecApi,
  WindowsD3D11VideoProcessor,
  WindowsMediaFoundationH264Encoder,
  Windows;

type
  TWindowsMediaFoundationHardwareH264Encoder = class(
    TWindowsMediaFoundationH264Encoder, IVideoEncoderOutputPump)
  private
    FActivate: IMFActivate;
    FCodecConfiguration: TH264RealtimeCodecConfiguration;
    FCodecConfigurationSummary: string;
    FConverter: TWindowsD3D11Nv12Converter;
    FConverterWidth: Cardinal;
    FConverterHeight: Cardinal;
    FDrainComplete: Boolean;
    FEventGenerator: IMFMediaEventGenerator;
    FNeedInputCredits: Cardinal;
    FOutstandingFrames: QWord;
    FGpuConversionDisabled: Boolean;
    FGpuConversionFailure: string;
    FInitialGpuSurface: ID3D11CaptureFrameSurfaceAccess;
    function GetNextEvent(AWait: Boolean; out AEventType: DWORD): Boolean;
    procedure HandleEvent(AEventType: DWORD;
      const APacketSink: IEncodedVideoPacketSink);
    procedure WaitForInput(const APacketSink: IEncodedVideoPacketSink);
  protected
    function CreateInputSample(const AFrame: TCaptureFrame): IMFSample; override;
    procedure EnsureInitialized; override;
    function PullOutput(const APacketSink: IEncodedVideoPacketSink): Boolean; override;
  public
    destructor Destroy; override;
    function PumpOutput(const APacketSink: IEncodedVideoPacketSink): Boolean;
    function EncoderName: string; override;
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink); override;
    procedure Drain(const APacketSink: IEncodedVideoPacketSink); override;
    procedure Reset; override;
  end;

implementation

uses
  ActiveX,
  SysUtils,
  WindowsMediaFoundationEncoderDiscovery;

const
  EVENT_WAIT_TIMEOUT_MS = 3000;

procedure CheckHardwareHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EWindowsMediaFoundationEncoder.CreateFmt('%s failed: 0x%.8x',
      [AOperation, Cardinal(AResult)]);
end;

destructor TWindowsMediaFoundationHardwareH264Encoder.Destroy;
begin
  try
    Reset;
  except
    { Destruction must not propagate a driver or Media Foundation failure. }
  end;
  { Reset deliberately keeps a compatible GPU converter alive so a bitrate
    change does not fall back to the expensive CPU BGRA-to-NV12 path. The
    object is finally released when the encoder itself is destroyed. }
  FreeAndNil(FConverter);
  inherited Destroy;
end;

function TWindowsMediaFoundationHardwareH264Encoder.EncoderName: string;
begin
  Result := 'Windows Media Foundation H.264 hardware encoder';
  if Assigned(FConverter) then
    Result := Result + ' + D3D11 BGRA-to-NV12 DXGI input'
  else if FGpuConversionDisabled and (FGpuConversionFailure <> '') then
    Result := Result + ' + CPU color conversion fallback: ' +
      FGpuConversionFailure;
  if FCodecConfigurationSummary <> '' then
    Result := Result + ' (' + FCodecConfigurationSummary + ')';
end;

procedure TWindowsMediaFoundationHardwareH264Encoder.EnsureInitialized;
var
  AsyncValue: DWORD;
  ComStatus: HRESULT;
  ErrorText: string;
  Manager: IMFDXGIDeviceManager;
  Status: HRESULT;
  TransformAttributes: IMFAttributes;
begin
  if Assigned(FTransform) then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is not configured');
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if (ComStatus < 0) and
    (Cardinal(ComStatus) <> Cardinal(RPC_E_CHANGED_MODE)) then
    CheckHardwareHResult(ComStatus, 'CoInitializeEx');
  FComInitialized := ComStatus >= 0;
  try
    CheckHardwareHResult(MFStartup(MF_VERSION, MFSTARTUP_FULL), 'MFStartup');
    FMediaFoundationStarted := True;
    if not TryActivateFirstHardwareH264Encoder(FActivate, FTransform,
      ErrorText) then
      raise EWindowsMediaFoundationEncoder.Create(ErrorText);
    CheckHardwareHResult(FTransform.GetAttributes(TransformAttributes),
      'Hardware encoder IMFTransform.GetAttributes');
    AsyncValue := 0;
    CheckHardwareHResult(TransformAttributes.GetUINT32(MF_TRANSFORM_ASYNC,
      AsyncValue), 'Hardware encoder GetUINT32(MF_TRANSFORM_ASYNC)');
    if AsyncValue = 0 then
      raise EWindowsMediaFoundationEncoder.Create(
        'Hardware H.264 encoder is not asynchronous');
    CheckHardwareHResult(TransformAttributes.SetUINT32(
      MF_TRANSFORM_ASYNC_UNLOCK, 1),
      'Hardware encoder SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK)');
    CheckHardwareHResult(TransformAttributes.SetUINT32(MF_LOW_LATENCY, 1),
      'Hardware encoder SetUINT32(MF_LOW_LATENCY)');
    if not ConfigureH264EncoderForRealtime(FTransform,
      FCodecConfiguration) then
      raise EWindowsMediaFoundationEncoder.Create(
        'Hardware H.264 encoder cannot guarantee low latency: ' +
        DescribeH264RealtimeCodecConfiguration(FCodecConfiguration));
    FCodecConfigurationSummary := DescribeH264RealtimeCodecConfiguration(
      FCodecConfiguration);
    { A bitrate-only reset leaves the converter alive. Reuse it when the
      geometry is unchanged; a resolution change requires a new processor. }
    if Assigned(FConverter) and
      ((FConverterWidth <> FConfiguration.Width) or
      (FConverterHeight <> FConfiguration.Height)) then
      FreeAndNil(FConverter);
    if Assigned(FConverter) and (not FGpuConversionDisabled) then
    begin
      try
        Manager := FConverter.DeviceManager;
        Status := FTransform.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
          PtrUInt(Pointer(Manager)));
        if Status < 0 then
          raise EWindowsD3D11VideoProcessor.CreateFmt(
            'encoder rejected preserved D3D11 device manager: 0x%.8x',
            [Cardinal(Status)]);
      except
        on E: Exception do
        begin
          FreeAndNil(FConverter);
          FGpuConversionFailure := E.Message;
        end;
      end;
    end;
    if (not Assigned(FConverter)) and Assigned(FInitialGpuSurface) and
      (not FGpuConversionDisabled) then
    begin
      try
        FConverter := TWindowsD3D11Nv12Converter.Create(
          FInitialGpuSurface.GetD3D11Device,
          FInitialGpuSurface.GetD3D11Context, FConfiguration.Width,
          FConfiguration.Height, FConfiguration.FramesPerSecondNumerator,
          FConfiguration.FramesPerSecondDenominator);
        FConverterWidth := FConfiguration.Width;
        FConverterHeight := FConfiguration.Height;
        Manager := FConverter.DeviceManager;
        Status := FTransform.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
          PtrUInt(Pointer(Manager)));
        if Status < 0 then
          raise EWindowsD3D11VideoProcessor.CreateFmt(
            'encoder rejected D3D11 device manager: 0x%.8x',
            [Cardinal(Status)]);
      except
        on E: Exception do
        begin
          FreeAndNil(FConverter);
          FGpuConversionDisabled := True;
          FGpuConversionFailure := E.Message;
        end;
      end;
    end;
    FInitialGpuSurface := nil;
    InitializeMediaTypes;
    FOutputInfo := Default(TMftOutputStreamInfo);
    CheckHardwareHResult(FTransform.GetOutputStreamInfo(0, FOutputInfo),
      'Hardware encoder IMFTransform.GetOutputStreamInfo');
    if FOutputInfo.Alignment <> 0 then
      raise EWindowsMediaFoundationEncoder.CreateFmt(
        'Unsupported hardware H.264 output alignment: %d',
        [FOutputInfo.Alignment]);
    CheckHardwareHResult(FTransform.QueryInterface(IMFMediaEventGenerator,
      FEventGenerator), 'Hardware encoder IMFMediaEventGenerator');
    CheckHardwareHResult(FTransform.ProcessMessage(
      MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0),
      'Hardware encoder MFT_MESSAGE_NOTIFY_BEGIN_STREAMING');
    CheckHardwareHResult(FTransform.ProcessMessage(
      MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0),
      'Hardware encoder MFT_MESSAGE_NOTIFY_START_OF_STREAM');
    FNeedInputCredits := 0;
    FDrainComplete := False;
    ProbeForcedKeyFrameSupport;
  except
    Reset;
    raise;
  end;
end;

function TWindowsMediaFoundationHardwareH264Encoder.CreateInputSample(
  const AFrame: TCaptureFrame): IMFSample;
var
  Buffer: IMFMediaBuffer;
  Duration100Nanoseconds: Int64;
  GpuSurface: ID3D11CaptureFrameSurfaceAccess;
begin
  if Assigned(FConverter) and Assigned(AFrame.Surface) and
    Supports(AFrame.Surface, ID3D11CaptureFrameSurfaceAccess, GpuSurface) then
  begin
    try
      if (AFrame.Width <> FConfiguration.Width) or
        (AFrame.Height <> FConfiguration.Height) or
        (AFrame.PixelFormat <> cpfBgra32) then
        raise EWindowsD3D11VideoProcessor.Create(
          'capture frame does not match the D3D11 encoder input');
      Buffer := FConverter.ConvertToNv12Buffer(GpuSurface.GetD3D11Texture);
      CheckHardwareHResult(MFCreateSample(Result),
        'Hardware encoder MFCreateSample(DXGI input)');
      CheckHardwareHResult(Result.AddBuffer(Buffer),
        'Hardware encoder IMFSample.AddBuffer(DXGI input)');
      CheckHardwareHResult(Result.SetSampleTime(
        Int64(AFrame.TimestampMilliseconds) * 10000),
        'Hardware encoder IMFSample.SetSampleTime(DXGI input)');
      Duration100Nanoseconds :=
        (Int64(FConfiguration.FramesPerSecondDenominator) * 10000000) div
        FConfiguration.FramesPerSecondNumerator;
      CheckHardwareHResult(Result.SetSampleDuration(Duration100Nanoseconds),
        'Hardware encoder IMFSample.SetSampleDuration(DXGI input)');
      Exit;
    except
      on E: EWindowsD3D11VideoProcessor do
      begin
        FGpuConversionDisabled := True;
        FGpuConversionFailure := E.Message;
        FreeAndNil(FConverter);
      end;
    end;
  end;
  Result := inherited CreateInputSample(AFrame);
end;

function TWindowsMediaFoundationHardwareH264Encoder.GetNextEvent(
  AWait: Boolean; out AEventType: DWORD): Boolean;
var
  Deadline: QWord;
  EventStatus: HRESULT;
  MediaEvent: IMFMediaEvent;
  Status: HRESULT;
begin
  Result := False;
  AEventType := ME_TRANSFORM_UNKNOWN;
  Deadline := GetTickCount64 + EVENT_WAIT_TIMEOUT_MS;
  repeat
    MediaEvent := nil;
    Status := FEventGenerator.GetEvent(MF_EVENT_FLAG_NO_WAIT, MediaEvent);
    if Status >= 0 then
    begin
      CheckHardwareHResult(MediaEvent.GetStatus(EventStatus),
        'Hardware encoder IMFMediaEvent.GetStatus');
      CheckHardwareHResult(EventStatus, 'Hardware encoder asynchronous event');
      CheckHardwareHResult(MediaEvent.GetType(AEventType),
        'Hardware encoder IMFMediaEvent.GetType');
      Exit(True);
    end;
    if not IsMediaFoundationResult(Status, MF_E_NO_EVENTS_AVAILABLE_VALUE) then
      CheckHardwareHResult(Status, 'Hardware encoder IMFMediaEventGenerator.GetEvent');
    if not AWait then
      Exit(False);
    Sleep(1);
  until GetTickCount64 >= Deadline;
  raise EWindowsMediaFoundationEncoder.Create(
    'Hardware H.264 encoder event wait timed out');
end;

procedure TWindowsMediaFoundationHardwareH264Encoder.HandleEvent(
  AEventType: DWORD; const APacketSink: IEncodedVideoPacketSink);
begin
  case AEventType of
    ME_TRANSFORM_NEED_INPUT:
      Inc(FNeedInputCredits);
    ME_TRANSFORM_HAVE_OUTPUT:
      PullOutput(APacketSink);
    ME_TRANSFORM_DRAIN_COMPLETE:
      FDrainComplete := True;
  end;
end;

procedure TWindowsMediaFoundationHardwareH264Encoder.WaitForInput(
  const APacketSink: IEncodedVideoPacketSink);
var
  EventType: DWORD;
begin
  while FNeedInputCredits = 0 do
  begin
    GetNextEvent(True, EventType);
    HandleEvent(EventType, APacketSink);
  end;
end;

function TWindowsMediaFoundationHardwareH264Encoder.PullOutput(
  const APacketSink: IEncodedVideoPacketSink): Boolean;
var
  Buffer: IMFMediaBuffer;
  BufferSize: DWORD;
  OutputData: TMftOutputDataBuffer;
  OutputSample: IMFSample;
  RevisedOutputType: IMFMediaType;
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
    CheckHardwareHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
      'Hardware encoder MFCreateMemoryBuffer(output)');
    CheckHardwareHResult(MFCreateSample(OutputSample),
      'Hardware encoder MFCreateSample(output)');
    CheckHardwareHResult(OutputSample.AddBuffer(Buffer),
      'Hardware encoder IMFSample.AddBuffer(output)');
    OutputData.Sample := Pointer(OutputSample);
  end;
  Status := 0;
  TransformStatus := FTransform.ProcessOutput(0, 1, OutputData, Status);
  if IsMediaFoundationResult(TransformStatus,
    MF_E_TRANSFORM_STREAM_CHANGE_VALUE) then
  begin
    CheckHardwareHResult(FTransform.GetOutputAvailableType(0, 0,
      RevisedOutputType), 'Hardware encoder GetOutputAvailableType');
    CheckHardwareHResult(FTransform.SetOutputType(0, RevisedOutputType, 0),
      'Hardware encoder SetOutputType(stream change)');
    FOutputInfo := Default(TMftOutputStreamInfo);
    CheckHardwareHResult(FTransform.GetOutputStreamInfo(0, FOutputInfo),
      'Hardware encoder GetOutputStreamInfo(stream change)');
    Exit(False);
  end;
  CheckHardwareHResult(TransformStatus, 'Hardware encoder ProcessOutput');
  if TransformProvidesSample then
  begin
    if OutputData.Sample = nil then
      raise EWindowsMediaFoundationEncoder.Create(
        'Hardware H.264 transform returned no output sample');
    Pointer(OutputSample) := OutputData.Sample;
    OutputData.Sample := nil;
  end;
  SendPacket(OutputSample, APacketSink);
  if FOutstandingFrames > 0 then Dec(FOutstandingFrames);
  Result := True;
end;

procedure TWindowsMediaFoundationHardwareH264Encoder.EncodeFrame(
  const AFrame: TCaptureFrame; const APacketSink: IEncodedVideoPacketSink);
var
  InputSample: IMFSample;
begin
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Encoded packet sink is required');
  if FDrained then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is already drained');
  if (not Assigned(FTransform)) and (not FGpuConversionDisabled) and
    Assigned(AFrame.Surface) then
    Supports(AFrame.Surface, ID3D11CaptureFrameSurfaceAccess,
      FInitialGpuSurface);
  EnsureInitialized;
  WaitForInput(APacketSink);
  Dec(FNeedInputCredits);
  ApplyPendingBitrate;
  ApplyPendingKeyFrame;
  InputSample := CreateInputSample(AFrame);
  CheckHardwareHResult(FTransform.ProcessInput(0, InputSample, 0),
    'Hardware encoder ProcessInput');
  Inc(FOutstandingFrames);
  PumpOutput(APacketSink);
end;

function TWindowsMediaFoundationHardwareH264Encoder.PumpOutput(
  const APacketSink: IEncodedVideoPacketSink): Boolean;
var
  EventType: DWORD;
  EventCount: Integer;
  Started: QWord;
begin
  Result := False;
  if not Assigned(FEventGenerator) or FDrained then Exit;
  if not Assigned(APacketSink) then
    raise EArgumentNilException.Create('Encoded packet sink is required');
  Started := GetTickCount64;
  EventCount := 0;
  { Bound event processing between driver calls. A driver call itself cannot
    be preempted here. Never call ProcessOutput without HAVE_OUTPUT credit. }
  while (EventCount < 32) and (GetTickCount64 - Started < 4) and
    GetNextEvent(False, EventType) do
  begin
    HandleEvent(EventType, APacketSink);
    Inc(EventCount);
  end;
  Result := FOutstandingFrames > 0;
end;

procedure TWindowsMediaFoundationHardwareH264Encoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
var
  EndPacket: TEncodedVideoPacket;
  EventType: DWORD;
begin
  if FDrained then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationEncoder.Create('H.264 encoder is not configured');
  if Assigned(FTransform) then
  begin
    CheckHardwareHResult(FTransform.ProcessMessage(
      MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0),
      'Hardware encoder MFT_MESSAGE_NOTIFY_END_OF_STREAM');
    CheckHardwareHResult(FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0),
      'Hardware encoder MFT_MESSAGE_COMMAND_DRAIN');
    FDrainComplete := False;
    while not FDrainComplete do
    begin
      GetNextEvent(True, EventType);
      HandleEvent(EventType, APacketSink);
    end;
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

procedure TWindowsMediaFoundationHardwareH264Encoder.Reset;
begin
  if Assigned(FTransform) then
  begin
    FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
  end;
  FEventGenerator := nil;
  FTransform := nil;
  FInitialGpuSurface := nil;
  if Assigned(FActivate) then
  begin
    FActivate.ShutdownObject;
    FActivate := nil;
  end;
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
  FDrainComplete := False;
  FOutstandingFrames := 0;
  FNeedInputCredits := 0;
  FCodecConfiguration := Default(TH264RealtimeCodecConfiguration);
  FCodecConfigurationSummary := '';
  FGpuConversionDisabled := False;
  FGpuConversionFailure := '';
end;

end.
