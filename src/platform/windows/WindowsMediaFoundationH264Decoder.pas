unit WindowsMediaFoundationH264Decoder;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  D3D11DxgiMinimal,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  MediaFoundationMinimal,
  SysUtils,
  WindowsH264Bitstream,
  Windows;

type
  EWindowsMediaFoundationDecoder = class(EVideoDecoder);

  { Whether the decoder that produced a frame is still there.

    A decoded frame keeps its picture on the GPU and hands out a surface that
    reads it back on demand. That surface holds Media Foundation and Direct3D
    interfaces, and it can easily outlive the decoder: the assistant's window
    keeps the last decoded frame to redraw from, and a session ends without
    asking it to let go first.

    Reset then calls MFShutdown, and every one of those interfaces becomes
    undefined to use. That is not a theory - it is what the assistant did at
    the end of most sessions, twice in mfplat.dll and once in Materialize
    itself, logged as an access violation nobody saw because the fault handler
    caught it and the session was over anyway.

    So the decoder and its surfaces share one of these. Reset retires it
    before shutting anything down, and a retired surface refuses to touch
    Media Foundation rather than finding out what is left of it. The lock is
    the other half: a readback already running on another thread finishes
    before the shutdown proceeds, instead of having the platform pulled out
    from under it. }
  IDecoderLifetime = interface
    ['{2B5E9D14-7A63-4C08-9E5F-0D1A7C4B3E62}']
    { False once the decoder has gone. Held under the lock, so a caller that
      is given True may go on to use the interfaces it protects. }
    function Enter: Boolean;
    procedure Leave;
    { Waits for anything inside, then refuses everyone after. }
    procedure Retire;
  end;

  TDecoderLifetime = class(TInterfacedObject, IDecoderLifetime)
  private
    FLock: TRTLCriticalSection;
    FRetired: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function Enter: Boolean;
    procedure Leave;
    procedure Retire;
  end;

  TWindowsMediaFoundationH264Decoder = class(TInterfacedObject, IVideoDecoder)
  private
    FComInitialized: Boolean;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FDeviceManager: IMFDXGIDeviceManager;
    FDrained: Boolean;
    FHardwareAccelerationActive: Boolean;
    FHardwareAccelerationFailure: string;
    FLifetime: IDecoderLifetime;
    FMediaFoundationStarted: Boolean;
    FOutputInfo: TMftOutputStreamInfo;
    FParameterSets: TBytes;
    FPreferHardware: Boolean;
    { Presentation times submitted with each packet, in order. The Media
      Foundation decoder restarts its own output clock after a reconfiguration
      and then reports times from zero again, so the input times are carried
      through instead. This is only correct while decode order equals
      presentation order, which holds here because the encoder disables
      B-frames (CODECAPI_AVEncMPVDefaultBPictureCount = 0). }
    FPendingTimestamps: array of QWord;
    FPendingTimestampCount: Integer;
    FTransform: IMFTransform;
    procedure PushPendingTimestamp(ATimestampMilliseconds: QWord);
    function PopPendingTimestamp(out ATimestampMilliseconds: QWord): Boolean;
    procedure ClearPendingTimestamps;
    function CreateInputSample(const APacket: TEncodedVideoPacket): IMFSample;
    procedure EnsureInitialized;
    procedure InitializeMediaTypes;
    { Negotiates only the output type. A decoder reports a stream change to
      renegotiate its output; re-setting the input type at that point resets
      the transform and discards the frames it had already accepted, so the
      two must stay separable. }
    procedure NegotiateOutputType;
    function PullOutput(const AFrameSink: IDecodedVideoFrameSink): Boolean;
    procedure SendFrame(ASample: IMFSample;
      const AFrameSink: IDecodedVideoFrameSink);
  public
    constructor Create(APreferHardware: Boolean = True);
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
  IID_ID3D11Texture2D: TGUID = '{6F15AAF2-D208-4E89-9AB4-489535D34F9C}';

