program VideoRefinementQualityTests;
{$mode objfpc}{$H+}
{$packrecords c}
uses SysUtils, Windows, ActiveX, D3D11DxgiMinimal, WindowsDesktopDuplicationCapture,
  LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf,
  LetsAssistVideoDecoderIntf, LetsAssistLatestFrameVideoEncoder,
  LetsAssistCaptureWorker, LetsAssistVideoEncodingPipeline,
  WindowsMediaFoundationHardwareH264Encoder, WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationH264Decoder;
type
  TTextureInitialData = record
    SysMem: Pointer;
    SysMemPitch, SysMemSlicePitch: Cardinal;
  end;
  TNoReadbackSurface = class(TInterfacedObject, ICaptureFrameSurface, ID3D11CaptureFrameSurfaceAccess)
    Storage: ICaptureFrameSurface;
    Access: ID3D11CaptureFrameSurfaceAccess;
    function BackendName: string;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out APixels: TBytes; out AStride: Cardinal);
  end;
  TPackets = class(TInterfacedObject, IEncodedVideoPacketSink, IVideoEncoderConfigurationSink)
    Lock: TRTLCriticalSection;
    Last: TEncodedVideoPacket;
    Configuration: TVideoEncoderConfiguration;
    Revision: Integer;
    procedure SendConfiguration(const C: TVideoEncoderConfiguration);
    constructor Create;
    destructor Destroy; override;
    procedure ConsumePacket(const P: TEncodedVideoPacket);
    function WaitForPacket(T: QWord): TEncodedVideoPacket;
  end;
  TPixels = class(TInterfacedObject, IDecodedVideoFrameSink)
    Frame: TDecodedVideoFrame;
    procedure ConsumeDecodedFrame(const F: TDecodedVideoFrame);
  end;
procedure Check(B: Boolean; const S: string);
begin if not B then raise Exception.Create(S); end;
function TNoReadbackSurface.BackendName: string;
begin Result:=Storage.BackendName;end;
function TNoReadbackSurface.GetD3D11Device: ID3D11Device;
begin Result:=Access.GetD3D11Device;end;
function TNoReadbackSurface.GetD3D11Context: ID3D11DeviceContext;
begin Result:=Access.GetD3D11Context;end;
function TNoReadbackSurface.GetD3D11Texture: ID3D11Texture2D;
begin Result:=Access.GetD3D11Texture;end;
procedure TNoReadbackSurface.Materialize(out APixels: TBytes; out AStride: Cardinal);
begin raise Exception.Create('Refinement caused source GPU readback');end;
constructor TPackets.Create;
begin inherited Create; InitCriticalSection(Lock); end;
destructor TPackets.Destroy;
begin DoneCriticalSection(Lock); inherited Destroy; end;
procedure TPackets.SendConfiguration(const C: TVideoEncoderConfiguration);
begin Configuration:=C; Inc(Revision); end;
procedure TPackets.ConsumePacket(const P: TEncodedVideoPacket);
begin
  if vpfEndOfStream in P.Flags then Exit;
  EnterCriticalSection(Lock);
  try Last := P; Last.Data := Copy(P.Data); finally LeaveCriticalSection(Lock); end;
end;
function TPackets.WaitForPacket(T: QWord): TEncodedVideoPacket;
var Deadline: QWord;
begin
  Deadline := GetTickCount64 + 3000;
  repeat
    EnterCriticalSection(Lock);
    try Result := Last; finally LeaveCriticalSection(Lock); end;
    if Result.TimestampMilliseconds = T then Exit;
    Sleep(1);
  until GetTickCount64 >= Deadline;
  raise Exception.Create('Output was not delivered without another input');
end;
procedure TPixels.ConsumeDecodedFrame(const F: TDecodedVideoFrame);
begin
  Frame := F;
  if Assigned(F.Surface) then F.Surface.Materialize(Frame.Pixels,Frame.Stride)
  else Frame.Pixels := Copy(F.Pixels);
  Frame.Surface := nil;
