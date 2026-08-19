unit D3D11DxgiMinimal;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Windows;

const
  D3D11_CREATE_DEVICE_BGRA_SUPPORT = $20;
  D3D11_CPU_ACCESS_READ = $20000;
  D3D11_MAP_READ = 1;
  D3D11_SDK_VERSION = 7;
  D3D11_USAGE_STAGING = 3;
  D3D_DRIVER_TYPE_HARDWARE = 1;
  DXGI_FORMAT_B8G8R8A8_UNORM = 87;

type
  TD3DFeatureLevel = Cardinal;
  TD3D11Map = Cardinal;
  TD3D11Usage = Cardinal;
  TDXGIFormat = Cardinal;

  TDXGISampleDesc = record
    Count: Cardinal;
    Quality: Cardinal;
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

  IDXGIObject = interface(IUnknown)
    ['{AEC22FB8-76F3-4639-9BE0-28EB43A67A2E}']
    procedure Reserved3; stdcall;
    procedure Reserved4; stdcall;
    procedure Reserved5; stdcall;
    procedure Reserved6; stdcall;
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
    procedure Reserved8; stdcall;
    procedure Reserved9; stdcall;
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
    procedure Reserved9; stdcall;
    procedure Reserved10; stdcall;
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
    procedure Reserved46; stdcall;
    procedure CopyResource(const ADestination,
      ASource: ID3D11Resource); stdcall;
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