type
  TWindowsDecodedD3D11Surface = class(TInterfacedObject,
    IDecodedVideoFrameSurface, ID3D11DecodedFrameSurfaceAccess)
  private
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FHeight: Cardinal;
    FLifetime: IDecoderLifetime;
    FSample: IMFSample;
    FSubresourceIndex: Cardinal;
    FTexture: ID3D11Texture2D;
    FWidth: Cardinal;
  public
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D;
      const ASample: IMFSample; ASubresourceIndex, AWidth, AHeight: Cardinal;
      const ALifetime: IDecoderLifetime);
    function BackendName: string;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11SubresourceIndex: Cardinal;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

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

procedure ConvertNv12ToBgra(ABufferData: PByte; ARowPitch, AWidth,
  AHeight: Cardinal; out APixels: TBytes; out AStride: Cardinal);
var
  Blue: Integer;
  Green: Integer;
  OutputOffset: QWord;
  Red: Integer;
  UValue: Integer;
  UvBase: PByte;
  VValue: Integer;
  X: Cardinal;
  Y: Cardinal;
  YValue: Integer;
begin
  if not Assigned(ABufferData) then
    raise EWindowsMediaFoundationDecoder.Create('NV12 data is unavailable');
  if ARowPitch < AWidth then
    raise EWindowsMediaFoundationDecoder.Create('NV12 row pitch is too small');
  AStride := AWidth * 4;
  SetLength(APixels, QWord(AStride) * AHeight);
  UvBase := ABufferData + QWord(ARowPitch) * AHeight;
  for Y := 0 to AHeight - 1 do
    for X := 0 to AWidth - 1 do
    begin
      YValue := Integer(ABufferData[QWord(Y) * ARowPitch + X]) - 16;
      UValue := Integer(UvBase[QWord(Y div 2) * ARowPitch +
        (X and not 1)]) - 128;
      VValue := Integer(UvBase[QWord(Y div 2) * ARowPitch +
        (X and not 1) + 1]) - 128;
      if YValue < 0 then
        YValue := 0;
      Blue := (298 * YValue + 516 * UValue + 128) shr 8;
      Green := (298 * YValue - 100 * UValue - 208 * VValue + 128) shr 8;
      Red := (298 * YValue + 409 * VValue + 128) shr 8;
      OutputOffset := QWord(Y) * AStride + QWord(X) * 4;
      APixels[OutputOffset] := ClampByte(Blue);
      APixels[OutputOffset + 1] := ClampByte(Green);
      APixels[OutputOffset + 2] := ClampByte(Red);
      APixels[OutputOffset + 3] := $FF;
    end;
end;

constructor TDecoderLifetime.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TDecoderLifetime.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TDecoderLifetime.Enter: Boolean;
begin
  EnterCriticalSection(FLock);
  Result := not FRetired;
  { Held on the way out only when the answer is yes, so that a caller which
    may proceed is the one holding the lock while it does. }
  if not Result then
    LeaveCriticalSection(FLock);
end;

procedure TDecoderLifetime.Leave;
begin
  LeaveCriticalSection(FLock);
end;

procedure TDecoderLifetime.Retire;
begin
  EnterCriticalSection(FLock);
  try
    FRetired := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

constructor TWindowsDecodedD3D11Surface.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D;
  const ASample: IMFSample; ASubresourceIndex, AWidth, AHeight: Cardinal;
  const ALifetime: IDecoderLifetime);
begin
  inherited Create;
  FLifetime := ALifetime;
  FDevice := ADevice;
  FContext := AContext;
  FTexture := ATexture;
  FSample := ASample;
  FSubresourceIndex := ASubresourceIndex;
  FWidth := AWidth;
  FHeight := AHeight;
end;

function TWindowsDecodedD3D11Surface.BackendName: string;
begin
  Result := 'Media Foundation DXVA/D3D11 NV12 surface';
end;

function TWindowsDecodedD3D11Surface.GetD3D11Context: ID3D11DeviceContext;
begin
  Result := FContext;
end;

function TWindowsDecodedD3D11Surface.GetD3D11Device: ID3D11Device;
begin
  Result := FDevice;
end;

function TWindowsDecodedD3D11Surface.GetD3D11SubresourceIndex: Cardinal;
begin
  Result := FSubresourceIndex;
