unit WindowsD3D11VideoPresenter;

{$mode objfpc}{$H+}
{$interfaces com}
{$packrecords c}

interface

uses
  D3D11DxgiMinimal,
  LetsAssistVideoDecoderIntf,
  SysUtils,
  Windows;

type
  EWindowsD3D11VideoPresenter = class(Exception);

  TWindowsD3D11VideoPresenter = class
  private
    FContext: ID3D11DeviceContext;
    FCachedSurface: IDecodedVideoFrameSurface;
    FDevice: ID3D11Device;
    FEnumerator: IUnknown;
    FFactory: IDXGIFactory2;
    FFrameLatencyWaitableObject: THandle;
    FHasFrame: Boolean;
    FAdapterDescription: string;
    FInputHeight: Cardinal;
    FInputIsOwned: Boolean;
    FInputSubresourceIndex: Cardinal;
    FInputTexture: ID3D11Texture2D;
    FInputWidth: Cardinal;
    FLastResizeDurationMilliseconds: QWord;
    FLastPresentOccluded: Boolean;
    FLastPresentDurationMilliseconds: QWord;
    FOccludedPresentCount: QWord;
    FLastVideoProcessorDurationMilliseconds: QWord;
    FMaximumPresentDurationMilliseconds: QWord;
    FMaximumResizeDurationMilliseconds: QWord;
    FMaximumVideoProcessorDurationMilliseconds: QWord;
    FOutputHeight: Cardinal;
    FOutputWidth: Cardinal;
    FProcessor: IUnknown;
    FResizeCount: QWord;
    FSharedBridgeFailed: Boolean;
    FSharedOpenedMutex: IDXGIKeyedMutex;
    FSharedOpenedTexture: ID3D11Texture2D;
    FSharedSourceDevice: ID3D11Device;
    FSharedSourceHeight: Cardinal;
    FSharedSourceMutex: IDXGIKeyedMutex;
    FSharedSourceTexture: ID3D11Texture2D;
    FSharedSourceWidth: Cardinal;
    FSwapChain: IDXGISwapChain1;
    FSwapChain2: IDXGISwapChain2;
    FVideoContext: IUnknown;
    FVideoDevice: IUnknown;
    FWindow: HWND;
    function GetSharedBridgeActive: Boolean;
    function EnsureSharedBridge(const ASourceDevice: ID3D11Device;
      AWidth, AHeight: Cardinal): Boolean;
    procedure ReleaseSharedBridge;
    procedure AttachDevice(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext);
    procedure CreateDevice;
    procedure DrawCurrentFrame(AClientWidth, AClientHeight: Cardinal);
    function EnsureResources(AWindow: HWND; AInputWidth, AInputHeight,
      AOutputWidth, AOutputHeight: Cardinal; ACreateInputTexture: Boolean): Boolean;
    procedure RecordResizeDuration(AStartedAt: QWord);
    procedure ReleaseProcessorResources;
    procedure ReleaseSizeDependentResources;
  public
    constructor Create;
    destructor Destroy; override;
    function BackendName: string;
    procedure PresentBgra(AWindow: HWND; const APixels: TBytes;
      AWidth, AHeight, AStride: Cardinal);
    function PresentD3D11Surface(AWindow: HWND;
      const ASurface: IDecodedVideoFrameSurface; AWidth,
      AHeight: Cardinal): Boolean;
    function PresentLastFrame(AWindow: HWND): Boolean;
    function FrameLatencyWaitableObject: THandle;
    procedure Reset;
    property LastResizeDurationMilliseconds: QWord
      read FLastResizeDurationMilliseconds;
    property LastPresentDurationMilliseconds: QWord
      read FLastPresentDurationMilliseconds;
    { DXGI_STATUS_OCCLUDED is a success code, so a swap chain whose window is
      no longer composed keeps reporting success while presenting nothing.
      That state has to be observable, because the frame-latency waitable
      object stops being signalled while it lasts. }
    property LastPresentOccluded: Boolean read FLastPresentOccluded;
    property OccludedPresentCount: QWord read FOccludedPresentCount;
    property LastVideoProcessorDurationMilliseconds: QWord
      read FLastVideoProcessorDurationMilliseconds;
    property MaximumPresentDurationMilliseconds: QWord
      read FMaximumPresentDurationMilliseconds;
    property MaximumResizeDurationMilliseconds: QWord
      read FMaximumResizeDurationMilliseconds;
    property MaximumVideoProcessorDurationMilliseconds: QWord
      read FMaximumVideoProcessorDurationMilliseconds;
    property ResizeCount: QWord read FResizeCount;
    { The scaling cost lives here. The video processor is configured for one
      input size and one output size, and in a Remote Desktop session going
      full screen multiplies the output while the input stays at the remote
      desktop's resolution. Without both numbers a blit time is only a number;
      with them it can be divided by the pixels it had to produce. }
    property InputWidth: Cardinal read FInputWidth;
    property InputHeight: Cardinal read FInputHeight;
    property OutputWidth: Cardinal read FOutputWidth;
    property OutputHeight: Cardinal read FOutputHeight;
    property AdapterDescription: string read FAdapterDescription;
    { True while decoded frames cross to the presenter's own device through
      the shared NV12 texture, so a blocked blit can no longer stall the
      decoder. False means the legacy shared-device fallback is in use. }
    property SharedBridgeActive: Boolean read GetSharedBridgeActive;
  end;

