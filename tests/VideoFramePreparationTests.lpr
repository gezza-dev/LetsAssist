program VideoFramePreparationTests;

{$mode objfpc}{$H+}
{$interfaces com}
{$packrecords c}

uses
  ActiveX, D3D11DxgiMinimal, LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf, LetsAssistVideoDecoderIntf,
  LetsAssistVideoFramePreparation, MediaFoundationMinimal, SysUtils, Windows,
  LetsAssistCaptureWorker, LetsAssistVideoEncodingPipeline,
  WindowsD3D11FrameScaler, WindowsDesktopDuplicationCapture,
  WindowsMediaFoundationH264Encoder, WindowsMediaFoundationH264Decoder,
  WindowsMediaFoundationHardwareH264Encoder;

type
  TTextureInitialData = record
    SysMem: Pointer;
    SysMemPitch, SysMemSlicePitch: Cardinal;
  end;
  TCountedSurface = class(TInterfacedObject, ICaptureFrameSurface,
    ID3D11CaptureFrameSurfaceAccess)
  public
    Storage: ICaptureFrameSurface;
    Access: ID3D11CaptureFrameSurfaceAccess;
    ForbidReadback: Boolean;
    function BackendName: string;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;

  TRefusingScaler = class(TInterfacedObject, IVideoFrameScaler)
    function TryScale(const ASource: TCaptureFrame; AWidth, AHeight: Cardinal;
      out ASurface: ICaptureFrameSurface; out AFailure: string): Boolean;
  end;

  TDecodeSink = class(TInterfacedObject, IEncodedVideoPacketSink,
    IDecodedVideoFrameSink, IVideoEncoderConfigurationSink)
  public
    Decoder: IVideoDecoder;
    Width, Height, Frames: Cardinal;
    LastDecodedTimestamp: QWord;
    procedure ConsumePacket(const APacket: TEncodedVideoPacket);
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
    procedure SendConfiguration(const AConfiguration: TVideoEncoderConfiguration);
  end;

var
  Readbacks: Integer;
  Device: ID3D11Device;
  Context: ID3D11DeviceContext;

procedure AssertTrue(AValue: Boolean; const AMessage: string);
begin
  if not AValue then raise Exception.Create(AMessage);
end;

procedure CheckHR(AValue: HRESULT; const AMessage: string);
begin
  if AValue < 0 then
    raise Exception.CreateFmt('%s: 0x%.8x', [AMessage, Cardinal(AValue)]);
end;

function TCountedSurface.BackendName: string;
begin Result := Storage.BackendName; end;
function TCountedSurface.GetD3D11Device: ID3D11Device;
begin Result := Access.GetD3D11Device; end;
function TCountedSurface.GetD3D11Context: ID3D11DeviceContext;
begin Result := Access.GetD3D11Context; end;
function TCountedSurface.GetD3D11Texture: ID3D11Texture2D;
begin Result := Access.GetD3D11Texture; end;
procedure TCountedSurface.Materialize(out APixels: TBytes; out AStride: Cardinal);
begin
  Inc(Readbacks);
  if ForbidReadback then raise Exception.Create('Unexpected source CPU readback');
  Storage.Materialize(APixels, AStride);
end;

function TRefusingScaler.TryScale(const ASource: TCaptureFrame;
  AWidth, AHeight: Cardinal; out ASurface: ICaptureFrameSurface;
  out AFailure: string): Boolean;
begin
  ASurface := nil;
  AFailure := 'Synthetic unsupported video processor';
  Result := False;
end;

procedure CheckColors(const APixels: TBytes; AWidth, AHeight, AStride: Cardinal);
var
  Quadrant, Channel: Integer;
  X, Y, Offset: Cardinal;
  Expected: Byte;
begin
  AssertTrue(Length(APixels) >= QWord(AStride) * AHeight, 'Missing pixel storage');
  for Quadrant := 0 to 3 do
  begin
    X := AWidth div 4 + Cardinal(Quadrant mod 2) * (AWidth div 2);
    Y := AHeight div 4 + Cardinal(Quadrant div 2) * (AHeight div 2);
    Offset := Y * AStride + X * 4;
    for Channel := 0 to 2 do
    begin
      if (Quadrant = 3) or (Channel = 2 - Quadrant) then
        Expected := 255 else Expected := 0;
      AssertTrue(Abs(Integer(APixels[Offset + Channel]) - Expected) < 45,
        Format('Wrong color in quadrant %d channel %d: %d',
          [Quadrant, Channel, APixels[Offset + Channel]]));
    end;
  end;
