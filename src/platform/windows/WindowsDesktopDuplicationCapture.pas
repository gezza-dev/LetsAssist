unit WindowsDesktopDuplicationCapture;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  D3D11DxgiMinimal,
  LetsAssistCaptureActivity,
  LetsAssistCaptureIntf,
  SysUtils,
  Windows;

type
  EDesktopDuplicationCapture = class(Exception);

  TWindowsDesktopDuplicationCapture = class(TInterfacedObject,
    IScreenCapture)
  private
    FActive: Boolean;
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FDuplication: IDXGIOutputDuplication;
    FRegion: TCaptureRegion;
    FActivityScratch: TBytes;
    FLastPresentQpc: Int64;
    procedure CreateDuplication;
    procedure ReleaseResources;
  public
    constructor Create; overload;
    constructor Create(const ARegion: TCaptureRegion); overload;
    destructor Destroy; override;
    function BackendName: string;
    procedure Start;
    procedure Stop;
    function CaptureFrame(out AFrame: TCaptureFrame): Boolean;
    function IsActive: Boolean;
  end;

  { Immutable owned BGRA snapshot, also used for GPU-prepared capture frames. }
  TD3D11CaptureFrameSurface = class(TInterfacedObject, ICaptureFrameSurface,
    ID3D11CaptureFrameSurfaceAccess)
  private
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FTexture: ID3D11Texture2D;
  public
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
    function BackendName: string;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

implementation

uses WindowsDxgiCaptureActivity;

const
  DXGI_ERROR_NOT_FOUND_VALUE = $887A0002;
  DXGI_ERROR_WAIT_TIMEOUT_VALUE = $887A0027;
  FRAME_TIMEOUT_MS = 50;

procedure CheckHResult(AResult: HRESULT; const AOperation: string); forward;

constructor TD3D11CaptureFrameSurface.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
begin
  inherited Create;
  FDevice := ADevice;
  FContext := AContext;
  FTexture := ATexture;
end;

function TD3D11CaptureFrameSurface.BackendName: string;
begin
  Result := 'D3D11 texture with deferred readback';
end;

function TD3D11CaptureFrameSurface.GetD3D11Device: ID3D11Device;
begin
  Result := FDevice;
end;

function TD3D11CaptureFrameSurface.GetD3D11Context: ID3D11DeviceContext;
begin
  Result := FContext;
end;

function TD3D11CaptureFrameSurface.GetD3D11Texture: ID3D11Texture2D;
begin
  Result := FTexture;
end;

procedure TD3D11CaptureFrameSurface.Materialize(out APixels: TBytes;
  out AStride: Cardinal);
var
  ByteCount: QWord;
  Desc: TD3D11Texture2DDesc;
  Mapped: TD3D11MappedSubresource;
  MappedResource: ID3D11Resource;
  Row: Cardinal;
  Staging: ID3D11Texture2D;
  StagingDesc: TD3D11Texture2DDesc;
  TextureResource: ID3D11Resource;
begin
  APixels := nil;
  AStride := 0;
  if not Assigned(FTexture) then
    raise EDesktopDuplicationCapture.Create('D3D11 capture surface is unavailable');
  Desc := Default(TD3D11Texture2DDesc);
  FTexture.GetDesc(Desc);
  StagingDesc := Desc;
  StagingDesc.Usage := D3D11_USAGE_STAGING;
  StagingDesc.BindFlags := 0;
  StagingDesc.CPUAccessFlags := D3D11_CPU_ACCESS_READ;
  StagingDesc.MiscFlags := 0;
  CheckHResult(FDevice.CreateTexture2D(StagingDesc, nil, Staging),
    'ID3D11Device.CreateTexture2D(deferred staging)');
  MappedResource := Staging;
  TextureResource := FTexture;
  FContext.CopyResource(MappedResource, TextureResource);
  Mapped := Default(TD3D11MappedSubresource);
  CheckHResult(FContext.Map(MappedResource, 0, D3D11_MAP_READ, 0, Mapped),
    'ID3D11DeviceContext.Map(deferred staging)');
  try
    AStride := Desc.Width * 4;
    if Mapped.RowPitch < AStride then
      raise EDesktopDuplicationCapture.Create('Deferred mapped row pitch is invalid');
    ByteCount := QWord(AStride) * Desc.Height;
    if ByteCount > High(SizeInt) then
      raise EDesktopDuplicationCapture.Create('Deferred frame is too large');
    SetLength(APixels, SizeInt(ByteCount));
    for Row := 0 to Desc.Height - 1 do
      Move((PByte(Mapped.Data) + QWord(Row) * Mapped.RowPitch)^,
        APixels[QWord(Row) * AStride], AStride);
  finally
    FContext.Unmap(MappedResource, 0);
  end;