end;
function Pattern(Shift: Integer): TCaptureFrame;
var X,Y,O,V: Integer;
begin
  Result := Default(TCaptureFrame);
  Result.Width := 640; Result.Height := 360; Result.Stride := 640*4;
  SetLength(Result.Pixels,Result.Stride*Result.Height);
  for Y := 0 to 359 do for X := 0 to 639 do
  begin
    { Dense monochrome glyph-like strokes on a grey desktop. Moving the pattern
      stresses prediction without conflating text detail with chroma subsampling. }
    V := 225;
    if ((Y+Shift) mod 19 < 12) and ((X div 7 + (Y+Shift) div 19) mod 5 <> 0) and
      (((X mod 7)=1) or ((Y+Shift) mod 6=1) or ((X+(Y+Shift)) mod 7=0)) then V:=35;
    O := Y*Integer(Result.Stride)+X*4;
    Result.Pixels[O]:=V;Result.Pixels[O+1]:=V;Result.Pixels[O+2]:=V;Result.Pixels[O+3]:=255;
  end;
end;
function ErrorSum(const Source: TCaptureFrame; const Decoded: TDecodedVideoFrame): QWord;
var X,Y,C: Integer;
begin
  Check((Source.Width=Decoded.Width) and (Source.Height=Decoded.Height),'Size mismatch');
  Result := 0;
  for Y:=0 to Source.Height-1 do for X:=0 to Source.Width-1 do for C:=0 to 2 do
    Inc(Result,Abs(Integer(Source.Pixels[Y*Source.Stride+X*4+C])-
      Integer(Decoded.Pixels[Y*Decoded.Stride+X*4+C])));
end;
procedure Run(Hardware: Boolean; GPU: Boolean = False; RaiseBitrate: Boolean = True);
var Base,Encoder: IVideoEncoder; Worker: TLatestFrameVideoEncoder;
  Decoder: IVideoDecoder; P: TPackets; Sink: IEncodedVideoPacketSink;
  D: TPixels; DSink: IDecodedVideoFrameSink; F: TCaptureFrame;
  ConfigSink: IVideoEncoderConfigurationSink; Packet: TEncodedVideoPacket;
  Pipeline: TAdaptiveVideoEncodingPipeline; PipelineSink,FilterSink: ICaptureFrameSink;
  Filter: TDesktopChangeVideoFrameSink;
  I,Revision: Integer; InitialError,FinalError,Bytes,ExpectedPTS: QWord;
  Reference: TCaptureFrame;
  Device: ID3D11Device; Context: ID3D11DeviceContext; FeatureLevel: TD3DFeatureLevel;
  Texture: ID3D11Texture2D; Desc: TD3D11Texture2DDesc; Data: TTextureInitialData;
  Surface: TNoReadbackSurface;
