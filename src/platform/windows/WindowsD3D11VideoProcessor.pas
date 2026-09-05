unit WindowsD3D11VideoProcessor;

{$mode objfpc}{$H+}
{$interfaces com}
{$packrecords c}

interface

uses
  D3D11DxgiMinimal,
  MediaFoundationMinimal,
  SysUtils,
  Windows;

type
  EWindowsD3D11VideoProcessor = class(Exception);

  TWindowsD3D11VideoConverter = class
  private
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FDeviceManager: IMFDXGIDeviceManager;
    FEnumerator: IUnknown;
    FHeight: Cardinal;
    FProcessor: IUnknown;
    FVideoContext: IUnknown;
    FVideoDevice: IUnknown;
    FWidth: Cardinal;
    FInputWidth, FInputHeight, FOutputFormat: Cardinal;
  public
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; AWidth, AHeight,
      AFrameRateNumerator, AFrameRateDenominator: Cardinal); overload;
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; AInputWidth, AInputHeight,
      AWidth, AHeight, AFrameRateNumerator, AFrameRateDenominator,
      AOutputFormat: Cardinal); overload;
    function ConvertToTexture(const ATexture: ID3D11Texture2D): ID3D11Texture2D;
    function ConvertToNv12Buffer(const ATexture: ID3D11Texture2D): IMFMediaBuffer;
    property DeviceManager: IMFDXGIDeviceManager read FDeviceManager;
  end;

  TWindowsD3D11Nv12Converter = TWindowsD3D11VideoConverter;

implementation

const
  D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE = 0;
  D3D11_VIDEO_USAGE_OPTIMAL_SPEED = 1;
  D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_INPUT = 1;
  D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_OUTPUT = 2;
  D3D11_VPIV_DIMENSION_TEXTURE2D = 1;
  D3D11_VPOV_DIMENSION_TEXTURE2D = 1;

  IID_ID3D11VideoDevice: TGUID = '{10EC4D5B-975A-4689-B9E4-D0AAC30FE333}';
  IID_ID3D11VideoContext: TGUID = '{61F21C45-3C0E-4A74-9CEA-67100D9AD5E4}';
  IID_ID3D11Texture2D: TGUID = '{6F15AAF2-D208-4E89-9AB4-489535D34F9C}';

type
  TDXGIRational = record
    Numerator: Cardinal;
    Denominator: Cardinal;
  end;

  TD3D11VideoProcessorContentDesc = record
    InputFrameFormat: Cardinal;
    InputFrameRate: TDXGIRational;
    InputWidth: Cardinal;
    InputHeight: Cardinal;
    OutputFrameRate: TDXGIRational;
    OutputWidth: Cardinal;
    OutputHeight: Cardinal;
    Usage: Cardinal;
  end;

  TD3D11VideoProcessorInputViewDesc = record
    FourCC: Cardinal;
    ViewDimension: Cardinal;
    MipSlice: Cardinal;
    ArraySlice: Cardinal;
  end;

  TD3D11VideoProcessorOutputViewDesc = record
    ViewDimension: Cardinal;
    MipSlice: Cardinal;
    FirstArraySlice: Cardinal;
    ArraySize: Cardinal;
  end;

  TD3D11VideoProcessorStream = record
    Enable: LongBool;
    OutputIndex: Cardinal;
    InputFrameOrField: Cardinal;
    PastFrames: Cardinal;
    FutureFrames: Cardinal;
    PastSurfaces: Pointer;
    InputSurface: Pointer;
    FutureSurfaces: Pointer;
    PastSurfacesRight: Pointer;
    InputSurfaceRight: Pointer;
    FutureSurfacesRight: Pointer;
  end;

  TCreateVideoProcessor = function(Self: Pointer; Enumerator: Pointer;
    RateConversionIndex: Cardinal; out Processor: Pointer): HRESULT; stdcall;
  TCreateVideoProcessorInputView = function(Self: Pointer; Resource: Pointer;
    Enumerator: Pointer; const Desc: TD3D11VideoProcessorInputViewDesc;
    out View: Pointer): HRESULT; stdcall;
  TCreateVideoProcessorOutputView = function(Self: Pointer; Resource: Pointer;
    Enumerator: Pointer; const Desc: TD3D11VideoProcessorOutputViewDesc;
    out View: Pointer): HRESULT; stdcall;
  TCreateVideoProcessorEnumerator = function(Self: Pointer;
    const Desc: TD3D11VideoProcessorContentDesc;
    out Enumerator: Pointer): HRESULT; stdcall;
  TCheckVideoProcessorFormat = function(Self: Pointer; Format: Cardinal;
    out Flags: Cardinal): HRESULT; stdcall;
  TVideoProcessorSetStreamFrameFormat = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex, FrameFormat: Cardinal); stdcall;
  TVideoProcessorSetStreamAutoProcessingMode = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex: Cardinal; Enabled: LongBool); stdcall;
  TVideoProcessorSetOutputTargetRect = procedure(Self: Pointer;
    Processor: Pointer; Enabled: LongBool; const Rect: TRect); stdcall;
  TVideoProcessorSetStreamRect = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex: Cardinal; Enabled: LongBool;
    const Rect: TRect); stdcall;
  TVideoProcessorBlt = function(Self: Pointer; Processor, OutputView: Pointer;
    OutputFrame, StreamCount: Cardinal;
    const Streams: TD3D11VideoProcessorStream): HRESULT; stdcall;

