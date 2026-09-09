unit WindowsD3D11Nv12Preparation;
{$mode objfpc}{$H+}
{$interfaces com}
interface
uses SysUtils, Windows, ActiveX, LetsAssistCaptureIntf, LetsAssistNv12Preparation,
  D3D11DxgiMinimal, WindowsD3D11VideoProcessor, MediaFoundationMinimal;
type
  TWindowsD3D11Nv12Preparation = class(TInterfacedObject, INv12Preparation)
  private
    FDevice: ID3D11Device;
    FContext: ID3D11DeviceContext;
    FStaging: ID3D11Texture2D;
    FConverter: TWindowsD3D11Nv12Converter;
    FWidth, FHeight, FFPSNum, FFPSDen: Cardinal;
    FCom, FMF: Boolean;
    procedure ReleaseDevice;
    function PrepareTexture(const Frame: TCaptureFrame; FPSNum, FPSDen: Cardinal;
      out NV12: ID3D11Texture2D; out Times: TNv12PreparationTimes): Boolean;
  public
    destructor Destroy; override;
    function TryPrepareGpu(const Frame: TCaptureFrame; FPSNum, FPSDen: Cardinal;
      out Surface: INv12GpuSurface; out Times: TNv12PreparationTimes): Boolean;
    function TryPrepare(const Frame: TCaptureFrame; FPSNum, FPSDen: Cardinal;
      out Pixels: TBytes; out Times: TNv12PreparationTimes): Boolean;
  end;
function VideoPreparationMicroseconds: QWord;
implementation
{ ID3D11DeviceContext::Flush is slot 111 in Windows SDK 10.0.26100.0.
  Submit pending capture copies before handing the texture to the video engine.
  This does not wait for GPU completion; Map below is the readback fence. }
type TFlushContext = procedure(Self: Pointer); stdcall;
  TNv12GpuSurface = class(TInterfacedObject, INv12GpuSurface)
    Device: ID3D11Device;
    Texture: ID3D11Texture2D;
    function NativeDevice: Pointer;
    function NativeTexture: Pointer;
  end;
function TNv12GpuSurface.NativeDevice: Pointer;
begin Result:=Pointer(Device); end;
function TNv12GpuSurface.NativeTexture: Pointer;
begin Result:=Pointer(Texture); end;
function VideoPreparationMicroseconds: QWord;
var Counter, Frequency: Int64;
begin
  QueryPerformanceFrequency(Frequency); QueryPerformanceCounter(Counter);
  Result := QWord(Counter div Frequency) * 1000000 +
    QWord(Counter mod Frequency) * 1000000 div QWord(Frequency);
end;
procedure Check(Status: HRESULT; const Operation: string);
begin
  if Status < 0 then raise EWindowsD3D11VideoProcessor.CreateFmt(
    '%s failed: 0x%.8x', [Operation, Cardinal(Status)]);
end;
procedure TWindowsD3D11Nv12Preparation.ReleaseDevice;
begin
  FStaging := nil; FreeAndNil(FConverter); FContext := nil; FDevice := nil;
end;
destructor TWindowsD3D11Nv12Preparation.Destroy;
begin
  ReleaseDevice;
  if FMF then MFShutdown;
  if FCom then CoUninitialize;
  inherited Destroy;
end;
function TWindowsD3D11Nv12Preparation.PrepareTexture(const Frame: TCaptureFrame;
  FPSNum, FPSDen: Cardinal; out NV12: ID3D11Texture2D; out Times: TNv12PreparationTimes): Boolean;
var Surface: ID3D11CaptureFrameSurfaceAccess;
    Device: ID3D11Device; Context: ID3D11DeviceContext;
    Texture: ID3D11Texture2D; Guard: ID3D10Multithread;
    SourceDesc: TD3D11Texture2DDesc;
    Status: HRESULT; Started: QWord;