end;

function TWindowsDecodedD3D11Surface.GetD3D11Texture: ID3D11Texture2D;
begin
  Result := FTexture;
end;

procedure TWindowsDecodedD3D11Surface.Materialize(out APixels: TBytes;
  out AStride: Cardinal);
var
  Desc: TD3D11Texture2DDesc;
  Mapped: TD3D11MappedSubresource;
  SourceResource: ID3D11Resource;
  StagingResource: ID3D11Resource;
  StagingTexture: ID3D11Texture2D;
begin
  APixels := nil;
  AStride := 0;
  { Asked before anything is touched. Everything below reaches into Media
    Foundation and Direct3D objects that the decoder's shutdown makes
    undefined, and this frame can outlive that shutdown by a whole timer
    tick. }
  if Assigned(FLifetime) and not FLifetime.Enter then
    raise EWindowsMediaFoundationDecoder.Create(
      'The decoder that produced this frame has gone');
  try
  Desc := Default(TD3D11Texture2DDesc);
  FTexture.GetDesc(Desc);
  Desc.Usage := D3D11_USAGE_STAGING;
  Desc.BindFlags := 0;
  Desc.CPUAccessFlags := D3D11_CPU_ACCESS_READ;
  Desc.MiscFlags := 0;
  { A DXVA decoder hands out one slice of a texture array, and copying the
    whole array into a staging texture of the same shape is what this used to
    attempt. Drivers reject it: CreateTexture2D returned E_INVALIDARG
    (0x80070057) on Intel UHD, so the readback never worked at all on the
    hardware decode path. Nothing noticed for as long as an accelerated
    presenter was always available to consume the surface directly; the moment
    a Remote Desktop session stopped building one, every frame took this route
    and the assistant died on the first one.

    Stage a single slice instead and copy only the one that was decoded. It is
    also far less memory: a decoder array is typically sixteen to twenty
    slices, of which nineteen were being copied to be thrown away. }
  Desc.MipLevels := 1;
  Desc.ArraySize := 1;
  CheckHResult(FDevice.CreateTexture2D(Desc, nil, StagingTexture),
    'ID3D11Device.CreateTexture2D(NV12 staging)');
  SourceResource := FTexture;
  StagingResource := StagingTexture;
  FContext.CopySubresourceRegion(StagingResource, 0, 0, 0, 0, SourceResource,
    FSubresourceIndex, nil);
  Mapped := Default(TD3D11MappedSubresource);
  CheckHResult(FContext.Map(StagingResource, 0, D3D11_MAP_READ, 0, Mapped),
    'ID3D11DeviceContext.Map(NV12 staging)');
  try
    ConvertNv12ToBgra(Mapped.Data, Mapped.RowPitch, FWidth, FHeight,
      APixels, AStride);
  finally
    FContext.Unmap(StagingResource, 0);
  end;
  finally
    if Assigned(FLifetime) then
      FLifetime.Leave;
  end;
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

constructor TWindowsMediaFoundationH264Decoder.Create(
  APreferHardware: Boolean);
begin
  inherited Create;
  FPreferHardware := APreferHardware;
end;

function TWindowsMediaFoundationH264Decoder.DecoderName: string;
begin
  if FHardwareAccelerationActive then
    Result := 'Windows Media Foundation H.264 DXVA/D3D11 decoder'
  else if FHardwareAccelerationFailure <> '' then
    Result := 'Windows Media Foundation H.264 CPU decoder (D3D11 fallback: ' +
      FHardwareAccelerationFailure + ')'
  else
    Result := 'Windows Media Foundation H.264 decoder (initializing)';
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
  NegotiateOutputType;
end;

procedure TWindowsMediaFoundationH264Decoder.NegotiateOutputType;
var
  OutputIndex: Cardinal;
  OutputSubtype: TGUID;
  OutputType: IMFMediaType;
  Status: HRESULT;