end;

constructor TWindowsDesktopDuplicationCapture.Create;
begin
  Create(CreateCaptureRegion(0, 0, GetSystemMetrics(SM_CXSCREEN),
    GetSystemMetrics(SM_CYSCREEN)));
end;

constructor TWindowsDesktopDuplicationCapture.Create(
  const ARegion: TCaptureRegion);
begin
  inherited Create;
  ValidateCaptureRegion(ARegion);
  FRegion := ARegion;
end;

procedure CheckHResult(AResult: HRESULT; const AOperation: string);
begin
  if AResult < 0 then
    raise EDesktopDuplicationCapture.CreateFmt('%s failed: 0x%s',
      [AOperation, HResultHex(AResult)]);
end;

function TWindowsDesktopDuplicationCapture.BackendName: string;
begin
  Result := 'Windows Desktop Duplication (D3D11/DXGI, deferred GPU readback)';
end;

procedure TWindowsDesktopDuplicationCapture.CreateDuplication;
var
  Adapter: IDXGIAdapter;
  Desc: TDXGIOutputDesc;
  DxgiDevice: IDXGIDevice;
  FeatureLevel: TD3DFeatureLevel;
  Found: Boolean;
  Output: IDXGIOutput;
  Output1: IDXGIOutput1;
  OutputIndex: Cardinal;
  Status: HRESULT;
  Multithread: ID3D10Multithread;
begin
  Status := D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
    D3D11_CREATE_DEVICE_BGRA_SUPPORT, nil, 0, D3D11_SDK_VERSION, FDevice,
    FeatureLevel, FContext);
  CheckHResult(Status, 'D3D11CreateDevice');
  if not Supports(FDevice, ID3D10Multithread, Multithread) then
    raise EDesktopDuplicationCapture.Create(
      'D3D11 device does not expose multithread protection');
  Multithread.SetMultithreadProtected(True);
  if not Supports(FDevice, IDXGIDevice, DxgiDevice) then
    raise EDesktopDuplicationCapture.Create(
      'D3D11 device does not expose IDXGIDevice');
  CheckHResult(DxgiDevice.GetAdapter(Adapter), 'IDXGIDevice.GetAdapter');

  Found := False;
  OutputIndex := 0;
  repeat
    Output := nil;
    Status := Adapter.EnumOutputs(OutputIndex, Output);
    if IsDxgiResult(Status, DXGI_ERROR_NOT_FOUND_VALUE) then
      Break;
    CheckHResult(Status, 'IDXGIAdapter.EnumOutputs');
    Desc := Default(TDXGIOutputDesc);
    CheckHResult(Output.GetDesc(Desc), 'IDXGIOutput.GetDesc');
    if Desc.AttachedToDesktop and
      (Desc.DesktopCoordinates.Left = FRegion.Left) and
      (Desc.DesktopCoordinates.Top = FRegion.Top) and
      (Desc.DesktopCoordinates.Right = FRegion.Left + Integer(FRegion.Width)) and
      (Desc.DesktopCoordinates.Bottom = FRegion.Top + Integer(FRegion.Height)) then
    begin
      if not Supports(Output, IDXGIOutput1, Output1) then
        raise EDesktopDuplicationCapture.Create(
          'Selected output does not expose IDXGIOutput1');
      CheckHResult(Output1.DuplicateOutput(FDevice, FDuplication),
        'IDXGIOutput1.DuplicateOutput');
      Found := True;
      Break;
    end;
    Inc(OutputIndex);
  until False;

  if not Found then
    raise EDesktopDuplicationCapture.Create(
      'No attached output matches the selected monitor');
end;

procedure TWindowsDesktopDuplicationCapture.ReleaseResources;
begin
  FActivityScratch := nil;
  FLastPresentQpc := 0;
  FDuplication := nil;
  FContext := nil;
  FDevice := nil;
end;

destructor TWindowsDesktopDuplicationCapture.Destroy;
begin
  Stop;
  inherited Destroy;
end;

