program D3D11VideoProcessorTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  ActiveX,
  D3D11DxgiMinimal,
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf,
  MediaFoundationMinimal,
  SysUtils,
  Windows,
  WindowsD3D11VideoProcessor,
  WindowsMediaFoundationHardwareH264Encoder;

type
  TTestD3D11Surface = class(TInterfacedObject, ICaptureFrameSurface,
    ID3D11CaptureFrameSurfaceAccess)
  private
    FContext: ID3D11DeviceContext;
    FDevice: ID3D11Device;
    FTexture: ID3D11Texture2D;
  public
    constructor Create(const ADevice: ID3D11Device;
      const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
    function BackendName: string;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

  TPacketSink = class(TInterfacedObject, IEncodedVideoPacketSink)
  public
    EndPackets: Cardinal;
    FramePackets: Cardinal;
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
  end;

constructor TTestD3D11Surface.Create(const ADevice: ID3D11Device;
  const AContext: ID3D11DeviceContext; const ATexture: ID3D11Texture2D);
begin
  inherited Create;
  FDevice := ADevice;
  FContext := AContext;
  FTexture := ATexture;
end;

function TTestD3D11Surface.BackendName: string;
begin
  Result := 'D3D11 test texture';
end;

function TTestD3D11Surface.GetD3D11Context: ID3D11DeviceContext;
begin
  Result := FContext;
end;

function TTestD3D11Surface.GetD3D11Device: ID3D11Device;
begin
  Result := FDevice;
end;

function TTestD3D11Surface.GetD3D11Texture: ID3D11Texture2D;
begin
  Result := FTexture;
end;

procedure TTestD3D11Surface.Materialize(out APixels: TBytes;
  out AStride: Cardinal);
begin
  raise Exception.Create('The DXGI encoder input unexpectedly requested CPU readback');
end;

procedure TPacketSink.ConsumePacket(const APacket: TEncodedVideoPacket);
begin
  if vpfEndOfStream in APacket.Flags then
    Inc(EndPackets)
  else
    Inc(FramePackets);
end;

procedure Check(AStatus: HRESULT; const AOperation: string);
begin
  if AStatus < 0 then
    raise Exception.CreateFmt('%s failed: 0x%.8x',
      [AOperation, Cardinal(AStatus)]);
end;

var
  Buffer: IMFMediaBuffer;
  ComStatus: HRESULT;
  Context: ID3D11DeviceContext;
  Converter: TWindowsD3D11Nv12Converter;
  Desc: TD3D11Texture2DDesc;
  Device: ID3D11Device;
  Encoder: IVideoEncoder;
  FeatureLevel: TD3DFeatureLevel;
  Frame: TCaptureFrame;
  Sink: TPacketSink;
  SinkInterface: IEncodedVideoPacketSink;
  Texture: ID3D11Texture2D;
begin
  ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if (ComStatus < 0) and
    (Cardinal(ComStatus) <> Cardinal(RPC_E_CHANGED_MODE)) then
    Check(ComStatus, 'CoInitializeEx');
  try
    Check(MFStartup(MF_VERSION, MFSTARTUP_FULL), 'MFStartup');
    try
      Check(D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT, nil, 0, D3D11_SDK_VERSION, Device,
        FeatureLevel, Context), 'D3D11CreateDevice');
      Desc := Default(TD3D11Texture2DDesc);
      Desc.Width := 640;
      Desc.Height := 360;
      Desc.MipLevels := 1;
      Desc.ArraySize := 1;
      Desc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
      Desc.SampleDesc.Count := 1;
      Desc.Usage := D3D11_USAGE_DEFAULT;
      Check(Device.CreateTexture2D(Desc, nil, Texture),
        'ID3D11Device.CreateTexture2D(BGRA)');
      Converter := TWindowsD3D11Nv12Converter.Create(Device, Context,
        Desc.Width, Desc.Height, 30, 1);
      try
        Buffer := Converter.ConvertToNv12Buffer(Texture);
        if not Assigned(Buffer) then
          raise Exception.Create('DXGI-backed NV12 Media Foundation buffer is nil');
        if not Assigned(Converter.DeviceManager) then
          raise Exception.Create('DXGI device manager is nil');
      finally
        Converter.Free;
      end;
      Frame := Default(TCaptureFrame);
      Frame.Width := Desc.Width;
      Frame.Height := Desc.Height;
      Frame.Stride := Desc.Width * 4;
      Frame.PixelFormat := cpfBgra32;
      Frame.TimestampMilliseconds := GetTickCount64;
      Frame.Surface := TTestD3D11Surface.Create(Device, Context, Texture);
      Sink := TPacketSink.Create;
      SinkInterface := Sink;
      Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
      Encoder.Configure(DefaultH264EncoderConfiguration(Desc.Width,
        Desc.Height, 30, 1500000));
      Encoder.EncodeFrame(Frame, SinkInterface);
      Encoder.Drain(SinkInterface);
      if (Sink.FramePackets = 0) or (Sink.EndPackets <> 1) then
        raise Exception.Create('DXGI-backed hardware encoder produced no complete stream');
      if Pos('D3D11 BGRA-to-NV12 DXGI input', Encoder.EncoderName) = 0 then
        raise Exception.Create('Hardware encoder did not keep the D3D11 input path active: ' +
          Encoder.EncoderName);
      WriteLn(Format('LetsAssist D3D11 BGRA-to-NV12 DXGI encoder test: OK ' +
        '(%d packets)', [Sink.FramePackets]));
    finally
      Check(MFShutdown, 'MFShutdown');
    end;
  finally
    if ComStatus >= 0 then
      CoUninitialize;
  end;
end.