begin
  if FHardwareAccelerationActive then
  begin
    OutputIndex := 0;
    repeat
      OutputType := nil;
      Status := FTransform.GetOutputAvailableType(0, OutputIndex, OutputType);
      if Status < 0 then
        Break;
      if (OutputType.GetGUID(MF_MT_SUBTYPE, OutputSubtype) >= 0) and
        IsEqualGUID(OutputSubtype, MFVideoFormat_NV12) then
      begin
        CheckHResult(OutputType.SetUINT32(MF_MT_INTERLACE_MODE,
          MFVideoInterlace_Progressive),
          'DXVA output SetUINT32(MF_MT_INTERLACE_MODE)');
        CheckHResult(OutputType.SetUINT64(MF_MT_FRAME_SIZE,
          PackRatio(FConfiguration.Width, FConfiguration.Height)),
          'DXVA output SetUINT64(MF_MT_FRAME_SIZE)');
        CheckHResult(OutputType.SetUINT64(MF_MT_FRAME_RATE,
          PackRatio(FConfiguration.FramesPerSecondNumerator,
          FConfiguration.FramesPerSecondDenominator)),
          'DXVA output SetUINT64(MF_MT_FRAME_RATE)');
        CheckHResult(FTransform.SetOutputType(0, OutputType, 0),
          'IMFTransform.SetOutputType(DXVA NV12)');
        Exit;
      end;
      Inc(OutputIndex);
    until OutputIndex = 32;
    raise EWindowsMediaFoundationDecoder.Create(
      'The D3D11-aware H.264 decoder exposes no NV12 output type');
  end;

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
  FeatureLevel: TD3DFeatureLevel;
  Multithread: ID3D10Multithread;
  ResetToken: Cardinal;
  Status: HRESULT;
  TransformAttributes: IMFAttributes;
begin
  if Assigned(FTransform) then
    Exit;
  if not FConfigured then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder is not configured');
  if not Assigned(FLifetime) then
    FLifetime := TDecoderLifetime.Create;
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
    try
      if not FPreferHardware then
        raise EWindowsMediaFoundationDecoder.Create(
          'hardware decode disabled by caller');
      CheckHResult(D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT or D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
        nil, 0, D3D11_SDK_VERSION, FDevice, FeatureLevel, FContext),
        'D3D11CreateDevice(video decoder)');
      if FDevice.QueryInterface(ID3D10Multithread, Multithread) >= 0 then
        Multithread.SetMultithreadProtected(True);
      CheckHResult(MFCreateDXGIDeviceManager(ResetToken, FDeviceManager),
        'MFCreateDXGIDeviceManager(video decoder)');
      CheckHResult(FDeviceManager.ResetDevice(FDevice, ResetToken),
        'IMFDXGIDeviceManager.ResetDevice(video decoder)');
      Status := FTransform.ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
        PtrUInt(Pointer(FDeviceManager)));
      CheckHResult(Status, 'Decoder MFT_MESSAGE_SET_D3D_MANAGER');
      FHardwareAccelerationActive := True;
      FHardwareAccelerationFailure := '';
    except
      on E: Exception do
      begin
        FHardwareAccelerationActive := False;
        FHardwareAccelerationFailure := E.Message;
        FDeviceManager := nil;
        FContext := nil;
        FDevice := nil;
      end;
    end;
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
  ExtractedParameterSets: TBytes;
  H264Info: TH264BitstreamInfo;
  InputData: TBytes;
  NormalizedData: TBytes;