end;

function MakeSurface(AWidth, AHeight: Cardinal; AForbidReadback: Boolean): TCaptureFrame;
var
  Desc: TD3D11Texture2DDesc;
  Initial: TTextureInitialData;
  Texture: ID3D11Texture2D;
  Pixels: TBytes;
  X, Y, Offset, Quadrant: Cardinal;
  Surface: TCountedSurface;
begin
  SetLength(Pixels, QWord(AWidth) * AHeight * 4);
  for Y := 0 to AHeight - 1 do
    for X := 0 to AWidth - 1 do
    begin
      Quadrant := Ord(X >= AWidth div 2) + 2 * Ord(Y >= AHeight div 2);
      Offset := (Y * AWidth + X) * 4;
      if Quadrant = 3 then
      begin
        Pixels[Offset] := 255;
        Pixels[Offset+1] := 255;
        Pixels[Offset+2] := 255;
      end
      else Pixels[Offset + 2 - Quadrant] := 255;
      Pixels[Offset+3] := 255;
    end;
  Desc := Default(TD3D11Texture2DDesc);
  Desc.Width := AWidth;
  Desc.Height := AHeight;
  Desc.MipLevels := 1;
  Desc.ArraySize := 1;
  Desc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
  Desc.SampleDesc.Count := 1;
  Desc.Usage := D3D11_USAGE_DEFAULT;
  Initial := Default(TTextureInitialData);
  Initial.SysMem := @Pixels[0];
  Initial.SysMemPitch := AWidth * 4;
  CheckHR(Device.CreateTexture2D(Desc, @Initial, Texture), 'Create patterned texture');
  Surface := TCountedSurface.Create;
  Surface.Storage := TD3D11CaptureFrameSurface.Create(Device, Context, Texture);
  Supports(Surface.Storage, ID3D11CaptureFrameSurfaceAccess, Surface.Access);
  Surface.ForbidReadback := AForbidReadback;
  Result := Default(TCaptureFrame);
  Result.Width := AWidth;
  Result.Height := AHeight;
  Result.Stride := AWidth * 4;
  Result.TimestampMilliseconds := GetTickCount64;
  Result.Surface := Surface;
end;

procedure TDecodeSink.ConsumePacket(const APacket: TEncodedVideoPacket);
begin
  if vpfEndOfStream in APacket.Flags then Decoder.Drain(Self)
  else Decoder.DecodePacket(APacket, Self);
end;

procedure TDecodeSink.SendConfiguration(const AConfiguration: TVideoEncoderConfiguration);
begin
  Width := AConfiguration.Width;
  Height := AConfiguration.Height;
  Decoder.Configure(AConfiguration);
end;

procedure TDecodeSink.ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
var
  Pixels: TBytes;
  Stride: Cardinal;
begin
  LastDecodedTimestamp := AFrame.TimestampMilliseconds;
  AssertTrue((AFrame.Width = Width) and (AFrame.Height = Height),
    'Decoded dimensions differ from visible dimensions');
  Pixels := AFrame.Pixels;
  Stride := AFrame.Stride;
  if Assigned(AFrame.Surface) then AFrame.Surface.Materialize(Pixels, Stride);
  CheckColors(Pixels, Width, Height, Stride);
  Inc(Frames);
end;

procedure EncodeDecode(const AFrame: TCaptureFrame; AHardware: Boolean;
  AHardwareDecode: Boolean = True);
var
  Encoder: IVideoEncoder;
  Sink: TDecodeSink;
  SinkIntf: IEncodedVideoPacketSink;
  Configuration: TVideoEncoderConfiguration;
  Index: Integer;
  Frame: TCaptureFrame;
