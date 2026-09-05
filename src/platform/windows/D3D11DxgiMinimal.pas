unit D3D11DxgiMinimal;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Windows;

const
  D3D11_CREATE_DEVICE_BGRA_SUPPORT = $20;
  D3D11_CREATE_DEVICE_VIDEO_SUPPORT = $800;
  D3D11_BIND_RENDER_TARGET = $20;
  D3D11_BIND_SHADER_RESOURCE = $8;
  D3D11_BIND_DECODER = $200;
  D3D11_CPU_ACCESS_READ = $20000;
  D3D11_USAGE_DEFAULT = 0;
  D3D11_MAP_READ = 1;
  D3D11_SDK_VERSION = 7;
  D3D11_USAGE_STAGING = 3;
  D3D_DRIVER_TYPE_HARDWARE = 1;
  DXGI_USAGE_RENDER_TARGET_OUTPUT = $20;
  DXGI_SWAP_EFFECT_FLIP_DISCARD = 4;
  DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT = $40;
  { A success code, not a failure: the window content is not visible, so the
    swap chain accepts the frame and shows nothing. }
  DXGI_STATUS_OCCLUDED = HRESULT($087A0001);
  { Windows SDK 10.0.26100.0, um/d3d11.h. }
  D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX = $100;
  DXGI_FORMAT_B8G8R8A8_UNORM = 87;
  DXGI_FORMAT_NV12 = 103;