begin
  if APacket.Codec <> vcH264 then
    raise EWindowsMediaFoundationDecoder.Create('Decoder input is not H.264');
  if Length(APacket.Data) = 0 then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder input is empty');
  if Length(APacket.Data) > High(DWORD) then
    raise EWindowsMediaFoundationDecoder.Create('H.264 decoder input is too large');
  InputData := APacket.Data;
  { Media Foundation's H.264 decoder requires Annex B input. Hardware MFTs
    may emit AVCC/length-prefixed samples and omit SPS on non-IDR samples, so
    normalize each packet while retaining parameter sets from earlier frames. }
  if NormalizeH264ToAnnexB(APacket.Data, FParameterSets, NormalizedData,
    ExtractedParameterSets, H264Info) then
  begin
    if Length(ExtractedParameterSets) > 0 then
      if (Length(FParameterSets) = 0) or
        (H264Info.HasSequenceParameterSet = True) then
        FParameterSets := Copy(ExtractedParameterSets, 0,
          Length(ExtractedParameterSets));
    InputData := NormalizedData;
  end;
  BufferSize := Length(InputData);
  CheckHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
    'MFCreateMemoryBuffer(input)');
  BufferData := nil;
  CheckHResult(Buffer.Lock(BufferData, nil, nil),
    'IMFMediaBuffer.Lock(input)');
  try
    Move(InputData[0], BufferData^, BufferSize);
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
  Buffer: IMFMediaBuffer;
  BufferData: PByte;
  CurrentLength: DWORD;
  DxgiBuffer: IMFDXGIBuffer;
  Frame: TDecodedVideoFrame;
  Resource: IUnknown;
  SampleTime: Int64;
  SubresourceIndex: Cardinal;
  Texture: ID3D11Texture2D;
begin
  Frame := Default(TDecodedVideoFrame);
  CheckHResult(ASample.GetBufferByIndex(0, Buffer),
    'IMFSample.GetBufferByIndex(output)');
  try
    Frame.PixelFormat := vpfBgra32;
    Frame.Width := FConfiguration.Width;
    Frame.Height := FConfiguration.Height;
    { Prefer the submitted presentation time over the one the transform
      reports: after a reconfiguration the transform restarts its output clock
      and would send the presenter backwards in time. }
    if not PopPendingTimestamp(Frame.TimestampMilliseconds) then
    begin
      SampleTime := 0;
      if ASample.GetSampleTime(SampleTime) >= 0 then
        Frame.TimestampMilliseconds := QWord(SampleTime div 10000);
    end;
    if FHardwareAccelerationActive and Supports(Buffer, IMFDXGIBuffer,
      DxgiBuffer) then
    begin
      Resource := nil;
      CheckHResult(DxgiBuffer.GetResource(IID_ID3D11Texture2D, Resource),
        'IMFDXGIBuffer.GetResource(ID3D11Texture2D)');
      CheckHResult(Resource.QueryInterface(ID3D11Texture2D, Texture),
        'DXGI resource QueryInterface(ID3D11Texture2D)');
      SubresourceIndex := 0;
      CheckHResult(DxgiBuffer.GetSubresourceIndex(SubresourceIndex),
        'IMFDXGIBuffer.GetSubresourceIndex');
      Frame.Surface := TWindowsDecodedD3D11Surface.Create(FDevice, FContext,
        Texture, ASample, SubresourceIndex, Frame.Width, Frame.Height,
        FLifetime);
    end
    else
    begin
      CheckHResult(ASample.ConvertToContiguousBuffer(Buffer),
        'IMFSample.ConvertToContiguousBuffer(output)');
      CheckHResult(Buffer.GetCurrentLength(CurrentLength),
        'IMFMediaBuffer.GetCurrentLength(output)');
      if QWord(CurrentLength) <
        QWord(Frame.Width) * Frame.Height * 3 div 2 then
        raise EWindowsMediaFoundationDecoder.Create(
          'NV12 decoder output is truncated');
      BufferData := nil;
      CheckHResult(Buffer.Lock(BufferData, nil, nil),
        'IMFMediaBuffer.Lock(output)');
      try
        ConvertNv12ToBgra(BufferData, Frame.Width, Frame.Width, Frame.Height,
          Frame.Pixels, Frame.Stride);
      finally
        CheckHResult(Buffer.Unlock, 'IMFMediaBuffer.Unlock(output)');
      end;
    end;
    ValidateDecodedVideoFrame(Frame);
    AFrameSink.ConsumeDecodedFrame(Frame);
  finally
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
  Texture: ID3D11Texture2D;
  TextureDesc: TD3D11Texture2DDesc;
