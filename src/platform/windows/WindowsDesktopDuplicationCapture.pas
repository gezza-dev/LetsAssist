unit WindowsDesktopDuplicationCapture;

{$mode objfpc}{$H+}
{$interfaces com}
{$pointermath on}

interface

uses
  D3D11DxgiMinimal,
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
    FStaging: ID3D11Texture2D;
    FStagingDesc: TD3D11Texture2DDesc;
    FRegion: TCaptureRegion;
    procedure CreateDuplication;
    procedure EnsureStaging(const ASourceDesc: TD3D11Texture2DDesc);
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

implementation

const
  DXGI_ERROR_NOT_FOUND_VALUE = $887A0002;
  DXGI_ERROR_WAIT_TIMEOUT_VALUE = $887A0027;
  FRAME_TIMEOUT_MS = 50;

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
  Result := 'Windows Desktop Duplication (D3D11/DXGI)';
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
begin
  Status := D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
    D3D11_CREATE_DEVICE_BGRA_SUPPORT, nil, 0, D3D11_SDK_VERSION, FDevice,
    FeatureLevel, FContext);
  CheckHResult(Status, 'D3D11CreateDevice');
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

procedure TWindowsDesktopDuplicationCapture.EnsureStaging(
  const ASourceDesc: TD3D11Texture2DDesc);
var
  StagingDesc: TD3D11Texture2DDesc;
begin
  if Assigned(FStaging) and (FStagingDesc.Width = ASourceDesc.Width) and
    (FStagingDesc.Height = ASourceDesc.Height) and
    (FStagingDesc.Format = ASourceDesc.Format) then
    Exit;
  FStaging := nil;
  StagingDesc := ASourceDesc;
  StagingDesc.Usage := D3D11_USAGE_STAGING;
  StagingDesc.BindFlags := 0;
  StagingDesc.CPUAccessFlags := D3D11_CPU_ACCESS_READ;
  StagingDesc.MiscFlags := 0;
  CheckHResult(FDevice.CreateTexture2D(StagingDesc, nil, FStaging),
    'ID3D11Device.CreateTexture2D');
  FStagingDesc := StagingDesc;
end;

procedure TWindowsDesktopDuplicationCapture.ReleaseResources;
begin
  FStaging := nil;
  FDuplication := nil;
  FContext := nil;
  FDevice := nil;
  FStagingDesc := Default(TD3D11Texture2DDesc);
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
  ByteCount: QWord;
  DesktopResource: IUnknown;
  FrameInfo: TDXGIOutDuplFrameInfo;
  Mapped: TD3D11MappedSubresource;
  MappedResource: ID3D11Resource;
  Row: Cardinal;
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
    Exit;
  CheckHResult(Status, 'IDXGIOutputDuplication.AcquireNextFrame');
  try
    if not Supports(DesktopResource, ID3D11Texture2D, SourceTexture) then
      raise EDesktopDuplicationCapture.Create(
        'Duplicated desktop resource is not an ID3D11Texture2D');
    SourceDesc := Default(TD3D11Texture2DDesc);
    SourceTexture.GetDesc(SourceDesc);
    if SourceDesc.Format <> DXGI_FORMAT_B8G8R8A8_UNORM then
      raise EDesktopDuplicationCapture.CreateFmt(
        'Unsupported duplicated desktop format: %d', [SourceDesc.Format]);
    EnsureStaging(SourceDesc);

    SourceResource := SourceTexture;
    MappedResource := FStaging;
    FContext.CopyResource(MappedResource, SourceResource);
    Mapped := Default(TD3D11MappedSubresource);
    CheckHResult(FContext.Map(MappedResource, 0, D3D11_MAP_READ, 0, Mapped),
      'ID3D11DeviceContext.Map');
    try
      AFrame.Width := SourceDesc.Width;
      AFrame.Height := SourceDesc.Height;
      AFrame.Stride := SourceDesc.Width * 4;
      AFrame.PixelFormat := cpfBgra32;
      AFrame.TimestampMilliseconds := GetTickCount64;
      ByteCount := CaptureFrameByteCount(AFrame);
      if ByteCount > High(SizeInt) then
        raise EDesktopDuplicationCapture.Create('Captured frame is too large');
      if Mapped.RowPitch < AFrame.Stride then
        raise EDesktopDuplicationCapture.Create('Mapped row pitch is invalid');
      SetLength(AFrame.Pixels, SizeInt(ByteCount));
      for Row := 0 to AFrame.Height - 1 do
        Move((PByte(Mapped.Data) + QWord(Row) * Mapped.RowPitch)^,
          AFrame.Pixels[QWord(Row) * AFrame.Stride], AFrame.Stride);
      Result := True;
    finally
      FContext.Unmap(MappedResource, 0);
    end;
  finally
    SourceResource := nil;
    SourceTexture := nil;
    DesktopResource := nil;
    Status := FDuplication.ReleaseFrame;
    if Result then
      CheckHResult(Status, 'IDXGIOutputDuplication.ReleaseFrame');
  end;
end;

end.