begin
  Result := False; NV12 := nil; Times := Default(TNv12PreparationTimes);
  if not Assigned(Frame.Surface) or
    not Supports(Frame.Surface, ID3D11CaptureFrameSurfaceAccess, Surface) then Exit;
  if (Frame.Width=0) or (Frame.Height=0) or ((Frame.Width or Frame.Height) and 1<>0) or
    (Frame.PixelFormat<>cpfBgra32) or (QWord(Frame.Width)*Frame.Height>16777216) then
    raise EWindowsD3D11VideoProcessor.Create('Invalid NV12 preparation geometry');
  Started := VideoPreparationMicroseconds;
  Device := Surface.GetD3D11Device; Context := Surface.GetD3D11Context;
  Texture := Surface.GetD3D11Texture;
  if (Device=nil) or (Context=nil) or (Texture=nil) then
    raise EWindowsD3D11VideoProcessor.Create('GPU capture surface is incomplete');
  Texture.GetDesc(SourceDesc);
  if (SourceDesc.Width<>Frame.Width) or (SourceDesc.Height<>Frame.Height) or
    (SourceDesc.Format<>DXGI_FORMAT_B8G8R8A8_UNORM) or
    (SourceDesc.ArraySize<>1) or (SourceDesc.MipLevels<>1) then
    raise EWindowsD3D11VideoProcessor.Create('GPU capture texture does not match the frame');
  if not Supports(Device, ID3D10Multithread, Guard) or
    not Guard.GetMultithreadProtected then
    raise EWindowsD3D11VideoProcessor.Create('GPU context requires multithread protection');
  if not FMF then
  begin
    Status := CoInitializeEx(nil, COINIT_MULTITHREADED);
    if (Status<0) and (Cardinal(Status)<>Cardinal(RPC_E_CHANGED_MODE)) then Check(Status,'CoInitializeEx');
    FCom := Status>=0;
    try
      Check(MFStartup(MF_VERSION, MFSTARTUP_FULL),'MFStartup'); FMF:=True;
    except
      if FCom then CoUninitialize; FCom:=False; raise;
    end;
  end;
  if (FDevice<>Device) or (FContext<>Context) or (FWidth<>Frame.Width) or
    (FHeight<>Frame.Height) or (FFPSNum<>FPSNum) or (FFPSDen<>FPSDen) then
  begin
    ReleaseDevice;
    FDevice:=Device; FContext:=Context; FWidth:=Frame.Width; FHeight:=Frame.Height;
    FFPSNum:=FPSNum; FFPSDen:=FPSDen;
    try
      FConverter:=TWindowsD3D11Nv12Converter.Create(Device,Context,FWidth,FHeight,FPSNum,FPSDen);
    except
      ReleaseDevice; raise;
    end;
  end;
  Times.SetupUs:=VideoPreparationMicroseconds-Started;
  Started:=VideoPreparationMicroseconds;
  { The converter mutates shared video-context state. Keep the complete blit
    atomic with respect to other users of the capture device. D3D multithread
    protection serializes individual immediate-context operations afterwards. }
  Guard.Enter;
  try
    TFlushContext(PPointer(PPointer(Pointer(Context))^)[111])(Pointer(Context));
    NV12:=FConverter.ConvertToTexture(Texture);
  finally Guard.Leave; end;
  Times.SubmitUs:=VideoPreparationMicroseconds-Started;
  Result:=True;
end;
function TWindowsD3D11Nv12Preparation.TryPrepareGpu(const Frame: TCaptureFrame;
  FPSNum, FPSDen: Cardinal; out Surface: INv12GpuSurface; out Times: TNv12PreparationTimes): Boolean;
var Texture: ID3D11Texture2D; S: TNv12GpuSurface;
begin
  Surface:=nil;
  Result:=PrepareTexture(Frame,FPSNum,FPSDen,Texture,Times);
  if not Result then Exit;
  S:=TNv12GpuSurface.Create;Surface:=S;S.Device:=FDevice;S.Texture:=Texture;
end;
function TWindowsD3D11Nv12Preparation.TryPrepare(const Frame: TCaptureFrame;
  FPSNum, FPSDen: Cardinal; out Pixels: TBytes; out Times: TNv12PreparationTimes): Boolean;
var NV12: ID3D11Texture2D; Desc: TD3D11Texture2DDesc;
    InputResource,OutputResource: ID3D11Resource; Mapped: TD3D11MappedSubresource;
    Started: QWord; Row: Cardinal;
begin
  Pixels:=nil;
  Result:=PrepareTexture(Frame,FPSNum,FPSDen,NV12,Times);
  if not Result then Exit;
  if FStaging=nil then begin
    Desc:=Default(TD3D11Texture2DDesc);
    Desc.Width:=FWidth;Desc.Height:=FHeight;Desc.MipLevels:=1;Desc.ArraySize:=1;
    Desc.Format:=DXGI_FORMAT_NV12;Desc.SampleDesc.Count:=1;
    Desc.Usage:=D3D11_USAGE_STAGING;Desc.CPUAccessFlags:=D3D11_CPU_ACCESS_READ;
    Check(FDevice.CreateTexture2D(Desc,nil,FStaging),'Create NV12 staging texture');
  end;
  Started:=VideoPreparationMicroseconds;
  InputResource:=NV12; OutputResource:=FStaging;
  FContext.CopyResource(OutputResource,InputResource);
  Mapped:=Default(TD3D11MappedSubresource);
  Check(FContext.Map(OutputResource,0,D3D11_MAP_READ,0,Mapped),'Map NV12 staging texture');
  try
    if (Mapped.Data=nil) or (Mapped.RowPitch<FWidth) then
      raise EWindowsD3D11VideoProcessor.Create('Invalid NV12 mapped row pitch');
    SetLength(Pixels,QWord(FWidth)*FHeight*3 div 2);
    { Chroma begins after Height rows at the driver's row pitch, not Width.
      The staging texture has exactly the configured height (no padded pool). }
    for Row:=0 to FHeight+FHeight div 2-1 do
      Move((PByte(Mapped.Data)+QWord(Row)*Mapped.RowPitch)^,
        Pixels[QWord(Row)*FWidth],FWidth);
  finally FContext.Unmap(OutputResource,0); end;
  Times.ReadbackUs:=VideoPreparationMicroseconds-Started;
  Result:=True;
end;
end.