procedure TWindowsDesktopDuplicationCapture.Start;
begin
  if FActive then
    Exit;
  ReleaseResources;
  try
    CreateDuplication;
    FActive := True;
  except
    ReleaseResources;
    raise;
  end;
end;

procedure TWindowsDesktopDuplicationCapture.Stop;
begin
  FActive := False;
  ReleaseResources;
end;

function TWindowsDesktopDuplicationCapture.IsActive: Boolean;
begin
  Result := FActive;
end;

function TWindowsDesktopDuplicationCapture.CaptureFrame(
  out AFrame: TCaptureFrame): Boolean;
var
  DesktopResource: IUnknown;
  FrameInfo: TDXGIOutDuplFrameInfo;
  OwnedDesc: TD3D11Texture2DDesc;
  OwnedResource: ID3D11Resource;
  OwnedTexture: ID3D11Texture2D;
  SourceDesc: TD3D11Texture2DDesc;
  SourceResource: ID3D11Resource;
  SourceTexture: ID3D11Texture2D;
  Status: HRESULT;
begin
  AFrame := Default(TCaptureFrame);
  Result := False;
  if not FActive then
    raise EDesktopDuplicationCapture.Create(
      'Desktop Duplication capture is not active');

  FrameInfo := Default(TDXGIOutDuplFrameInfo);
  DesktopResource := nil;
  Status := FDuplication.AcquireNextFrame(FRAME_TIMEOUT_MS, FrameInfo,
    DesktopResource);
  if IsDxgiResult(Status, DXGI_ERROR_WAIT_TIMEOUT_VALUE) then
  begin
    AFrame.Activity.Kind := cakTimeout;
    Exit;
  end;
  CheckHResult(Status, 'IDXGIOutputDuplication.AcquireNextFrame');
  try
    { Pointer-only updates have no new desktop pixels. The cursor travels on
      its authenticated control path, so do not encode an unchanged texture. }
    if FrameInfo.LastPresentTime = 0 then
    begin
      AFrame.Activity.Kind := cakPointerOnly;
      Exit;
    end;
    if not Supports(DesktopResource, ID3D11Texture2D, SourceTexture) then
      raise EDesktopDuplicationCapture.Create(
        'Duplicated desktop resource is not an ID3D11Texture2D');
    SourceDesc := Default(TD3D11Texture2DDesc);
    SourceTexture.GetDesc(SourceDesc);
    AFrame.Activity.Kind := cakDesktop;
    AFrame.Activity.RepeatedPresent := (FLastPresentQpc <> 0) and
      (FrameInfo.LastPresentTime = FLastPresentQpc);
    FLastPresentQpc := FrameInfo.LastPresentTime;
    ReadDxgiCaptureActivity(FDuplication, FrameInfo, SourceDesc.Width,
      SourceDesc.Height, FActivityScratch, AFrame.Activity);
    if SourceDesc.Format <> DXGI_FORMAT_B8G8R8A8_UNORM then
      raise EDesktopDuplicationCapture.CreateFmt(
        'Unsupported duplicated desktop format: %d', [SourceDesc.Format]);
    OwnedDesc := SourceDesc;
    OwnedDesc.Usage := D3D11_USAGE_DEFAULT;
    OwnedDesc.CPUAccessFlags := 0;
    OwnedDesc.MiscFlags := 0;
    CheckHResult(FDevice.CreateTexture2D(OwnedDesc, nil, OwnedTexture),
      'ID3D11Device.CreateTexture2D(owned capture surface)');
    SourceResource := SourceTexture;
    OwnedResource := OwnedTexture;
    FContext.CopyResource(OwnedResource, SourceResource);
    AFrame.Width := SourceDesc.Width;
    AFrame.Height := SourceDesc.Height;
    AFrame.Stride := SourceDesc.Width * 4;
    AFrame.PixelFormat := cpfBgra32;
    AFrame.TimestampMilliseconds := GetTickCount64;
    AFrame.Surface := TD3D11CaptureFrameSurface.Create(FDevice, FContext,
      OwnedTexture);
    Result := True;
  finally
    OwnedResource := nil;
    OwnedTexture := nil;
    SourceResource := nil;
    SourceTexture := nil;
    DesktopResource := nil;
    Status := FDuplication.ReleaseFrame;
    CheckHResult(Status, 'IDXGIOutputDuplication.ReleaseFrame');
  end;
end;

end.