function VTableMethod(const AObject: IUnknown; AIndex: Cardinal): Pointer;
begin
  Result := PPointer(PPointer(Pointer(AObject))^)[AIndex];
end;

procedure CheckVideoHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EWindowsD3D11VideoProcessor.CreateFmt('%s failed: 0x%s',
      [AOperation, HResultHex(AResult)]);
end;

constructor TWindowsD3D11VideoConverter.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; AWidth, AHeight,
  AFrameRateNumerator, AFrameRateDenominator: Cardinal);
begin
  Create(ADevice, AContext, AWidth, AHeight, AWidth, AHeight,
    AFrameRateNumerator, AFrameRateDenominator, DXGI_FORMAT_NV12);
end;

constructor TWindowsD3D11VideoConverter.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; AInputWidth, AInputHeight,
  AWidth, AHeight, AFrameRateNumerator, AFrameRateDenominator,
  AOutputFormat: Cardinal);
var
  ContentDesc: TD3D11VideoProcessorContentDesc;
  Flags: Cardinal;
  RawObject: Pointer;
  ResetToken: Cardinal;
begin
  inherited Create;
  if (AInputWidth = 0) or (AInputHeight = 0) or
    ((AOutputFormat <> DXGI_FORMAT_NV12) and
     (AOutputFormat <> DXGI_FORMAT_B8G8R8A8_UNORM)) then
    raise EWindowsD3D11VideoProcessor.Create('Video conversion input or format is invalid');
  if (not Assigned(ADevice)) or (not Assigned(AContext)) then
    raise EWindowsD3D11VideoProcessor.Create('D3D11 device and context are required');
  if (AWidth = 0) or (AHeight = 0) or ((AWidth and 1) <> 0) or
    ((AHeight and 1) <> 0) then
    raise EWindowsD3D11VideoProcessor.Create('NV12 dimensions must be positive and even');
  if (AFrameRateNumerator = 0) or (AFrameRateDenominator = 0) then
    raise EWindowsD3D11VideoProcessor.Create('Video frame rate is invalid');
  FDevice := ADevice;
  FContext := AContext;
  FWidth := AWidth;
  FHeight := AHeight;
  FInputWidth := AInputWidth;
  FInputHeight := AInputHeight;
  FOutputFormat := AOutputFormat;
  CheckVideoHResult(FDevice.QueryInterface(IID_ID3D11VideoDevice, FVideoDevice),
    'ID3D11Device.QueryInterface(ID3D11VideoDevice)');
  CheckVideoHResult(FContext.QueryInterface(IID_ID3D11VideoContext, FVideoContext),
    'ID3D11DeviceContext.QueryInterface(ID3D11VideoContext)');

  ContentDesc := Default(TD3D11VideoProcessorContentDesc);
  ContentDesc.InputFrameFormat := D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  ContentDesc.InputFrameRate.Numerator := AFrameRateNumerator;
  ContentDesc.InputFrameRate.Denominator := AFrameRateDenominator;
  ContentDesc.InputWidth := AInputWidth;
  ContentDesc.InputHeight := AInputHeight;
  ContentDesc.OutputFrameRate := ContentDesc.InputFrameRate;
  ContentDesc.OutputWidth := AWidth;
  ContentDesc.OutputHeight := AHeight;
  ContentDesc.Usage := D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
  RawObject := nil;
  CheckVideoHResult(TCreateVideoProcessorEnumerator(
    VTableMethod(FVideoDevice, 10))(Pointer(FVideoDevice), ContentDesc,
    RawObject), 'ID3D11VideoDevice.CreateVideoProcessorEnumerator');
  Pointer(FEnumerator) := RawObject;

  Flags := 0;
  CheckVideoHResult(TCheckVideoProcessorFormat(VTableMethod(FEnumerator, 8))(
    Pointer(FEnumerator), DXGI_FORMAT_B8G8R8A8_UNORM, Flags),
    'ID3D11VideoProcessorEnumerator.CheckVideoProcessorFormat(BGRA)');
  if (Flags and D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_INPUT) = 0 then
    raise EWindowsD3D11VideoProcessor.Create(
      'The D3D11 video processor does not accept BGRA input');
  Flags := 0;
  CheckVideoHResult(TCheckVideoProcessorFormat(VTableMethod(FEnumerator, 8))(
    Pointer(FEnumerator), FOutputFormat, Flags),
    'ID3D11VideoProcessorEnumerator.CheckVideoProcessorFormat(output)');
  if (Flags and D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_OUTPUT) = 0 then
    raise EWindowsD3D11VideoProcessor.Create(
      'The D3D11 video processor does not support the requested output format');

  RawObject := nil;
  CheckVideoHResult(TCreateVideoProcessor(VTableMethod(FVideoDevice, 4))(
    Pointer(FVideoDevice), Pointer(FEnumerator), 0, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessor');
  Pointer(FProcessor) := RawObject;

  if FOutputFormat = DXGI_FORMAT_NV12 then
  begin
    CheckVideoHResult(MFCreateDXGIDeviceManager(ResetToken, FDeviceManager),
      'MFCreateDXGIDeviceManager');
    CheckVideoHResult(FDeviceManager.ResetDevice(FDevice, ResetToken),
      'IMFDXGIDeviceManager.ResetDevice');
  end;
end;

function TWindowsD3D11VideoConverter.ConvertToTexture(
  const ATexture: ID3D11Texture2D): ID3D11Texture2D;
var
  InputDesc: TD3D11VideoProcessorInputViewDesc;
  InputResource: ID3D11Resource;
  InputView: IUnknown;
  OutputDesc: TD3D11VideoProcessorOutputViewDesc;
  OutputResource: ID3D11Resource;
  OutputTexture: ID3D11Texture2D;
  OutputTextureDesc: TD3D11Texture2DDesc;
  OutputView: IUnknown;
  RawObject: Pointer;
  SourceDesc: TD3D11Texture2DDesc;
  Stream: TD3D11VideoProcessorStream;
  SourceRect, DestinationRect: TRect;
begin
  if not Assigned(ATexture) then
    raise EWindowsD3D11VideoProcessor.Create('D3D11 source texture is unavailable');
  SourceDesc := Default(TD3D11Texture2DDesc);
  ATexture.GetDesc(SourceDesc);
  if (SourceDesc.Width <> FInputWidth) or (SourceDesc.Height <> FInputHeight) or
    (SourceDesc.Format <> DXGI_FORMAT_B8G8R8A8_UNORM) then
    raise EWindowsD3D11VideoProcessor.Create(
      'D3D11 source texture does not match the converter configuration');

  OutputTextureDesc := Default(TD3D11Texture2DDesc);
  OutputTextureDesc.Width := FWidth;
  OutputTextureDesc.Height := FHeight;
  OutputTextureDesc.MipLevels := 1;
  OutputTextureDesc.ArraySize := 1;
  OutputTextureDesc.Format := FOutputFormat;
  OutputTextureDesc.SampleDesc.Count := 1;
  OutputTextureDesc.Usage := D3D11_USAGE_DEFAULT;
  OutputTextureDesc.BindFlags := D3D11_BIND_RENDER_TARGET;
  CheckVideoHResult(FDevice.CreateTexture2D(OutputTextureDesc, nil,
    OutputTexture), 'ID3D11Device.CreateTexture2D(video output)');

  InputDesc := Default(TD3D11VideoProcessorInputViewDesc);
  InputDesc.ViewDimension := D3D11_VPIV_DIMENSION_TEXTURE2D;
  InputResource := ATexture;
  RawObject := nil;
  CheckVideoHResult(TCreateVideoProcessorInputView(
    VTableMethod(FVideoDevice, 8))(Pointer(FVideoDevice),
    Pointer(InputResource), Pointer(FEnumerator), InputDesc, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessorInputView');
  Pointer(InputView) := RawObject;

  OutputDesc := Default(TD3D11VideoProcessorOutputViewDesc);
  OutputDesc.ViewDimension := D3D11_VPOV_DIMENSION_TEXTURE2D;
  OutputResource := OutputTexture;
  RawObject := nil;
  CheckVideoHResult(TCreateVideoProcessorOutputView(
    VTableMethod(FVideoDevice, 9))(Pointer(FVideoDevice),
    Pointer(OutputResource), Pointer(FEnumerator), OutputDesc, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessorOutputView');
  Pointer(OutputView) := RawObject;

  Windows.SetRect(SourceRect, 0, 0, FInputWidth, FInputHeight);
  Windows.SetRect(DestinationRect, 0, 0, FWidth, FHeight);
  TVideoProcessorSetOutputTargetRect(VTableMethod(FVideoContext, 13))(
    Pointer(FVideoContext), Pointer(FProcessor), True, DestinationRect);
  TVideoProcessorSetStreamRect(VTableMethod(FVideoContext, 30))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, True, SourceRect);
  TVideoProcessorSetStreamRect(VTableMethod(FVideoContext, 31))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, True, DestinationRect);
  TVideoProcessorSetStreamFrameFormat(VTableMethod(FVideoContext, 27))(
    Pointer(FVideoContext), Pointer(FProcessor), 0,
    D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  TVideoProcessorSetStreamAutoProcessingMode(VTableMethod(FVideoContext, 37))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, False);
  Stream := Default(TD3D11VideoProcessorStream);
  Stream.Enable := True;
  Stream.InputSurface := Pointer(InputView);
  CheckVideoHResult(TVideoProcessorBlt(VTableMethod(FVideoContext, 53))(
    Pointer(FVideoContext), Pointer(FProcessor), Pointer(OutputView), 0, 1,
    Stream), 'ID3D11VideoContext.VideoProcessorBlt');

  Result := OutputTexture;
end;

function TWindowsD3D11VideoConverter.ConvertToNv12Buffer(
  const ATexture: ID3D11Texture2D): IMFMediaBuffer;
var
  Texture: ID3D11Texture2D;
begin
  if FOutputFormat <> DXGI_FORMAT_NV12 then
    raise EWindowsD3D11VideoProcessor.Create('NV12 buffer requires NV12 output');
  Texture := ConvertToTexture(ATexture);
  CheckVideoHResult(MFCreateDXGISurfaceBuffer(IID_ID3D11Texture2D,
    Texture, 0, False, Result), 'MFCreateDXGISurfaceBuffer(NV12)');
end;

end.