{ Exposed so the sizing rule can be tested without a device, a window or a
  Remote Desktop session. }
procedure CapPresentationSize(AClientWidth, AClientHeight, AInputWidth,
  AInputHeight: Cardinal; out AWidth, AHeight: Cardinal);

implementation

const
  D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE = 0;
  D3D11_VIDEO_USAGE_OPTIMAL_SPEED = 1;
  D3D11_VPIV_DIMENSION_TEXTURE2D = 1;
  D3D11_VPOV_DIMENSION_TEXTURE2D = 1;
  DXGI_FORMAT_UNKNOWN = 0;

  IID_IDXGIFactory2: TGUID = '{50C83A1C-E072-4C48-87B0-3630FA36A6D0}';
  IID_IDXGISwapChain2: TGUID = '{A8BE2AC4-199F-4946-B331-79599FB98DE7}';
  IID_ID3D11VideoDevice: TGUID = '{10EC4D5B-975A-4689-B9E4-D0AAC30FE333}';
  IID_ID3D11VideoContext: TGUID = '{61F21C45-3C0E-4A74-9CEA-67100D9AD5E4}';
  IID_ID3D11Texture2D: TGUID = '{6F15AAF2-D208-4E89-9AB4-489535D34F9C}';

type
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
  TVideoProcessorSetOutputTargetRect = procedure(Self: Pointer;
    Processor: Pointer; Enabled: LongBool; const Rect: TRect); stdcall;
  TVideoProcessorSetStreamFrameFormat = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex, FrameFormat: Cardinal); stdcall;
  TVideoProcessorSetStreamSourceRect = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex: Cardinal; Enabled: LongBool;
    const Rect: TRect); stdcall;
  TVideoProcessorSetStreamDestRect = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex: Cardinal; Enabled: LongBool;
    const Rect: TRect); stdcall;
  TVideoProcessorSetStreamAutoProcessingMode = procedure(Self: Pointer;
    Processor: Pointer; StreamIndex: Cardinal; Enabled: LongBool); stdcall;
  TVideoProcessorBlt = function(Self: Pointer; Processor, OutputView: Pointer;
    OutputFrame, StreamCount: Cardinal;
    const Streams: TD3D11VideoProcessorStream): HRESULT; stdcall;

function VTableMethod(const AObject: IUnknown; AIndex: Cardinal): Pointer;
begin
  Result := PPointer(PPointer(Pointer(AObject))^)[AIndex];
end;

procedure CheckPresenterHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EWindowsD3D11VideoPresenter.CreateFmt('%s failed: 0x%s',
      [AOperation, HResultHex(AResult)]);
end;

constructor TWindowsD3D11VideoPresenter.Create;
begin
  inherited Create;
end;

destructor TWindowsD3D11VideoPresenter.Destroy;
begin
  Reset;
  inherited Destroy;
end;

procedure TWindowsD3D11VideoPresenter.CreateDevice;
var
  FeatureLevel: TD3DFeatureLevel;
  Multithread: ID3D10Multithread;
begin
  if Assigned(FDevice) then
    Exit;
  CheckPresenterHResult(D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
    D3D11_CREATE_DEVICE_BGRA_SUPPORT or D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
    nil, 0, D3D11_SDK_VERSION, FDevice, FeatureLevel, FContext),
    'D3D11CreateDevice(video presenter)');
  if FDevice.QueryInterface(ID3D10Multithread, Multithread) >= 0 then
    Multithread.SetMultithreadProtected(True);
  AttachDevice(FDevice, FContext);
end;

{ The description is a fixed 128-WCHAR buffer that is not required to be
  terminated when full, so the length is taken from the first null rather than
  assumed. }
function DescribeAdapter(const AAdapter: IDXGIAdapter): string;
var
  Desc: TDXGIAdapterDesc;
  Index: Integer;
  Text: WideString;