type
  TD3DFeatureLevel = Cardinal;
  TD3D11Map = Cardinal;
  TD3D11Usage = Cardinal;
  TDXGIFormat = Cardinal;

  TDXGIRational = record
    Numerator: Cardinal;
    Denominator: Cardinal;
  end;

  TDXGISampleDesc = record
    Count: Cardinal;
    Quality: Cardinal;
  end;

  TDXGILuid = record
    LowPart: Cardinal;
    HighPart: LongInt;
  end;

  { Windows SDK 10.0.26100.0, shared/dxgi.h. SIZE_T is pointer-sized, so
    PtrUInt is what keeps this matching on x64 and on a future ARM64 build;
    Cardinal would silently shift every field after the first one. }
  TDXGIAdapterDesc = record
    Description: array[0..127] of WideChar;
    VendorId: Cardinal;
    DeviceId: Cardinal;
    SubSysId: Cardinal;
    Revision: Cardinal;
    DedicatedVideoMemory: PtrUInt;
    DedicatedSystemMemory: PtrUInt;
    SharedSystemMemory: PtrUInt;
    AdapterLuid: TDXGILuid;
  end;

  TDXGISwapChainDesc1 = record
    Width: Cardinal;
    Height: Cardinal;
    Format: TDXGIFormat;
    Stereo: LongBool;
    SampleDesc: TDXGISampleDesc;
    BufferUsage: Cardinal;
    BufferCount: Cardinal;
    Scaling: Cardinal;
    SwapEffect: Cardinal;
    AlphaMode: Cardinal;
    Flags: Cardinal;
  end;

  TD3D11Texture2DDesc = record
    Width: Cardinal;
    Height: Cardinal;
    MipLevels: Cardinal;
    ArraySize: Cardinal;
    Format: TDXGIFormat;
    SampleDesc: TDXGISampleDesc;
    Usage: TD3D11Usage;
    BindFlags: Cardinal;
    CPUAccessFlags: Cardinal;
    MiscFlags: Cardinal;
  end;
  PD3D11Texture2DDesc = ^TD3D11Texture2DDesc;

  TD3D11MappedSubresource = record
    Data: Pointer;
    RowPitch: Cardinal;
    DepthPitch: Cardinal;
  end;
  PD3D11MappedSubresource = ^TD3D11MappedSubresource;

  TDXGIOutDuplPointerPosition = record
    Position: TPoint;
    Visible: LongBool;
  end;

  TDXGIOutDuplFrameInfo = record
    LastPresentTime: Int64;
    LastMouseUpdateTime: Int64;
    AccumulatedFrames: Cardinal;
    RectsCoalesced: LongBool;
    ProtectedContentMaskedOut: LongBool;
    PointerPosition: TDXGIOutDuplPointerPosition;
    TotalMetadataBufferSize: Cardinal;
    PointerShapeBufferSize: Cardinal;
  end;
  PDXGIOutDuplFrameInfo = ^TDXGIOutDuplFrameInfo;
  TDXGIOutDuplMoveRect = record
    SourcePoint: TPoint;
    DestinationRect: TRect;
  end;
  PDXGIOutDuplMoveRect = ^TDXGIOutDuplMoveRect;

  TDXGIOutputDesc = record
    DeviceName: array[0..31] of WideChar;
    DesktopCoordinates: TRect;
    AttachedToDesktop: LongBool;
    Rotation: Cardinal;
    Monitor: HMONITOR;
  end;
  PDXGIOutputDesc = ^TDXGIOutputDesc;

  IDXGIAdapter = interface;
  IDXGIOutput = interface;
  IDXGIOutput1 = interface;
  IDXGIOutputDuplication = interface;
  ID3D11Device = interface;
  ID3D11DeviceContext = interface;
  ID3D11Texture2D = interface;
  IDXGISwapChain1 = interface;
  IDXGISwapChain2 = interface;

  { Private bridge implemented by deferred capture surfaces. It deliberately
    stays out of the platform-neutral capture interface. }
  ID3D11CaptureFrameSurfaceAccess = interface(IUnknown)
    ['{A9CD8D22-D21D-4C89-8391-80EC03D6D193}']
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
  end;

  ID3D11DecodedFrameSurfaceAccess = interface(IUnknown)
    ['{D3745993-F19B-4E58-A172-F207F3415C26}']
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    function GetD3D11SubresourceIndex: Cardinal;
  end;

  ID3D10Multithread = interface(IUnknown)
    ['{9B7E4E00-342C-4106-A19F-4F2704F689F0}']
    procedure Enter; stdcall;
    procedure Leave; stdcall;
    function SetMultithreadProtected(AProtected: LongBool): LongBool; stdcall;
    function GetMultithreadProtected: LongBool; stdcall;
  end;

  IDXGIObject = interface(IUnknown)
    ['{AEC22FB8-76F3-4639-9BE0-28EB43A67A2E}']
    procedure Reserved3; stdcall;
    procedure Reserved4; stdcall;
    procedure Reserved5; stdcall;
    function GetParent(constref AIID: TGUID; out AParent): HRESULT; stdcall;
  end;

  IDXGIDevice = interface(IDXGIObject)
    ['{54EC77FA-1377-44E6-8C32-88FD5F44C84C}']
    function GetAdapter(out AAdapter: IDXGIAdapter): HRESULT; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
  end;

  IDXGIAdapter = interface(IDXGIObject)
    ['{2411E7E1-12AC-4CCF-BD14-9798E8534DC0}']
    function EnumOutputs(AOutput: Cardinal;
      out AResult: IDXGIOutput): HRESULT; stdcall;
    { GetDesc occupies vtable slot 9, after the three IUnknown entries, the
      four IDXGIObject entries and EnumOutputs. Verified against the Windows
      SDK 10.0.26100.0 header shared/dxgi.h, which declares this interface as
      EnumOutputs, GetDesc, CheckInterfaceSupport in that order; the Learn
      reference page lists the three alphabetically and must not be used for
      this. A method placed at the wrong slot still compiles and then calls
      whatever address is really there, so do not reorder from memory. }
    function GetDesc(out ADesc: TDXGIAdapterDesc): HRESULT; stdcall;
    procedure Reserved9; stdcall;
  end;

  IDXGIFactory2 = interface(IDXGIObject)
    ['{50C83A1C-E072-4C48-87B0-3630FA36A6D0}']
    procedure Reserved7; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    procedure Reserved14; stdcall;
    function CreateSwapChainForHwnd(ADevice: IUnknown; AWindow: HWND;
      const ADesc: TDXGISwapChainDesc1; AFullscreenDesc: Pointer;
      ARestrictToOutput: IUnknown; out ASwapChain: IDXGISwapChain1): HRESULT;
      stdcall;
  end;

  IDXGIDeviceSubObject = interface(IDXGIObject)
    ['{3D3E0379-F9DE-4D58-BB6C-18D62992F1A6}']
    function GetDevice(constref AIID: TGUID; out ADevice): HRESULT; stdcall;
  end;

  { Both from SDK 10.0.26100.0 shared/dxgi.h; both inherit the eight
    IDXGIDeviceSubObject slots. Trailing methods this project never calls are
    omitted, which is safe for vtable dispatch. }
  IDXGIResource = interface(IDXGIDeviceSubObject)
    ['{035F3AB4-482E-4E50-B41F-8A7F8BD8960B}']
    function GetSharedHandle(out AHandle: THandle): HRESULT; stdcall;
  end;

  IDXGIKeyedMutex = interface(IDXGIDeviceSubObject)
    ['{9D8E1289-D7B3-465F-8126-250E349AF85D}']
    function AcquireSync(AKey: QWord;
      AMilliseconds: DWORD): HRESULT; stdcall;
    function ReleaseSync(AKey: QWord): HRESULT; stdcall;
  end;

  IDXGISwapChain = interface(IDXGIDeviceSubObject)
    ['{310D36A0-D2E7-4C0A-AA04-6A9D23B8886A}']
    function Present(ASyncInterval, AFlags: Cardinal): HRESULT; stdcall;
    function GetBuffer(ABuffer: Cardinal; constref AIID: TGUID;
      out ASurface): HRESULT; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    function ResizeBuffers(ABufferCount, AWidth, AHeight: Cardinal;
      ANewFormat: TDXGIFormat; ASwapChainFlags: Cardinal): HRESULT; stdcall;
    procedure Reserved14; stdcall;
    procedure Reserved15; stdcall;
    procedure Reserved16; stdcall;
    procedure Reserved17; stdcall;
  end;

  IDXGISwapChain1 = interface(IDXGISwapChain)
    ['{790A45F7-0D42-4876-983A-0A55CFE6F4AA}']
    procedure Reserved18; stdcall;
    procedure Reserved19; stdcall;
    procedure Reserved20; stdcall;
    procedure Reserved21; stdcall;
    procedure Reserved22; stdcall;
    procedure Reserved23; stdcall;
    procedure Reserved24; stdcall;
    procedure Reserved25; stdcall;
    procedure Reserved26; stdcall;
    procedure Reserved27; stdcall;
    procedure Reserved28; stdcall;
  end;

  IDXGISwapChain2 = interface(IDXGISwapChain1)
    ['{A8BE2AC4-199F-4946-B331-79599FB98DE7}']
    function SetSourceSize(AWidth, AHeight: Cardinal): HRESULT; stdcall;
    function GetSourceSize(out AWidth, AHeight: Cardinal): HRESULT; stdcall;
    function SetMaximumFrameLatency(AMaxLatency: Cardinal): HRESULT; stdcall;
    function GetMaximumFrameLatency(out AMaxLatency: Cardinal): HRESULT; stdcall;
    function GetFrameLatencyWaitableObject: THandle; stdcall;
    function SetMatrixTransform(AMatrix: Pointer): HRESULT; stdcall;
    function GetMatrixTransform(AMatrix: Pointer): HRESULT; stdcall;
  end;

  IDXGIOutput = interface(IDXGIObject)
    ['{AE02EEDB-C735-4690-8D52-5A8DC20213AA}']
    function GetDesc(out ADesc: TDXGIOutputDesc): HRESULT; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    procedure Reserved14; stdcall;
    procedure Reserved15; stdcall;
    procedure Reserved16; stdcall;
    procedure Reserved17; stdcall;
    procedure Reserved18; stdcall;
  end;

  IDXGIOutput1 = interface(IDXGIOutput)
    ['{00CDDEA8-939B-4B83-A340-A685226666CC}']
    procedure Reserved19; stdcall;
    procedure Reserved20; stdcall;
    procedure Reserved21; stdcall;
    function DuplicateOutput(const ADevice: IUnknown;
      out ADuplication: IDXGIOutputDuplication): HRESULT; stdcall;
  end;

  IDXGIOutputDuplication = interface(IDXGIObject)
    ['{191CFAC3-A341-470D-B26E-A864F428319C}']
    procedure Reserved7; stdcall;
    function AcquireNextFrame(ATimeoutMilliseconds: Cardinal;
      out AFrameInfo: TDXGIOutDuplFrameInfo;
      out ADesktopResource: IUnknown): HRESULT; stdcall;
    function GetFrameDirtyRects(ABufferSize: Cardinal; ABuffer: PRect;
      out ARequiredBytes: Cardinal): HRESULT; stdcall;
    function GetFrameMoveRects(ABufferSize: Cardinal; ABuffer: PDXGIOutDuplMoveRect;
      out ARequiredBytes: Cardinal): HRESULT; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    function ReleaseFrame: HRESULT; stdcall;
  end;

  ID3D11DeviceChild = interface(IUnknown)
    ['{1841E5C8-16B0-489B-BCC8-44CFB0D5DEAE}']
    procedure Reserved3; stdcall;
    procedure Reserved4; stdcall;
    procedure Reserved5; stdcall;
    procedure Reserved6; stdcall;
  end;

  ID3D11Resource = interface(ID3D11DeviceChild)
    ['{DC8E63F3-D12B-4952-B47B-5E45026A862D}']
    procedure Reserved7; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
  end;

  ID3D11Texture2D = interface(ID3D11Resource)
    ['{6F15AAF2-D208-4E89-9AB4-489535D34F9C}']
    procedure GetDesc(out ADesc: TD3D11Texture2DDesc); stdcall;
  end;

  ID3D11Device = interface(IUnknown)
    ['{DB6F6DDB-AC77-4E88-8253-819DF9BBF140}']
    procedure Reserved3; stdcall;
    procedure Reserved4; stdcall;
    function CreateTexture2D(const ADesc: TD3D11Texture2DDesc;
      AInitialData: Pointer; out ATexture: ID3D11Texture2D): HRESULT; stdcall;
    procedure Reserved6; stdcall;
    procedure Reserved7; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    procedure Reserved14; stdcall;
    procedure Reserved15; stdcall;
    procedure Reserved16; stdcall;
    procedure Reserved17; stdcall;
    procedure Reserved18; stdcall;
    procedure Reserved19; stdcall;
    procedure Reserved20; stdcall;
    procedure Reserved21; stdcall;
    procedure Reserved22; stdcall;
    procedure Reserved23; stdcall;
    procedure Reserved24; stdcall;
    procedure Reserved25; stdcall;
    procedure Reserved26; stdcall;
    procedure Reserved27; stdcall;
    { Slot 28 (zero-based), between CreateDeferredContext and
      CheckFormatSupport. Verified against the Windows SDK 10.0.26100.0
      header um/d3d11.h, whose vtable declares ...CreateQuery,
      CreatePredicate, CreateCounter, CreateDeferredContext,
      OpenSharedResource, CheckFormatSupport... A method bound at the wrong
      slot compiles and then calls whatever address is really there, so do
      not renumber from memory. }
    function OpenSharedResource(AHandle: THandle; constref AIID: TGUID;
      out AResource): HRESULT; stdcall;
  end;

  ID3D11DeviceContext = interface(ID3D11DeviceChild)
    ['{C0BFA96C-E089-44FB-8EAF-26F8796190DA}']
    procedure Reserved7; stdcall;
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
    procedure Reserved11; stdcall;
    procedure Reserved12; stdcall;
    procedure Reserved13; stdcall;
    function Map(const AResource: ID3D11Resource; ASubresource: Cardinal;
      AMapType: TD3D11Map; AMapFlags: Cardinal;
      out AMapped: TD3D11MappedSubresource): HRESULT; stdcall;
    procedure Unmap(const AResource: ID3D11Resource;
      ASubresource: Cardinal); stdcall;
    procedure Reserved16; stdcall;
    procedure Reserved17; stdcall;
    procedure Reserved18; stdcall;
    procedure Reserved19; stdcall;
    procedure Reserved20; stdcall;
    procedure Reserved21; stdcall;
    procedure Reserved22; stdcall;
    procedure Reserved23; stdcall;
    procedure Reserved24; stdcall;
    procedure Reserved25; stdcall;
    procedure Reserved26; stdcall;
    procedure Reserved27; stdcall;
    procedure Reserved28; stdcall;
    procedure Reserved29; stdcall;
    procedure Reserved30; stdcall;
    procedure Reserved31; stdcall;
    procedure Reserved32; stdcall;
    procedure Reserved33; stdcall;
    procedure Reserved34; stdcall;
    procedure Reserved35; stdcall;
    procedure Reserved36; stdcall;
    procedure Reserved37; stdcall;
    procedure Reserved38; stdcall;
    procedure Reserved39; stdcall;
    procedure Reserved40; stdcall;
    procedure Reserved41; stdcall;
    procedure Reserved42; stdcall;
    procedure Reserved43; stdcall;
    procedure Reserved44; stdcall;
    procedure Reserved45; stdcall;
    { Slot 46 (zero-based), immediately before CopyResource; SDK
      10.0.26100.0 um/d3d11.h. ASourceBox is a pointer so nil can select the
      whole subresource, which for NV12 carries both planes in one copy. }
    procedure CopySubresourceRegion(const ADestination: ID3D11Resource;
      ADestinationSubresource, ADestinationX, ADestinationY,
      ADestinationZ: Cardinal; const ASource: ID3D11Resource;
      ASourceSubresource: Cardinal; ASourceBox: Pointer); stdcall;
    procedure CopyResource(const ADestination,
      ASource: ID3D11Resource); stdcall;
    procedure UpdateSubresource(const ADestination: ID3D11Resource;
      ADestinationSubresource: Cardinal; ADestinationBox: Pointer;
      ASourceData: Pointer; ASourceRowPitch,
      ASourceDepthPitch: Cardinal); stdcall;
  end;

function D3D11CreateDevice(AAdapter: Pointer; ADriverType: Cardinal;
  ASoftware: HMODULE; AFlags: Cardinal; AFeatureLevels: Pointer;
  AFeatureLevelCount, ASdkVersion: Cardinal; out ADevice: ID3D11Device;
  out AFeatureLevel: TD3DFeatureLevel;
  out AImmediateContext: ID3D11DeviceContext): HRESULT; stdcall;
  external 'd3d11.dll';

function HResultHex(AResult: HRESULT): string;
function IsDxgiResult(AResult: HRESULT; AValue: Cardinal): Boolean;

implementation

uses
  SysUtils;

function HResultHex(AResult: HRESULT): string;
begin
  Result := IntToHex(Cardinal(AResult), 8);
end;

function IsDxgiResult(AResult: HRESULT; AValue: Cardinal): Boolean;
begin
  Result := Cardinal(AResult) = AValue;
end;

end.