begin
  Sink := TDecodeSink.Create;
  SinkIntf := Sink;
  Sink.Width := AFrame.Width;
  Sink.Height := AFrame.Height;
  Sink.Decoder := TWindowsMediaFoundationH264Decoder.Create(AHardwareDecode);
  Configuration := DefaultH264EncoderConfiguration(AFrame.Width, AFrame.Height, 24, 8000000);
  Sink.Decoder.Configure(Configuration);
  if AHardware then Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create
  else Encoder := TWindowsMediaFoundationH264Encoder.Create;
  try
    Encoder.Configure(Configuration);
    Frame := AFrame; { Borrow source storage; do not erase it at scope exit. }
    for Index := 1 to 4 do
    begin
      Frame.TimestampMilliseconds := 900000 + Index * 41;
      Encoder.EncodeFrame(Frame, SinkIntf);
    end;
    Encoder.Drain(SinkIntf);
    AssertTrue(Sink.Frames = 4, 'Encoder/decoder did not deliver all four images');
    AssertTrue(Sink.LastDecodedTimestamp = Frame.TimestampMilliseconds,
      'H.264 output did not preserve the final sender timestamp used by the watchdog');
    if AHardware then
      AssertTrue(Pos('D3D11 BGRA-to-NV12 DXGI input', Encoder.EncoderName) > 0,
        'Hardware encoder unexpectedly used CPU input: ' + Encoder.EncoderName);
    WriteLn(Format('PASS encode/decode and quadrant colors: %dx%d, hardware encoder/decoder=%s/%s',
      [AFrame.Width, AFrame.Height, BoolToStr(AHardware, True),
       BoolToStr(AHardwareDecode, True)]));
  finally
    Encoder.Reset;
    Encoder := nil;
    Sink.Decoder.Reset;
    SinkIntf := nil;
  end;
end;

procedure TestAdaptivePipeline(const ASource: TCaptureFrame);
var
  Sink: TDecodeSink;
  PacketSink: IEncodedVideoPacketSink;
  ConfigurationSink: IVideoEncoderConfigurationSink;
  Pipeline: TAdaptiveVideoEncodingPipeline;
  PipelineSink: ICaptureFrameSink;
  Encoder: IVideoEncoder;
  Index, Before: Integer;
begin
  Sink := TDecodeSink.Create;
  PacketSink := Sink;
  ConfigurationSink := Sink;
  Sink.Decoder := TWindowsMediaFoundationH264Decoder.Create;
  Encoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
  Pipeline := TAdaptiveVideoEncodingPipeline.Create(Encoder,
    ConfigurationSink, PacketSink, 24, 8000000, 2560, 1440,
    TWindowsD3D11FrameScaler.Create);
  PipelineSink := Pipeline;
  Before := Readbacks;
  try
    for Index := 1 to 4 do Pipeline.ConsumeFrame(ASource);
    Pipeline.Finish;
    AssertTrue((Sink.Frames = 4) and
      (Pipeline.Statistics.Preparation.GpuResizeFrames = 4) and
      (Pipeline.Statistics.Preparation.ReadbackFrames = 0) and
      (Readbacks = Before), 'Adaptive GPU preparation integration failed');
    WriteLn('PASS adaptive capture -> GPU resize -> H.264 -> decoded pixels');
  finally
    PipelineSink := nil;
    Encoder := nil;
    ConfigurationSink := nil;
    Sink.Decoder.Reset;
    PacketSink := nil;
  end;
end;

procedure Run;
var
  Source, Prepared, Retained, NextFrame: TCaptureFrame;
  Statistics, Totals: TVideoFramePreparationStatistics;
  Scaler, Refusing: IVideoFrameScaler;
  Used: Boolean;
  Index, Before: Integer;
  Pixels: TBytes;
  Stride: Cardinal;