begin
  Result := False;
  OutputData := Default(TMftOutputDataBuffer);
  TransformProvidesSample :=
    (FOutputInfo.Flags and MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) <> 0;
  if not TransformProvidesSample then
  begin
    CheckHResult(MFCreateSample(OutputSample), 'MFCreateSample(output)');
    if FHardwareAccelerationActive then
    begin
      TextureDesc := Default(TD3D11Texture2DDesc);
      TextureDesc.Width := FConfiguration.Width;
      TextureDesc.Height := FConfiguration.Height;
      TextureDesc.MipLevels := 1;
      TextureDesc.ArraySize := 1;
      TextureDesc.Format := DXGI_FORMAT_NV12;
      TextureDesc.SampleDesc.Count := 1;
      TextureDesc.Usage := D3D11_USAGE_DEFAULT;
      TextureDesc.BindFlags := D3D11_BIND_DECODER or
        D3D11_BIND_SHADER_RESOURCE;
      CheckHResult(FDevice.CreateTexture2D(TextureDesc, nil, Texture),
        'ID3D11Device.CreateTexture2D(decoder NV12 output)');
      CheckHResult(MFCreateDXGISurfaceBuffer(IID_ID3D11Texture2D, Texture,
        0, False, Buffer), 'MFCreateDXGISurfaceBuffer(decoder output)');
    end
    else
    begin
      BufferSize := FOutputInfo.Size;
      if BufferSize = 0 then
        BufferSize := FConfiguration.Width * FConfiguration.Height * 3 div 2;
      CheckHResult(MFCreateMemoryBuffer(BufferSize, Buffer),
        'MFCreateMemoryBuffer(output)');
    end;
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
    { Only the output type is renegotiated. Re-setting the input type here
      resets the transform and throws away the frames it has already accepted,
      which leaves a DXVA decoder reporting "need more input" forever. }
    NegotiateOutputType;
    FOutputInfo := Default(TMftOutputStreamInfo);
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

procedure TWindowsMediaFoundationH264Decoder.PushPendingTimestamp(
  ATimestampMilliseconds: QWord);
begin
  if FPendingTimestampCount = Length(FPendingTimestamps) then
    SetLength(FPendingTimestamps, Length(FPendingTimestamps) * 2 + 8);
  FPendingTimestamps[FPendingTimestampCount] := ATimestampMilliseconds;
  Inc(FPendingTimestampCount);
end;

function TWindowsMediaFoundationH264Decoder.PopPendingTimestamp(
  out ATimestampMilliseconds: QWord): Boolean;
var
  Index: Integer;
begin
  ATimestampMilliseconds := 0;
  Result := FPendingTimestampCount > 0;
  if not Result then
    Exit;
  ATimestampMilliseconds := FPendingTimestamps[0];
  for Index := 1 to FPendingTimestampCount - 1 do
    FPendingTimestamps[Index - 1] := FPendingTimestamps[Index];
  Dec(FPendingTimestampCount);
end;

procedure TWindowsMediaFoundationH264Decoder.ClearPendingTimestamps;
begin
  FPendingTimestampCount := 0;
  FPendingTimestamps := nil;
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
  PushPendingTimestamp(APacket.TimestampMilliseconds);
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
  { Before any of it - and the flush is part of "any of it".

    Retiring waits for a readback that is already running and turns away
    every one after, so that what follows cannot be pulled out from under a
    frame the window is still holding. The first version of this retired
    *after* flushing the transform, and a flush is exactly what releases the
    decoder's output textures: a readback on the window's thread got past the
    check, and the texture it was copying from went away underneath it while
    the decoder's own thread was still on its way to the lock. Same access
    violation as before, a hundred bytes further into the same function. }
  if Assigned(FLifetime) then
  begin
    FLifetime.Retire;
    FLifetime := nil;
  end;
  if Assigned(FTransform) then
  begin
    FTransform.ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    FTransform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
  end;
  FTransform := nil;
  FDeviceManager := nil;
  FContext := nil;
  FDevice := nil;
  FHardwareAccelerationActive := False;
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
  SetLength(FParameterSets, 0);
  FConfiguration := Default(TVideoEncoderConfiguration);
  FConfigured := False;
  FDrained := False;
  ClearPendingTimestamps;
end;

function TWindowsMediaFoundationH264Decoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

end.