begin
  Result := '';
  if not Assigned(AAdapter) then
    Exit;
  Desc := Default(TDXGIAdapterDesc);
  if AAdapter.GetDesc(Desc) < 0 then
    Exit;
  Index := 0;
  while (Index < Length(Desc.Description)) and
    (Desc.Description[Index] <> #0) do
    Inc(Index);
  SetLength(Text, Index);
  if Index > 0 then
    Move(Desc.Description[0], Text[1], Index * SizeOf(WideChar));
  Result := UTF8Encode(Text);
end;

procedure TWindowsD3D11VideoPresenter.AttachDevice(
  const ADevice: ID3D11Device; const AContext: ID3D11DeviceContext);
var
  Adapter: IDXGIAdapter;
  DxgiDevice: IDXGIDevice;
  Multithread: ID3D10Multithread;
  Parent: IUnknown;
begin
  if not Assigned(ADevice) or not Assigned(AContext) then
    raise EWindowsD3D11VideoPresenter.Create(
      'D3D11 presentation device is unavailable');
  if Assigned(FDevice) and (Pointer(FDevice) = Pointer(ADevice)) and
    Assigned(FFactory) and Assigned(FVideoDevice) and Assigned(FVideoContext) then
    Exit;
  ReleaseSizeDependentResources;
  FFactory := nil;
  FVideoContext := nil;
  FVideoDevice := nil;
  FDevice := ADevice;
  FContext := AContext;
  if FDevice.QueryInterface(ID3D10Multithread, Multithread) >= 0 then
    Multithread.SetMultithreadProtected(True);
  CheckPresenterHResult(FDevice.QueryInterface(IDXGIDevice, DxgiDevice),
    'ID3D11Device.QueryInterface(IDXGIDevice)');
  CheckPresenterHResult(DxgiDevice.GetAdapter(Adapter),
    'IDXGIDevice.GetAdapter');
  FAdapterDescription := DescribeAdapter(Adapter);
  Parent := nil;
  CheckPresenterHResult(Adapter.GetParent(IID_IDXGIFactory2, Parent),
    'IDXGIAdapter.GetParent(IDXGIFactory2)');
  CheckPresenterHResult(Parent.QueryInterface(IDXGIFactory2, FFactory),
    'DXGI factory QueryInterface(IDXGIFactory2)');
  CheckPresenterHResult(FDevice.QueryInterface(IID_ID3D11VideoDevice,
    FVideoDevice), 'ID3D11Device.QueryInterface(ID3D11VideoDevice)');
  CheckPresenterHResult(FContext.QueryInterface(IID_ID3D11VideoContext,
    FVideoContext),
    'ID3D11DeviceContext.QueryInterface(ID3D11VideoContext)');
end;

{ The assistant's bottleneck in a Remote Desktop session, and the 0.3.91
  measurement says exactly why. Full screen asks the video processor to
  magnify 2304x1440 up to 4040x2436 and it costs 250 ms per blit against 16 ms
  windowed: 3.4 times the pixels for 15.6 times the time, so the cost per pixel
  is 4.6 times worse when magnifying. On an Intel UHD adapter, so this is not
  absent hardware.

  Magnifying invents no detail. Stretching a back buffer that is at most
  source-sized produces the same image, and DXGI does that stretch in the
  composition engine for a fraction of the cost. No swap-chain change is needed
  for it: DXGI_SCALING_STRETCH is value 0, which a zeroed
  DXGI_SWAP_CHAIN_DESC1 already selects, and the documented restriction to
  flip-model swap chains applies to DXGI_SCALING_NONE, not to STRETCH.

  The cap is uniform so the back buffer keeps the client area's aspect ratio;
  scaling the axes independently would let the stretch distort the picture.
  Letterboxing is unaffected, because DrawCurrentFrame is handed these same
  capped dimensions and computes its bars in back-buffer space, where they
  stretch along with everything else. Shrinking is left alone: a client area
  smaller than the source is a genuine downscale, which is the cheap direction
  and the one that must stay sharp. }
procedure CapPresentationSize(AClientWidth, AClientHeight, AInputWidth,
  AInputHeight: Cardinal; out AWidth, AHeight: Cardinal);
begin
  AWidth := AClientWidth;
  AHeight := AClientHeight;
  if (AClientWidth = 0) or (AClientHeight = 0) or (AInputWidth = 0) or
    (AInputHeight = 0) then
    Exit;
  if (AClientWidth <= AInputWidth) and (AClientHeight <= AInputHeight) then
    Exit;
  if QWord(AInputWidth) * AClientHeight <=
    QWord(AInputHeight) * AClientWidth then
  begin
    AWidth := AInputWidth;
    AHeight := Cardinal((QWord(AInputWidth) * AClientHeight +
      AClientWidth div 2) div AClientWidth);
  end
  else
  begin
    AHeight := AInputHeight;
    AWidth := Cardinal((QWord(AInputHeight) * AClientWidth +
      AClientHeight div 2) div AClientHeight);
  end;
  if AWidth = 0 then
    AWidth := 1;
  if AHeight = 0 then
    AHeight := 1;
end;

procedure TWindowsD3D11VideoPresenter.ReleaseProcessorResources;
begin
  FProcessor := nil;
  FEnumerator := nil;
end;

procedure TWindowsD3D11VideoPresenter.ReleaseSizeDependentResources;
begin
  ReleaseProcessorResources;
  FFrameLatencyWaitableObject := 0;
  FSwapChain2 := nil;
  FSwapChain := nil;
  FCachedSurface := nil;
  FInputTexture := nil;
  FInputIsOwned := False;
  FInputSubresourceIndex := 0;
  FHasFrame := False;
  FInputWidth := 0;
  FInputHeight := 0;
  FOutputWidth := 0;
  FOutputHeight := 0;
  FAdapterDescription := '';
  FWindow := 0;
end;

procedure TWindowsD3D11VideoPresenter.Reset;
begin
  { The failed flag deliberately survives: driver capability does not change
    mid-session, and retrying a failing creation on every window rebind would
    turn a clean fallback into a per-rebind stutter. }
  ReleaseSharedBridge;
  ReleaseSizeDependentResources;
  FResizeCount := 0;
  FLastResizeDurationMilliseconds := 0;
  FLastPresentDurationMilliseconds := 0;
  FLastVideoProcessorDurationMilliseconds := 0;
  FMaximumPresentDurationMilliseconds := 0;
  FMaximumResizeDurationMilliseconds := 0;
  FMaximumVideoProcessorDurationMilliseconds := 0;
  FFactory := nil;
  FVideoContext := nil;
  FVideoDevice := nil;
  FContext := nil;
  FDevice := nil;
end;

function TWindowsD3D11VideoPresenter.EnsureResources(AWindow: HWND;
  AInputWidth, AInputHeight, AOutputWidth, AOutputHeight: Cardinal;
  ACreateInputTexture: Boolean): Boolean;
var
  ContentDesc: TD3D11VideoProcessorContentDesc;
  HadOutput: Boolean;
  InputChanged: Boolean;
  OutputChanged: Boolean;
  RawObject: Pointer;
  SwapChainDesc: TDXGISwapChainDesc1;
  SwapChain1: IDXGISwapChain1;
  TextureDesc: TD3D11Texture2DDesc;
begin
  HadOutput := Assigned(FSwapChain);
  InputChanged := not Assigned(FInputTexture) or
    (FInputWidth <> AInputWidth) or (FInputHeight <> AInputHeight);
  OutputChanged := not Assigned(FSwapChain) or (FWindow <> AWindow) or
    (FOutputWidth <> AOutputWidth) or (FOutputHeight <> AOutputHeight);
  Result := HadOutput and (InputChanged or OutputChanged);
  if not InputChanged and not OutputChanged and Assigned(FProcessor) then
    Exit;

  if InputChanged then
  begin
    ReleaseProcessorResources;
    FHasFrame := False;
    if ACreateInputTexture then
    begin
      FInputTexture := nil;
      TextureDesc := Default(TD3D11Texture2DDesc);
      TextureDesc.Width := AInputWidth;
      TextureDesc.Height := AInputHeight;
      TextureDesc.MipLevels := 1;
      TextureDesc.ArraySize := 1;
      TextureDesc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
      TextureDesc.SampleDesc.Count := 1;
      TextureDesc.Usage := D3D11_USAGE_DEFAULT;
      TextureDesc.BindFlags := D3D11_BIND_RENDER_TARGET or
        D3D11_BIND_SHADER_RESOURCE;
      CheckPresenterHResult(FDevice.CreateTexture2D(TextureDesc, nil,
        FInputTexture), 'ID3D11Device.CreateTexture2D(presenter BGRA input)');
      FInputSubresourceIndex := 0;
      FInputIsOwned := True;
    end;
  end;

  if OutputChanged then
  begin
    ReleaseProcessorResources;
    if Assigned(FSwapChain) and (FWindow = AWindow) then
      CheckPresenterHResult(FSwapChain.ResizeBuffers(0, AOutputWidth,
        AOutputHeight, DXGI_FORMAT_UNKNOWN,
        DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT),
        'IDXGISwapChain.ResizeBuffers(presenter)')
    else
    begin
      FSwapChain := nil;
      SwapChainDesc := Default(TDXGISwapChainDesc1);
      SwapChainDesc.Width := AOutputWidth;
      SwapChainDesc.Height := AOutputHeight;
      SwapChainDesc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
      SwapChainDesc.SampleDesc.Count := 1;
      SwapChainDesc.BufferUsage := DXGI_USAGE_RENDER_TARGET_OUTPUT;
      SwapChainDesc.BufferCount := 2;
      SwapChainDesc.SwapEffect := DXGI_SWAP_EFFECT_FLIP_DISCARD;
      SwapChainDesc.Flags :=
        DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT;
      CheckPresenterHResult(FFactory.CreateSwapChainForHwnd(FDevice, AWindow,
        SwapChainDesc, nil, nil, SwapChain1),
        'IDXGIFactory2.CreateSwapChainForHwnd');
      FSwapChain := SwapChain1;
      CheckPresenterHResult(FSwapChain.QueryInterface(IID_IDXGISwapChain2,
        FSwapChain2), 'IDXGISwapChain.QueryInterface(IDXGISwapChain2)');
      CheckPresenterHResult(FSwapChain2.SetMaximumFrameLatency(1),
        'IDXGISwapChain2.SetMaximumFrameLatency');
      FFrameLatencyWaitableObject :=
        FSwapChain2.GetFrameLatencyWaitableObject;
      if FFrameLatencyWaitableObject = 0 then
        raise EWindowsD3D11VideoPresenter.Create(
          'DXGI frame-latency waitable object is unavailable');
    end;
  end;

  ContentDesc := Default(TD3D11VideoProcessorContentDesc);
  ContentDesc.InputFrameFormat := D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  ContentDesc.InputFrameRate.Numerator := 60;
  ContentDesc.InputFrameRate.Denominator := 1;
  ContentDesc.InputWidth := AInputWidth;
  ContentDesc.InputHeight := AInputHeight;
  ContentDesc.OutputFrameRate := ContentDesc.InputFrameRate;
  ContentDesc.OutputWidth := AOutputWidth;
  ContentDesc.OutputHeight := AOutputHeight;
  ContentDesc.Usage := D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
  RawObject := nil;
  CheckPresenterHResult(TCreateVideoProcessorEnumerator(
    VTableMethod(FVideoDevice, 10))(Pointer(FVideoDevice), ContentDesc,
    RawObject), 'ID3D11VideoDevice.CreateVideoProcessorEnumerator(presenter)');
  Pointer(FEnumerator) := RawObject;
  RawObject := nil;
  CheckPresenterHResult(TCreateVideoProcessor(VTableMethod(FVideoDevice, 4))(
    Pointer(FVideoDevice), Pointer(FEnumerator), 0, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessor(presenter)');
  Pointer(FProcessor) := RawObject;
  FWindow := AWindow;
  FInputWidth := AInputWidth;
  FInputHeight := AInputHeight;
  FOutputWidth := AOutputWidth;
  FOutputHeight := AOutputHeight;
end;

procedure TWindowsD3D11VideoPresenter.RecordResizeDuration(AStartedAt: QWord);
begin
  Inc(FResizeCount);
  FLastResizeDurationMilliseconds := GetTickCount64 - AStartedAt;
  if FLastResizeDurationMilliseconds > FMaximumResizeDurationMilliseconds then
    FMaximumResizeDurationMilliseconds := FLastResizeDurationMilliseconds;
end;

procedure TWindowsD3D11VideoPresenter.DrawCurrentFrame(AClientWidth,
  AClientHeight: Cardinal);
var
  BackBuffer: ID3D11Texture2D;
  BackBufferResource: ID3D11Resource;
  DestinationRect: TRect;
  InputDesc: TD3D11VideoProcessorInputViewDesc;
  InputResource: ID3D11Resource;
  InputView: IUnknown;
  OutputDesc: TD3D11VideoProcessorOutputViewDesc;
  OutputView: IUnknown;
  RawObject: Pointer;
  SourceRect: TRect;
  PresentStatus: HRESULT;
  Stream: TD3D11VideoProcessorStream;
  TargetRect: TRect;
  TimedAt: QWord;
begin
  InputResource := FInputTexture;
  RawObject := nil;
  InputDesc := Default(TD3D11VideoProcessorInputViewDesc);
  InputDesc.ViewDimension := D3D11_VPIV_DIMENSION_TEXTURE2D;
  InputDesc.ArraySlice := FInputSubresourceIndex;
  CheckPresenterHResult(TCreateVideoProcessorInputView(
    VTableMethod(FVideoDevice, 8))(Pointer(FVideoDevice),
    Pointer(InputResource), Pointer(FEnumerator), InputDesc, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessorInputView(presenter)');
  Pointer(InputView) := RawObject;

  RawObject := nil;
  CheckPresenterHResult(FSwapChain.GetBuffer(0, IID_ID3D11Texture2D,
    RawObject), 'IDXGISwapChain.GetBuffer');
  Pointer(BackBuffer) := RawObject;
  BackBufferResource := BackBuffer;
  RawObject := nil;
  OutputDesc := Default(TD3D11VideoProcessorOutputViewDesc);
  OutputDesc.ViewDimension := D3D11_VPOV_DIMENSION_TEXTURE2D;
  CheckPresenterHResult(TCreateVideoProcessorOutputView(
    VTableMethod(FVideoDevice, 9))(Pointer(FVideoDevice),
    Pointer(BackBufferResource), Pointer(FEnumerator), OutputDesc, RawObject),
    'ID3D11VideoDevice.CreateVideoProcessorOutputView(presenter)');
  Pointer(OutputView) := RawObject;

  SourceRect := Default(TRect);
  DestinationRect := Default(TRect);
  TargetRect := Default(TRect);
  Windows.SetRect(SourceRect, 0, 0, FInputWidth, FInputHeight);
  Windows.SetRect(DestinationRect, 0, 0, AClientWidth, AClientHeight);
  if QWord(AClientWidth) * FInputHeight >
    QWord(AClientHeight) * FInputWidth then
  begin
    DestinationRect.Left := (AClientWidth -
      Cardinal((QWord(AClientHeight) * FInputWidth) div FInputHeight)) div 2;
    DestinationRect.Right := AClientWidth - DestinationRect.Left;
  end
  else
  begin
    DestinationRect.Top := (AClientHeight -
      Cardinal((QWord(AClientWidth) * FInputHeight) div FInputWidth)) div 2;
    DestinationRect.Bottom := AClientHeight - DestinationRect.Top;
  end;
  Windows.SetRect(TargetRect, 0, 0, AClientWidth, AClientHeight);
  TVideoProcessorSetOutputTargetRect(VTableMethod(FVideoContext, 13))(
    Pointer(FVideoContext), Pointer(FProcessor), True, TargetRect);
  TVideoProcessorSetStreamFrameFormat(VTableMethod(FVideoContext, 27))(
    Pointer(FVideoContext), Pointer(FProcessor), 0,
    D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  TVideoProcessorSetStreamSourceRect(VTableMethod(FVideoContext, 30))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, True, SourceRect);
  TVideoProcessorSetStreamDestRect(VTableMethod(FVideoContext, 31))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, True, DestinationRect);
  TVideoProcessorSetStreamAutoProcessingMode(VTableMethod(FVideoContext, 37))(
    Pointer(FVideoContext), Pointer(FProcessor), 0, False);
  Stream := Default(TD3D11VideoProcessorStream);
  Stream.Enable := True;
  Stream.InputSurface := Pointer(InputView);
  TimedAt := GetTickCount64;
  CheckPresenterHResult(TVideoProcessorBlt(VTableMethod(FVideoContext, 53))(
    Pointer(FVideoContext), Pointer(FProcessor), Pointer(OutputView), 0, 1,
    Stream), 'ID3D11VideoContext.VideoProcessorBlt(presenter)');
  FLastVideoProcessorDurationMilliseconds := GetTickCount64 - TimedAt;
  if FLastVideoProcessorDurationMilliseconds >
    FMaximumVideoProcessorDurationMilliseconds then
    FMaximumVideoProcessorDurationMilliseconds :=
      FLastVideoProcessorDurationMilliseconds;
  TimedAt := GetTickCount64;
  PresentStatus := FSwapChain.Present(0, 0);
  CheckPresenterHResult(PresentStatus, 'IDXGISwapChain.Present');
  FLastPresentOccluded := PresentStatus = DXGI_STATUS_OCCLUDED;
  if FLastPresentOccluded then
    Inc(FOccludedPresentCount);
  FLastPresentDurationMilliseconds := GetTickCount64 - TimedAt;
  if FLastPresentDurationMilliseconds > FMaximumPresentDurationMilliseconds then
    FMaximumPresentDurationMilliseconds := FLastPresentDurationMilliseconds;
end;

function TWindowsD3D11VideoPresenter.FrameLatencyWaitableObject: THandle;
begin
  Result := FFrameLatencyWaitableObject;
end;

procedure TWindowsD3D11VideoPresenter.PresentBgra(AWindow: HWND;
  const APixels: TBytes; AWidth, AHeight, AStride: Cardinal);
var
  CappedHeight: Cardinal;
  CappedWidth: Cardinal;
  ClientRect: TRect;
  InputResource: ID3D11Resource;
  ResizeStartedAt: QWord;
  Resized: Boolean;
  WindowHeight: Cardinal;
  WindowWidth: Cardinal;
begin
  if (AWindow = 0) or not IsWindow(AWindow) then
    raise EWindowsD3D11VideoPresenter.Create('Video presentation window is invalid');
  if (AWidth = 0) or (AHeight = 0) or (AStride < AWidth * 4) or
    (QWord(Length(APixels)) < QWord(AStride) * AHeight) then
    raise EWindowsD3D11VideoPresenter.Create('BGRA presentation frame is invalid');
  if not Assigned(FDevice) or not FInputIsOwned then
  begin
    Reset;
    CreateDevice;
  end;
  FCachedSurface := nil;
  ClientRect := Default(TRect);
  if not Windows.GetClientRect(AWindow, ClientRect) then
    RaiseLastOSError;
  WindowWidth := ClientRect.Right - ClientRect.Left;
  WindowHeight := ClientRect.Bottom - ClientRect.Top;
  if (WindowWidth = 0) or (WindowHeight = 0) then
    Exit;
  CapPresentationSize(WindowWidth, WindowHeight, AWidth, AHeight,
    CappedWidth, CappedHeight);
  WindowWidth := CappedWidth;
  WindowHeight := CappedHeight;
  ResizeStartedAt := GetTickCount64;
  Resized := EnsureResources(AWindow, AWidth, AHeight, WindowWidth,
    WindowHeight, True);
  InputResource := FInputTexture;
  FContext.UpdateSubresource(InputResource, 0, nil, @APixels[0], AStride, 0);
  FHasFrame := True;
  DrawCurrentFrame(WindowWidth, WindowHeight);
  if Resized then
    RecordResizeDuration(ResizeStartedAt);
end;

function TWindowsD3D11VideoPresenter.GetSharedBridgeActive: Boolean;
begin
  Result := Assigned(FSharedOpenedTexture);
end;

procedure TWindowsD3D11VideoPresenter.ReleaseSharedBridge;
begin
  FSharedOpenedMutex := nil;
  FSharedOpenedTexture := nil;
  FSharedSourceMutex := nil;
  FSharedSourceTexture := nil;
  FSharedSourceDevice := nil;
  FSharedSourceWidth := 0;
  FSharedSourceHeight := 0;
end;

{ Builds the cross-device path: an NV12 keyed-mutex shared texture on the
  decoder's device, opened on the presenter's own device. The decoder-side
  copy into it is a plain GPU command that never waits for the display; only
  the presenter's blit does, and that now blocks nothing the decoder needs.
  Bind flags are 0, which the CreateVideoProcessorInputView documentation
  explicitly allows for input views, with D3D11_USAGE_DEFAULT.

  Every failure is a clean fallback, not an error: the legacy shared-device
  path rendered every session up to 0.3.100, so a driver that cannot share
  NV12 with a keyed mutex keeps exactly the behaviour it had. The failure is
  remembered so the attempt is not repeated per frame. }
function TWindowsD3D11VideoPresenter.EnsureSharedBridge(
  const ASourceDevice: ID3D11Device; AWidth, AHeight: Cardinal): Boolean;
var
  Multithread: ID3D10Multithread;
  Opened: ID3D11Texture2D;
  Resource: IDXGIResource;
  SharedDesc: TD3D11Texture2DDesc;
  SharedHandle: THandle;
  Shared: ID3D11Texture2D;
begin
  if Assigned(FSharedOpenedTexture) and
    (Pointer(FSharedSourceDevice) = Pointer(ASourceDevice)) and
    (FSharedSourceWidth = AWidth) and (FSharedSourceHeight = AHeight) then
    Exit(True);
  ReleaseSharedBridge;
  Result := False;
  if FSharedBridgeFailed then
    Exit;
  SharedDesc := Default(TD3D11Texture2DDesc);
  SharedDesc.Width := AWidth;
  SharedDesc.Height := AHeight;
  SharedDesc.MipLevels := 1;
  SharedDesc.ArraySize := 1;
  SharedDesc.Format := DXGI_FORMAT_NV12;
  SharedDesc.SampleDesc.Count := 1;
  SharedDesc.Usage := D3D11_USAGE_DEFAULT;
  SharedDesc.BindFlags := 0;
  SharedDesc.MiscFlags := D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
  if ASourceDevice.CreateTexture2D(SharedDesc, nil, Shared) < 0 then
  begin
    FSharedBridgeFailed := True;
    Exit;
  end;
  SharedHandle := 0;
  if (Shared.QueryInterface(IDXGIResource, Resource) < 0) or
    (Resource.GetSharedHandle(SharedHandle) < 0) or (SharedHandle = 0) or
    (Shared.QueryInterface(IDXGIKeyedMutex, FSharedSourceMutex) < 0) or
    (FDevice.OpenSharedResource(SharedHandle, ID3D11Texture2D, Opened) < 0) or
    (Opened.QueryInterface(IDXGIKeyedMutex, FSharedOpenedMutex) < 0) then
  begin
    ReleaseSharedBridge;
    FSharedBridgeFailed := True;
    Exit;
  end;
  { The decoder device is now used from the presenter thread for the copy, so
    it must be runtime-locked; the Media Foundation decoder normally enables
    this itself, but normally is not a guarantee. }
  if ASourceDevice.QueryInterface(ID3D10Multithread, Multithread) >= 0 then
    Multithread.SetMultithreadProtected(True);
  FSharedSourceTexture := Shared;
  FSharedOpenedTexture := Opened;
  FSharedSourceDevice := ASourceDevice;
  FSharedSourceWidth := AWidth;
  FSharedSourceHeight := AHeight;
  Result := True;
end;

function TWindowsD3D11VideoPresenter.PresentD3D11Surface(AWindow: HWND;
  const ASurface: IDecodedVideoFrameSurface; AWidth,
  AHeight: Cardinal): Boolean;
var
  Access: ID3D11DecodedFrameSurfaceAccess;
  CappedHeight: Cardinal;
  CappedWidth: Cardinal;
  ClientRect: TRect;
  SourceDevice: ID3D11Device;
  SourceTexture: ID3D11Texture2D;
  TextureDesc: TD3D11Texture2DDesc;
  WindowHeight: Cardinal;
  WindowWidth: Cardinal;
begin
  Result := False;
  if not Assigned(ASurface) or not Supports(ASurface,
    ID3D11DecodedFrameSurfaceAccess, Access) then
    Exit;
  if (AWindow = 0) or not IsWindow(AWindow) then
    raise EWindowsD3D11VideoPresenter.Create(
      'Video presentation window is invalid');
  if (AWidth = 0) or (AHeight = 0) then
    raise EWindowsD3D11VideoPresenter.Create(
      'D3D11 presentation frame is invalid');
  SourceDevice := Access.GetD3D11Device;
  SourceTexture := Access.GetD3D11Texture;
  if not Assigned(SourceTexture) then
    raise EWindowsD3D11VideoPresenter.Create(
      'D3D11 decoded texture is unavailable');
  TextureDesc := Default(TD3D11Texture2DDesc);
  SourceTexture.GetDesc(TextureDesc);
  if TextureDesc.Format <> DXGI_FORMAT_NV12 then
    raise EWindowsD3D11VideoPresenter.CreateFmt(
      'D3D11 decoded texture format %d is not NV12', [TextureDesc.Format]);
  if TextureDesc.MipLevels = 0 then
    raise EWindowsD3D11VideoPresenter.Create(
      'D3D11 decoded texture has no mip levels');
  if Access.GetD3D11SubresourceIndex div TextureDesc.MipLevels >=
    TextureDesc.ArraySize then
    raise EWindowsD3D11VideoPresenter.Create(
      'D3D11 decoded texture subresource is invalid');
  ClientRect := Default(TRect);
  if not Windows.GetClientRect(AWindow, ClientRect) then
    RaiseLastOSError;
  WindowWidth := ClientRect.Right - ClientRect.Left;
  WindowHeight := ClientRect.Bottom - ClientRect.Top;
  if (WindowWidth = 0) or (WindowHeight = 0) then
    Exit;
  { The whole point of the presenter owning a device is that a blit stalled by
    a slow display holds nothing the decoder needs. The decoded frame crosses
    over through the keyed-mutex NV12 texture: one GPU-side copy on the
    decoder's device - a queued command that never waits for the display -
    and everything after it happens on the presenter's own device. The blit
    that used to reach 281 ms while sharing the decoder's context is then
    free to take that long without stretching a single decode call.

    The copy uses the raw subresource index, mip and slice combined, which is
    what CopySubresourceRegion addresses; the input view below wants only the
    array slice, and on the bridge path that is always 0. }
  if not Assigned(FDevice) then
    CreateDevice;
  if (Pointer(FDevice) <> Pointer(SourceDevice)) and
    EnsureSharedBridge(SourceDevice, TextureDesc.Width,
    TextureDesc.Height) then
  begin
    CheckPresenterHResult(FSharedSourceMutex.AcquireSync(0, 1000),
      'IDXGIKeyedMutex.AcquireSync(decoder side)');
    try
      Access.GetD3D11Context.CopySubresourceRegion(FSharedSourceTexture, 0,
        0, 0, 0, SourceTexture, Access.GetD3D11SubresourceIndex, nil);
    finally
      CheckPresenterHResult(FSharedSourceMutex.ReleaseSync(0),
        'IDXGIKeyedMutex.ReleaseSync(decoder side)');
    end;
    FInputTexture := FSharedOpenedTexture;
    FInputSubresourceIndex := 0;
    { The copy is done, so the decoder gets its surface back immediately
      instead of when the next frame replaces this one. }
    FCachedSurface := nil;
  end
  else
  begin
    { Legacy path: adopt the decoder's device, exactly the behaviour of every
      version up to 0.3.100. Taken when the driver cannot share NV12 with a
      keyed mutex. }
    if Pointer(FDevice) <> Pointer(SourceDevice) then
    begin
      Reset;
      AttachDevice(SourceDevice, Access.GetD3D11Context);
    end;
    FInputTexture := SourceTexture;
    FInputSubresourceIndex := Access.GetD3D11SubresourceIndex div
      TextureDesc.MipLevels;
    FCachedSurface := ASurface;
  end;
  FInputIsOwned := False;
  CapPresentationSize(WindowWidth, WindowHeight, AWidth, AHeight,
    CappedWidth, CappedHeight);
  WindowWidth := CappedWidth;
  WindowHeight := CappedHeight;
  EnsureResources(AWindow, AWidth, AHeight, WindowWidth, WindowHeight, False);
  FHasFrame := True;
  if Assigned(FSharedOpenedMutex) and
    (Pointer(FInputTexture) = Pointer(FSharedOpenedTexture)) then
  begin
    CheckPresenterHResult(FSharedOpenedMutex.AcquireSync(0, 1000),
      'IDXGIKeyedMutex.AcquireSync(presenter side)');
    try
      DrawCurrentFrame(WindowWidth, WindowHeight);
    finally
      CheckPresenterHResult(FSharedOpenedMutex.ReleaseSync(0),
        'IDXGIKeyedMutex.ReleaseSync(presenter side)');
    end;
  end
  else
    DrawCurrentFrame(WindowWidth, WindowHeight);
  Result := True;
end;

function TWindowsD3D11VideoPresenter.PresentLastFrame(AWindow: HWND): Boolean;
var
  CappedHeight: Cardinal;
  CappedWidth: Cardinal;
  ClientRect: TRect;
  ResizeStartedAt: QWord;
  Resized: Boolean;
  WindowHeight: Cardinal;
  WindowWidth: Cardinal;
begin
  Result := False;
  if not FHasFrame then
    Exit;
  if (AWindow = 0) or not IsWindow(AWindow) then
    raise EWindowsD3D11VideoPresenter.Create('Video presentation window is invalid');
  ClientRect := Default(TRect);
  if not Windows.GetClientRect(AWindow, ClientRect) then
    RaiseLastOSError;
  WindowWidth := ClientRect.Right - ClientRect.Left;
  WindowHeight := ClientRect.Bottom - ClientRect.Top;
  if (WindowWidth = 0) or (WindowHeight = 0) then
    Exit;
  CapPresentationSize(WindowWidth, WindowHeight, FInputWidth, FInputHeight,
    CappedWidth, CappedHeight);
  WindowWidth := CappedWidth;
  WindowHeight := CappedHeight;
  ResizeStartedAt := GetTickCount64;
  Resized := EnsureResources(AWindow, FInputWidth, FInputHeight, WindowWidth,
    WindowHeight, FInputIsOwned);
  if Assigned(FSharedOpenedMutex) and
    (Pointer(FInputTexture) = Pointer(FSharedOpenedTexture)) then
  begin
    CheckPresenterHResult(FSharedOpenedMutex.AcquireSync(0, 1000),
      'IDXGIKeyedMutex.AcquireSync(presenter side)');
    try
      DrawCurrentFrame(WindowWidth, WindowHeight);
    finally
      CheckPresenterHResult(FSharedOpenedMutex.ReleaseSync(0),
        'IDXGIKeyedMutex.ReleaseSync(presenter side)');
    end;
  end
  else
    DrawCurrentFrame(WindowWidth, WindowHeight);
  if Resized then
    RecordResizeDuration(ResizeStartedAt);
  Result := True;
end;

function TWindowsD3D11VideoPresenter.BackendName: string;
begin
  Result := 'D3D11 decoded surface + video processor + DXGI swap chain';
end;

end.