begin
  Source := Default(TCaptureFrame);
  Prepared := Default(TCaptureFrame);
  Retained := Default(TCaptureFrame);
  NextFrame := Default(TCaptureFrame);
  Scaler := TWindowsD3D11FrameScaler.Create;
  try
    Source := MakeSurface(1920, 1080, True);
    PrepareEncoderFrame(Source, 2560, 1440, Prepared, Used, Statistics, Scaler);
    AssertTrue(not Used and (Statistics.PassthroughFrames = 1) and
      (Statistics.OutputHeight = 1080) and (Readbacks = 0),
      '1080p must pass through unchanged without readback');
    EncodeDecode(Source, True);
    ClearCaptureFrame(Source);
    Source := MakeSurface(1920, 1080, False);
    EncodeDecode(Source, False);
    EncodeDecode(Source, True, False);
    EncodeDecode(Source, False, False);
    ClearCaptureFrame(Source);
    Source := MakeSurface(3840, 2160, True);
    Before := Readbacks;
    PrepareEncoderFrame(Source, 2560, 1440, Retained, Used, Statistics, Scaler);
    AssertTrue(Used and (Statistics.GpuResizeFrames = 1) and
      (Readbacks = Before), '4K GPU resize fell back: ' + Statistics.LastGpuFailure);
    Retained.Surface.Materialize(Pixels, Stride);
    CheckColors(Pixels, 2560, 1440, Stride);
    Pixels := nil;
    Totals := Default(TVideoFramePreparationStatistics);
    for Index := 1 to 8 do
    begin
      PrepareEncoderFrame(Source, 2560, 1440, Prepared, Used, Statistics, Scaler);
      AccumulateFramePreparationStatistics(Totals, Statistics);
      ClearCaptureFrame(Prepared);
    end;
    WriteLn('MEASURE GPU warm 4K: ', FramePreparationStatisticsText(Totals));
    EncodeDecode(Retained, True);
    TestAdaptivePipeline(Source);
    AssertTrue(Readbacks = Before, 'GPU source was materialized');
    { A geometry change must not mutate a previously emitted snapshot. }
    PrepareEncoderFrame(Source, 1280, 720, NextFrame, Used, Statistics, Scaler);
    AssertTrue(Statistics.GpuResizeFrames = 1, 'GPU scaler failed to reconfigure');
    Scaler := nil;
    ClearCaptureFrame(Source);
    Retained.Surface.Materialize(Pixels, Stride);
    CheckColors(Pixels, 2560, 1440, Stride);
    Pixels := nil;
    ClearCaptureFrame(Retained);
    ClearCaptureFrame(NextFrame);
    WriteLn('PASS retained GPU pixels survive replacement and scaler/source destruction');
    Source := MakeSurface(3840, 2160, False);
    Totals := Default(TVideoFramePreparationStatistics);
    for Index := 1 to 8 do
    begin
      PrepareEncoderFrame(Source, 2560, 1440, Prepared, Used, Statistics, nil, 16);
      AccumulateFramePreparationStatistics(Totals, Statistics);
      CheckColors(Prepared.Pixels, Prepared.Width, Prepared.Height, Prepared.Stride);
      ClearCaptureFrame(Prepared);
    end;
    WriteLn('MEASURE legacy CPU 4K: ', FramePreparationStatisticsText(Totals));
    Refusing := TRefusingScaler.Create;
    PrepareEncoderFrame(Source, 1280, 720, Prepared, Used, Statistics, Refusing);
    AssertTrue((Statistics.CpuResizeFrames = 1) and (Statistics.ReadbackFrames = 1)
      and (Statistics.GpuFallbacks = 1), 'Failed GPU scaling must use CPU fallback');
    CheckColors(Prepared.Pixels, Prepared.Width, Prepared.Height, Prepared.Stride);
    EncodeDecode(Prepared, False);
    ClearCaptureFrame(Prepared);
    ClearCaptureFrame(Source);
    Source := MakeSurface(1920, 1080, False);
    PrepareEncoderFrame(Source, 2560, 1440, Prepared, Used, Statistics, nil, 16);
    AssertTrue(Used and (Prepared.Height = 1072), 'Legacy 1080p benchmark dimensions');
    WriteLn('MEASURE legacy CPU 1080p: ', FramePreparationStatisticsText(Statistics));
    WriteLn('PASS CPU fallback, legacy baseline, native 1080p and GPU scaling');
  finally
    ClearCaptureFrame(NextFrame);
    ClearCaptureFrame(Retained);
    ClearCaptureFrame(Prepared);
    ClearCaptureFrame(Source);
    Scaler := nil;
    Refusing := nil;
  end;
end;

var
  ComStatus: HRESULT;
  FeatureLevel: TD3DFeatureLevel;
begin
  try
    ComStatus := CoInitializeEx(nil, COINIT_MULTITHREADED);
    CheckHR(ComStatus, 'COM initialization');
    try
      CheckHR(D3D11CreateDevice(nil, D3D_DRIVER_TYPE_HARDWARE, 0,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT, nil, 0, D3D11_SDK_VERSION,
        Device, FeatureLevel, Context), 'D3D11 device');
      Run;
      Context := nil;
      Device := nil;
    finally
      CoUninitialize;
    end;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