begin
  if Hardware then Base:=TWindowsMediaFoundationHardwareH264Encoder.Create
  else Base:=TWindowsMediaFoundationH264Encoder.Create;
  Worker:=TLatestFrameVideoEncoder.Create(Base); Encoder:=Worker;
  Decoder:=TWindowsMediaFoundationH264Decoder.Create(True);
  P:=TPackets.Create;Sink:=P;D:=TPixels.Create;DSink:=D;
  ConfigSink:=P;
  Pipeline:=TAdaptiveVideoEncodingPipeline.Create(Encoder,ConfigSink,Sink,24,600000,640,368);
  PipelineSink:=Pipeline;
  Filter:=TDesktopChangeVideoFrameSink.Create(PipelineSink,0,24,10,1000,nil,
    32768,65536,114688,nil,@Pipeline.ReadyForStaticRefresh);
  FilterSink:=Filter;
  F:=Default(TCaptureFrame); Bytes:=0;
  Reference:=Default(TCaptureFrame);
  Revision:=0;
  try
    if GPU then
      Check(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        nil,0,D3D11_SDK_VERSION,Device,FeatureLevel,Context)>=0,'D3D11 initialization');
    for I:=0 to 26 do
    begin
      if I<=23 then
      begin
        ClearCaptureFrame(F);ClearCaptureFrame(Reference);Reference:=Pattern(I*3);
        F:=Reference;F.Pixels:=Copy(Reference.Pixels);
        if GPU then
        begin
          Desc:=Default(TD3D11Texture2DDesc);Desc.Width:=F.Width;Desc.Height:=F.Height;
          Desc.MipLevels:=1;Desc.ArraySize:=1;Desc.Format:=DXGI_FORMAT_B8G8R8A8_UNORM;
          Desc.SampleDesc.Count:=1;Desc.Usage:=D3D11_USAGE_DEFAULT;
          Data:=Default(TTextureInitialData);Data.SysMem:=@F.Pixels[0];Data.SysMemPitch:=F.Stride;
          Texture:=nil;
          Check(Device.CreateTexture2D(Desc,@Data,Texture)>=0,'Pattern upload');
          Surface:=TNoReadbackSurface.Create;
          Surface.Storage:=TD3D11CaptureFrameSurface.Create(Device,Context,Texture);
          Check(Supports(Surface.Storage,ID3D11CaptureFrameSurfaceAccess,Surface.Access),'DXGI access');
          F.Surface:=Surface;F.Pixels:=nil;
        end;
        Sleep(42);
      end
      else Sleep(250);
      F.TimestampMilliseconds:=GetTickCount64;
      if I=24 then
      begin
        if RaiseBitrate then Pipeline.RequestTargetBitrate(1400000);
        Filter.RequestQualityRefresh;
      end;
      if I<=23 then Filter.ConsumeFrame(F) else Filter.CaptureUnavailable;
      ExpectedPTS:=Pipeline.Statistics.LastFrameTimestampMilliseconds;
      Packet:=P.WaitForPacket(ExpectedPTS);
      if P.Revision<>Revision then
      begin Decoder.Configure(P.Configuration);Revision:=P.Revision;end;
      Decoder.DecodePacket(Packet,DSink);
      Check(D.Frame.TimestampMilliseconds=ExpectedPTS,'Refinement failed to decode');
      if I=23 then InitialError:=ErrorSum(Reference,D.Frame);
      if I>=24 then
      begin
        Inc(Bytes,Length(Packet.Data));
        FinalError:=ErrorSum(Reference,D.Frame);
        WriteLn('Refinement hardware=',Hardware,' GPU=',GPU,' raise=',RaiseBitrate,' step=',I-23,' initial error=',InitialError,
          ' refined error=',FinalError,' packet bytes=',Length(Packet.Data));
      end;
    end;
    if Hardware then
      Check(FinalError<InitialError,'Bounded hardware refinement did not improve decoded detail')
    else
      Check(FinalError<=InitialError*1.05,'Software refinement regressed decoded detail by more than 5%');
    Check(Filter.Statistics.QualityRefreshFrames=3,'Refinement train did not finish');
    Check(Pipeline.Statistics.BitrateReconfigurations=Ord(RaiseBitrate),'Unexpected bitrate recovery count');
    Check(Pipeline.ReadyForStaticRefresh,'Final refinement output left pending');
    for I:=1 to 15 do begin Sleep(100);Filter.CaptureUnavailable;end;
    Check(Filter.Statistics.FramesForwarded=27,'Static refinement became periodic');
    WriteLn('Quality refinement hardware=',Hardware,' GPU=',GPU,' raise=',RaiseBitrate,': error reduction ',
      (1-FinalError/InitialError)*100:0:1,'%, extra bytes ',Bytes,': OK');
  finally
    Filter.CaptureStopping;Decoder.Reset;ClearCaptureFrame(F);ClearCaptureFrame(Reference);
    ClearDecodedVideoFrame(D.Frame);
    FilterSink:=nil;PipelineSink:=nil;ConfigSink:=nil;
    Encoder:=nil;Base:=nil;Decoder:=nil;Sink:=nil;DSink:=nil;
    Texture:=nil;Context:=nil;Device:=nil;
  end;
end;
begin
  try Run(False);Run(True);Run(True,True);
    Run(False,False,False);Run(True,False,False);Run(True,True,False);
    WriteLn('LetsAssist bounded quality refinement tests: OK');
  except on E:Exception do begin WriteLn(E.Message);Halt(1);end;end;
end.
