program FFmpegH264IntegrationTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, Windows, Dynlibs, LetsAssistLog, D3D11DxgiMinimal, LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf,
  LetsAssistVideoDecoderIntf, LetsAssistFFmpegH264Encoder, LetsAssistFFmpegH264Decoder, LetsAssistAsyncVideoDecoder,
  LetsAssistLatestFrameVideoEncoder, LetsAssistFallbackVideoEncoder, WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationH264Decoder, WindowsH264Bitstream, WindowsD3D11VideoPresenter;
type
  TTestGpuSurface = class(TInterfacedObject, ICaptureFrameSurface, ID3D11CaptureFrameSurfaceAccess)
    Device: ID3D11Device; Context: ID3D11DeviceContext; Texture: ID3D11Texture2D;
    CPU: TBytes; Stride: Cardinal; AllowMaterialize: Boolean; Materializations: Integer;
    function BackendName: string;
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    procedure Materialize(out Pixels: TBytes; out AStride: Cardinal);
  end;
  TCountPackets = class(TInterfacedObject, IEncodedVideoPacketSink)
    Count: Integer;
    procedure ConsumePacket(const P: TEncodedVideoPacket);
  end;
  TFrames = class(TInterfacedObject, IDecodedVideoFrameSink)
    Count: Integer;
    Last: QWord;
    CheckColors: Boolean;
    Retained: TDecodedVideoFrame;
    ExpectedWidth, ExpectedHeight: Cardinal;
    procedure ConsumeDecodedFrame(const Input: TDecodedVideoFrame);
  end;
  TPackets = class(TInterfacedObject, IEncodedVideoPacketSink)
    Decoder: IVideoDecoder;
    Frames: IDecodedVideoFrameSink;
    Count, Keys, RequestedKeyIndex: Integer;
    Expected: array of QWord;
    Recovery, First: TEncodedVideoPacket;
    procedure ConsumePacket(const P: TEncodedVideoPacket);
  end;
function TestSoftware: Boolean;
begin Result:=Pos('--x264',ParamStr(1))=1;end;
function TestCodec: TVideoCodec;
begin if Pos('--hevc',ParamStr(1))=1 then Result:=vcHevc else Result:=vcH264;end;
function ExpectedLimit: Cardinal;
begin if (TestCodec=vcHevc) or TestSoftware then Result:=0 else Result:=32;end;
function TestConfiguration(W,H,Fps,Rate: Cardinal): TVideoEncoderConfiguration;
begin Result:=DefaultH264EncoderConfiguration(W,H,Fps,Rate);Result.Codec:=TestCodec;end;
function NewDecoder: IVideoDecoder;
begin
  if TestSoftware or (TestCodec=vcHevc) or (ParamStr(1)='--decode-gpu') or (ParamStr(1)='--decode-software') then
    Result:=TFFmpegH264Decoder.Create('',nil,nil,(ParamStr(1)='--decode-gpu') or (ParamStr(1)='--hevc-gpu') or (ParamStr(1)='--x264-gpu'),False)
  else Result:=TWindowsMediaFoundationH264Decoder.Create(False);
end;
procedure Require(B: Boolean; const S: string);
begin if not B then raise Exception.Create(S); end;
procedure PresentRetainedSurface(const Frame: TDecodedVideoFrame);
var Window: HWND; Presenter: TWindowsD3D11VideoPresenter;
begin
  Window:=CreateWindowEx(0,'STATIC','LetsAssist decoder integration test',WS_OVERLAPPEDWINDOW,
    0,0,640,480,0,0,HInstance,nil);
  Require(Window<>0,'Hidden presenter test window');
  Presenter:=TWindowsD3D11VideoPresenter.Create;
  try
    Require(Presenter.PresentD3D11Surface(Window,Frame.Surface,Frame.Width,Frame.Height),'FFmpeg GPU presenter interface');
    Require(Presenter.PresentLastFrame(Window),'Retained GPU presentation');
    WriteLn('PASS retained GPU surface -> D3D11 presenter, shared bridge=',Presenter.SharedBridgeActive);
  finally Presenter.Free;DestroyWindow(Window);end;
end;
function TTestGpuSurface.BackendName: string;begin Result:='synthetic D3D11 texture';end;
function TTestGpuSurface.GetD3D11Device: ID3D11Device;begin Result:=Device;end;
function TTestGpuSurface.GetD3D11Context: ID3D11DeviceContext;begin Result:=Context;end;
function TTestGpuSurface.GetD3D11Texture: ID3D11Texture2D;begin Result:=Texture;end;
procedure TTestGpuSurface.Materialize(out Pixels: TBytes; out AStride: Cardinal);
begin
  if not AllowMaterialize then raise Exception.Create('Unexpected BGRA GPU readback');
  Inc(Materializations);Pixels:=Copy(CPU);AStride:=Stride;
end;
procedure TCountPackets.ConsumePacket(const P: TEncodedVideoPacket);
begin if Length(P.Data)>0 then Inc(Count); end;
procedure TFrames.ConsumeDecodedFrame(const Input: TDecodedVideoFrame);
var Left, Right, Black, White, Marker: SizeInt; F: TDecodedVideoFrame;
begin
  F:=Input;
  if (Retained.Width=0) and Assigned(F.Surface) then Retained:=F;
  if Assigned(F.Surface) then begin F.Surface.Materialize(F.Pixels,F.Stride);F.Surface:=nil;end;
  ValidateDecodedVideoFrame(F);
  if ExpectedWidth<>0 then Require((F.Width=ExpectedWidth) and (F.Height=ExpectedHeight),'Decoded crop/geometry');
  if CheckColors then begin
    Left:=SizeInt(F.Height div 2)*F.Stride+(F.Width div 4)*4;
    Right:=SizeInt(F.Height div 2)*F.Stride+(F.Width*3 div 4)*4;
    Require((F.Pixels[Left+2]>F.Pixels[Left]+60) and
      (F.Pixels[Right]>F.Pixels[Right+2]+60),Format('BGRA color order/range: left=%d,%d,%d right=%d,%d,%d',[F.Pixels[Left],F.Pixels[Left+1],F.Pixels[Left+2],F.Pixels[Right],F.Pixels[Right+1],F.Pixels[Right+2]]));
    Marker:=SizeInt(F.Height div 2)*F.Stride+(F.Width div 2)*4;
    if (((F.TimestampMilliseconds-1000) div 33) and 1)=0 then
      Require(F.Pixels[Marker]<80,'Stale GPU surface: dark marker expected')
    else Require(F.Pixels[Marker]>160,'Stale GPU surface: light marker expected');
    Black:=SizeInt(F.Height div 8)*F.Stride+(F.Width div 4)*4;
    White:=SizeInt(F.Height div 8)*F.Stride+(F.Width*3 div 4)*4;
    Require((F.Pixels[Black]<15) and (F.Pixels[Black+1]<15) and (F.Pixels[Black+2]<15) and
      (F.Pixels[White]>240) and (F.Pixels[White+1]>240) and (F.Pixels[White+2]>240),'Black/white range');
    Left:=SizeInt(F.Height-2)*F.Stride+4;
    Right:=SizeInt(F.Height-2)*F.Stride+(F.Width-2)*4;
    Require((F.Pixels[Left+2]>F.Pixels[Left]+60) and
      (F.Pixels[Right]>F.Pixels[Right+2]+60),'Aligned texture border/crop colors');
  end;
  Require((Count=0) or (F.TimestampMilliseconds>Last),'Decoded timestamp order');
  Last:=F.TimestampMilliseconds;
  Inc(Count);
end;
procedure TPackets.ConsumePacket(const P: TEncodedVideoPacket);
var Info: TH264BitstreamInfo; I, N: Integer; VPS, SPS, PPS, IDR, AnnexB: Boolean;
begin
  if (vpfEndOfStream in P.Flags) and (Length(P.Data)=0) then Exit;
  Require(Count<Length(Expected),'Extra packet');
  Require(P.TimestampMilliseconds=Expected[Count],'Input/packet timestamp mismatch');
  Require(P.Codec=TestCodec,'Packet codec');
  if P.Codec=vcHevc then begin
    VPS:=False;SPS:=False;PPS:=False;IDR:=False;AnnexB:=False;
    for I:=0 to Length(P.Data)-5 do
      if (P.Data[I]=0) and (P.Data[I+1]=0) and (P.Data[I+2]=1) then begin
        AnnexB:=True;N:=(P.Data[I+3] shr 1) and 63;
        case N of 32:VPS:=True;33:SPS:=True;34:PPS:=True;19,20:IDR:=True;end;
      end;
    Require(AnnexB,'HEVC Annex B');
    if Count=0 then Require(VPS and SPS and PPS and IDR,'Initial HEVC VPS/SPS/PPS/IDR');
  end else begin
    Require(AnalyzeH264Bitstream(P.Data,Info) and (Info.Format=hbfAnnexB),'AnnexB');
    IDR:=Info.HasIdr;
    if Count=0 then Require(Info.HasSequenceParameterSet and Info.HasPictureParameterSet and IDR,'Initial SPS/PPS/IDR');
  end;
  if Count=0 then begin First:=P;First.Data:=Copy(P.Data);end;
  if Count=RequestedKeyIndex then Require(IDR and (vpfKeyFrame in P.Flags),'Requested IDR must be immediate');
  if vpfKeyFrame in P.Flags then begin
    Require(IDR,'Key flag without IDR');
    WriteLn('IDR packet index=',Count,' codec=',Ord(P.Codec));
    Inc(Keys);
    if Count=45 then Recovery:=P;
  end;
  Inc(Count);
  Decoder.DecodePacket(P,Frames);
end;
procedure RunCase(W,H: Cardinal; GPU: Boolean=False; ForceFallback: Boolean=False; Direct: Boolean=False);
var E: TFFmpegH264Encoder; Encoder: IVideoEncoder; D: IVideoDecoder;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames; FrameSink: IDecodedVideoFrameSink;
    F: TCaptureFrame; C: TVideoEncoderConfiguration; I,X,Y: Integer; Offset: SizeInt;
    Requested,Accepted,Limit: Cardinal; BeginTick: QWord; Failed: Boolean;
    Surface: TTestGpuSurface; Desc: TD3D11Texture2DDesc; Feature: TD3DFeatureLevel;
    Guard: ID3D10Multithread; Resource, Destination: ID3D11Resource; Uploaded: ID3D11Texture2D; Stats: TFFmpegInputStatistics;
    Initial: record Data: Pointer; Pitch, SlicePitch: Cardinal; end; Source: TBytes; Logger: TConsoleLogger;
begin
  Logger:=TConsoleLogger.Create; E:=TFFmpegH264Encoder.Create('',Logger,Direct,TestCodec,TestSoftware); Encoder:=E;
  D:=NewDecoder;
  C:=TestConfiguration(W,H,30,2000000);
  Encoder.Configure(C);D.Configure(C);
  FS:=TFrames.Create;FS.CheckColors:=True;FS.ExpectedWidth:=W;FS.ExpectedHeight:=H;FrameSink:=FS;
  PS:=TPackets.Create;Sink:=PS;PS.Decoder:=D;PS.Frames:=FrameSink;PS.RequestedKeyIndex:=45;
  SetLength(PS.Expected,90);
  for I:=0 to 89 do PS.Expected[I]:=1000+I*33+I div 3;
  F:=Default(TCaptureFrame);F.Width:=W;F.Height:=H;F.Stride:=W*4+32;
  SetLength(F.Pixels,QWord(F.Stride)*H);
  FillChar(F.Pixels[0],Length(F.Pixels),80);
  for Y:=0 to H-1 do for X:=0 to W-1 do begin
    Offset:=SizeInt(Y)*F.Stride+X*4;
    F.Pixels[Offset+1]:=30; F.Pixels[Offset+3]:=255;
    if X<Integer(W div 2) then begin F.Pixels[Offset]:=20;F.Pixels[Offset+2]:=200;end
    else begin F.Pixels[Offset]:=200;F.Pixels[Offset+2]:=20;end;
  end;
  for Y:=0 to H div 4-1 do for X:=0 to W-1 do begin
    Offset:=SizeInt(Y)*F.Stride+X*4;
    if X<Integer(W div 2) then FillChar(F.Pixels[Offset],3,0) else FillChar(F.Pixels[Offset],3,255);
  end;
  Source:=F.Pixels;
  if GPU then begin
    Surface:=TTestGpuSurface.Create;F.Surface:=Surface;
    Surface.CPU:=Source;Surface.Stride:=F.Stride;Surface.AllowMaterialize:=ForceFallback;
    Require(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
      nil,0,D3D11_SDK_VERSION,Surface.Device,Feature,Surface.Context)>=0,'GPU test device');
    Require(Supports(Surface.Device,ID3D10Multithread,Guard),'GPU multithread interface');
    Guard.SetMultithreadProtected(not ForceFallback);
    Desc:=Default(TD3D11Texture2DDesc);
    Desc.Width:=W;Desc.Height:=H;Desc.MipLevels:=1;Desc.ArraySize:=1;
    Desc.Format:=DXGI_FORMAT_B8G8R8A8_UNORM;Desc.SampleDesc.Count:=1;
    Desc.Usage:=D3D11_USAGE_DEFAULT;Desc.BindFlags:=D3D11_BIND_RENDER_TARGET or D3D11_BIND_SHADER_RESOURCE;
    Initial.Data:=@Source[0]; Initial.Pitch:=F.Stride;Initial.SlicePitch:=0;
    Require(Surface.Device.CreateTexture2D(Desc,@Initial,Surface.Texture)>=0,'GPU test texture');
    Uploaded:=Surface.Texture;Resource:=Uploaded;
    Require(Surface.Device.CreateTexture2D(Desc,nil,Surface.Texture)>=0,'Owned GPU texture');
    Destination:=Surface.Texture;Surface.Context.CopyResource(Destination,Resource);

    F.Pixels:=nil;
  end;
  BeginTick:=GetTickCount64;
  for I:=0 to 89 do begin
    F.TimestampMilliseconds:=PS.Expected[I];
    for Y:=Integer(H div 2)-16 to Integer(H div 2)+15 do
      for X:=Integer(W div 2)-16 to Integer(W div 2)+15 do begin
        Offset:=SizeInt(Y)*F.Stride+X*4;
        if (I and 1)=0 then FillChar(Source[Offset],3,32) else FillChar(Source[Offset],3,220);
      end;
    if GPU then begin
      Surface.Context.UpdateSubresource(Resource,0,nil,@Source[0],F.Stride,0);
      Surface.Context.CopyResource(Destination,Resource);
    end;
    if not GPU then F.Pixels[(I*41) mod (W*4)]:=I;
    if I=30 then Require(E.SetTargetBitrate(1000000),'Bitrate down');
    if I=60 then Require(E.SetTargetBitrate(4000000),'Bitrate up');
    if I=45 then Require(E.RequestKeyFrame,'Key request');
    Encoder.EncodeFrame(F,Sink);
    if I in [0,30,60] then begin
      E.NativeState(Requested,Accepted,Limit);
      Require((Requested=Accepted) and (Limit=ExpectedLimit),'Native bitrate acceptance');
      WriteLn('Native ',W,' frame=',I,' requested=',Requested,' accepted=',Accepted,' limit=',Limit);
    end;
  end;
  Encoder.Drain(Sink);D.Drain(FrameSink);
  Stats:=E.InputStatistics;
  Require((Stats.Frames=90) and (Stats.NativeFrames=90),'Native/input metric accounting');
  if GPU and not ForceFallback then begin
    Require((Stats.GpuFrames=90) and (Stats.CpuFrames=0) and (Stats.GpuFallbacks=0),'GPU NV12 path');
    Require(Surface.Materializations=0,'Unexpected BGRA materialization');
    if Direct then Require((Stats.ReadbackBytes=0) and (Stats.GpuReadbackUs=0),'Direct GPU must not read back')
    else Require(Stats.ReadbackBytes=QWord(W)*H*3 div 2*90,'NV12 readback accounting');
  end
  else begin
    Require((Stats.CpuFrames=90) and (Stats.GpuFrames=0),'CPU compatibility path');
    if ForceFallback then Require((Stats.GpuFallbacks=1) and (Surface.Materializations=90),'One-time GPU fallback');
  end;
  WriteLn('Metrics ',W,'x',H,' GPU=',GPU,' direct=',Direct,' fallback=',ForceFallback,
    ' gpu_submit_us=',Stats.GpuSubmitUs div 90,' gpu_readback_us=',Stats.GpuReadbackUs div 90,
    ' bridge_prepare_us=',Stats.BridgePrepareUs div 90,' codec_send_us=',Stats.CodecSendUs div 90,
    ' codec_receive_us=',Stats.CodecReceiveUs div 90);
  WriteLn('Counts packets=',PS.Count,' frames=',FS.Count,' keys=',PS.Keys);
  Require((PS.Count=90) and (FS.Count=90) and ((PS.Keys=2) or ((TestCodec=vcHevc) and (PS.Keys=3))),'Frame/key accounting');
  Require(FS.Last=PS.Expected[89],'Decoded last timestamp');
  Require(Length(PS.Recovery.Data)>0,'Requested IDR was not immediate');
  if (ParamStr(1)='--decode-gpu') or (ParamStr(1)='--hevc-gpu') then Require(Pos('D3D11VA GPU',D.DecoderName)>0,'Hardware decode required');
  D.Reset;PS.Decoder:=nil;D:=nil;
  if Assigned(FS.Retained.Surface) then begin
    PresentRetainedSurface(FS.Retained);
    FS.Retained.Surface.Materialize(FS.Retained.Pixels,FS.Retained.Stride);
    Require(FS.Retained.Pixels[SizeInt(H div 2)*FS.Retained.Stride+(W div 2)*4]<80,'Retained surface overwritten after reset');
  end;
  D:=NewDecoder;PS.Decoder:=D;D.Configure(C);
  FS.Count:=0;FS.Last:=0;
  D.DecodePacket(PS.Recovery,FrameSink);D.Drain(FrameSink);
  Require(FS.Count=1,'Fresh decoder recovery');
  Encoder.Reset;Require(not Encoder.IsConfigured,'Reset state');
  Encoder.Configure(C);
  if not Direct then begin E.NativeState(Requested,Accepted,Limit);
    Require(Limit=ExpectedLimit,'Reopen');end;
  Failed:=False;
  F.Surface:=nil;F.Pixels:=Source;F.Stride:=1;
  try Encoder.EncodeFrame(F,Sink);except on EVideoEncoder do Failed:=True;end;
  Require(Failed,'Invalid stride accepted');
  Encoder.Reset;
  WriteLn('PASS ',W,'x',H,' encode/decode, timestamps, IDR recovery, rates, reopen; elapsed_ms=',GetTickCount64-BeginTick);
  PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;FrameSink:=nil;D:=nil;Encoder:=nil;Logger.Free;
end;
procedure DecoderFallbackAndRecovery;
var D: IVideoDecoder; E: IVideoEncoder; F: TCaptureFrame;
    C: TVideoEncoderConfiguration; FS: TFrames; Sink: IDecodedVideoFrameSink;
    PS: TPackets; Packets: IEncodedVideoPacketSink; P: TEncodedVideoPacket;
    I: Integer; RecoveryRequired: Boolean;
begin
  C:=TestConfiguration(640,360,30,1000000);
  { Real MFT software bitstream -> missing FFmpeg DLL -> MFT compatibility. }
  D:=TFFmpegH264Decoder.Create(ExtractFilePath(ParamStr(0))+'missing-decoder.dll',nil,
    TWindowsMediaFoundationH264Decoder.Create(False));D.Configure(C);
  FS:=TFrames.Create;Sink:=FS;PS:=TPackets.Create;Packets:=PS;PS.Decoder:=D;PS.Frames:=Sink;
  SetLength(PS.Expected,3);for I:=0 to 2 do PS.Expected[I]:=1000+I*40;
  E:=TWindowsMediaFoundationH264Encoder.Create;E.Configure(C);
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),90);
  for I:=0 to 2 do begin F.TimestampMilliseconds:=PS.Expected[I];E.EncodeFrame(F,Packets);end;
  E.Drain(Packets);D.Drain(Sink);
  Require((FS.Count=3) and (Pos('Media Foundation',D.DecoderName)>0),'Missing decoder DLL compatibility');
  { Feed the same standard encoder IDR to both native decoders. }
  for I:=0 to 1 do begin
    D:=TFFmpegH264Decoder.Create('',nil,nil,I=0,False);D.Configure(C);FS.Count:=0;
    D.DecodePacket(PS.First,Sink);D.Drain(Sink);Require(FS.Count=1,'Standard MFT stream -> FFmpeg');D.Reset;
  end;
  { A broken reference packet changes backend but cannot be replayed there.
    Recovery must be explicit; the next SPS/PPS/IDR starts the software path. }
  D:=TFFmpegH264Decoder.Create;D.Configure(C);FS.Count:=0;
  D.DecodePacket(PS.First,Sink);Require(FS.Count=1,'Initial hardware frame');
  P:=Default(TEncodedVideoPacket);P.TimestampMilliseconds:=2000;
  SetLength(P.Data,5);P.Data[3]:=1;P.Data[4]:=$65;
  RecoveryRequired:=False;
  try D.DecodePacket(P,Sink);except on EVideoDecoderRecoveryNeeded do RecoveryRequired:=True;end;
  Require(RecoveryRequired,'Malformed reference chain did not require IDR after replacement');
  P:=PS.First;P.TimestampMilliseconds:=3000;D.DecodePacket(P,Sink);D.Drain(Sink);
  Require((FS.Count=2) and (Pos('software',D.DecoderName)>0),'Software fallback did not recover on IDR');
  D:=nil;
  for I:=1 to 3 do begin
    FS.Count:=0;FS.Retained:=Default(TDecodedVideoFrame);
    D:=TAsyncVideoDecoder.Create(TFFmpegH264Decoder.Create('',nil,nil,True,False));
    D.Configure(C);D.DecodePacket(PS.First,Sink);D.Drain(Sink);
    Require(FS.Count=1,'Worker-owned GPU decode');D.Reset;D:=nil;
    Require(Assigned(FS.Retained.Surface),'Worker returned CPU instead of GPU');
    PresentRetainedSurface(FS.Retained);
    FS.Retained.Surface.Materialize(FS.Retained.Pixels,FS.Retained.Stride);
  end;
  WriteLn('PASS three worker GPU decode/drain/reset cycles with cross-thread retained presentation/readback');
  D:=nil;PS.Decoder:=nil;PS.Frames:=nil;E:=nil;Packets:=nil;Sink:=nil;
  WriteLn('PASS missing decoder DLL, MFT encoder interoperability, malformed packet and software recovery');
end;
procedure HevcDecoderRecovery;
var E: IVideoEncoder; D,Compatibility: IVideoDecoder; C: TVideoEncoderConfiguration;
    F: TCaptureFrame; P: TEncodedVideoPacket; FS: TFrames;
    Frames: IDecodedVideoFrameSink; PS: TPackets; Packets: IEncodedVideoPacketSink;
    Rejected: Boolean;
begin
  C:=TestConfiguration(640,360,30,2000000);
  E:=TFFmpegH264Encoder.Create('',nil,False,vcHevc);E.Configure(C);
  FS:=TFrames.Create;Frames:=FS;PS:=TPackets.Create;Packets:=PS;
  PS.Frames:=Frames;PS.Decoder:=NewDecoder;PS.Decoder.Configure(C);
  SetLength(PS.Expected,1);PS.Expected[0]:=1000;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),90);
  F.TimestampMilliseconds:=1000;E.EncodeFrame(F,Packets);E.Drain(Packets);
  Compatibility:=TWindowsMediaFoundationH264Decoder.Create(False);
  D:=TFFmpegH264Decoder.Create(ExtractFilePath(ParamStr(0))+'missing-decoder.dll',nil,Compatibility);
  D.Configure(C);Rejected:=False;
  try D.DecodePacket(PS.First,Frames);except on EVideoDecoder do Rejected:=True;end;
  Require(Rejected and not Compatibility.IsConfigured,'HEVC must not fall back to H264 MFT');
  D:=TFFmpegH264Decoder.Create('',nil,Compatibility);D.Configure(C);FS.Count:=0;
  D.DecodePacket(PS.First,Frames);
  P:=Default(TEncodedVideoPacket);P.Codec:=vcHevc;P.TimestampMilliseconds:=2000;
  P.Data:=TBytes.Create(0,0,0,1,$26,1);
  Rejected:=False;
  try D.DecodePacket(P,Frames);except on EVideoDecoderRecoveryNeeded do Rejected:=True;end;
  Require(Rejected,'HEVC corrupt packet must request a new reference chain');
  P:=PS.First;P.TimestampMilliseconds:=3000;D.DecodePacket(P,Frames);D.Drain(Frames);
  Require((FS.Count=2) and (Pos('H.265 software',D.DecoderName)>0) and
    not Compatibility.IsConfigured,'HEVC software IDR recovery');
  D:=nil;PS.Decoder:=nil;PS.Frames:=nil;Packets:=nil;Frames:=nil;E:=nil;
  WriteLn('PASS HEVC corrupt packet -> software IDR recovery; missing DLL never selects H264 MFT');
end;
procedure MissingLibraryFallback;
var E: IVideoEncoder; F: TCaptureFrame; C: TVideoEncoderConfiguration;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames;
    FrameSink: IDecodedVideoFrameSink; Fallback: TFallbackVideoEncoder; I: Integer; Compatibility: IVideoEncoder;
begin
  C:=TestConfiguration(640,360,30,1000000);
  if TestSoftware then Compatibility:=TFFmpegH264Encoder.Create('',nil,False,vcH264,True)
  else Compatibility:=TWindowsMediaFoundationH264Encoder.Create;
  Fallback:=TFallbackVideoEncoder.Create(TFFmpegH264Encoder.Create(
    ExtractFilePath(ParamStr(0))+'missing-ffmpeg.dll'),Compatibility);
  E:=Fallback;E.Configure(C);
  FS:=TFrames.Create;FrameSink:=FS;PS:=TPackets.Create;Sink:=PS;
  PS.Decoder:=NewDecoder;PS.Decoder.Configure(C);PS.Frames:=FrameSink;
  SetLength(PS.Expected,3);for I:=0 to 2 do PS.Expected[I]:=1000+I*40;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),90);
  for I:=0 to 2 do begin F.TimestampMilliseconds:=PS.Expected[I];E.EncodeFrame(F,Sink);end;
  E.Drain(Sink);PS.Decoder.Drain(FrameSink);
  Require(Fallback.UsingFallback and (FS.Count=3),'Missing dependency fallback');
  PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;FrameSink:=nil;E:=nil;
  WriteLn('PASS missing optional DLL falls back to existing software encoder');
end;
procedure NativeTimestampGuards;
type TOpen = function(W,H,FN,FD,Rate: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
     TSend = function(Handle: Pointer; Pixels: PByte; Bytes: QWord; Stride: Cardinal; Pts: Int64; Key: Cardinal): LongInt; cdecl;
     TClose = procedure(Handle: Pointer); cdecl;
     TError = function(Handle: Pointer): PAnsiChar; cdecl;
     TDrain = function(Handle: Pointer): LongInt; cdecl;
var Lib: TLibHandle; Handle: Pointer; Open: TOpen; Send: TSend; Close: TClose;
    ErrorText: TError; Drain: TDrain; Error: array[0..511] of AnsiChar; Pixels: TBytes;
begin
  Lib:=Windows.LoadLibraryExW(PWideChar(UnicodeString(ExtractFilePath(ParamStr(0))+
    'ffmpeg\letsassist_ffmpeg.dll')),0,$00000100 or $00001000);
  Require(Lib<>NilHandle,'Native guard bridge load');Handle:=nil;
  try
    Pointer(Open):=GetProcedureAddress(Lib,'la_ffmpeg_open');Pointer(Send):=GetProcedureAddress(Lib,'la_ffmpeg_send');
    Pointer(Close):=GetProcedureAddress(Lib,'la_ffmpeg_close');Pointer(ErrorText):=GetProcedureAddress(Lib,'la_ffmpeg_error');
    Pointer(Drain):=GetProcedureAddress(Lib,'la_ffmpeg_drain');
    Require(Assigned(Open) and Assigned(Send) and Assigned(Close) and Assigned(ErrorText) and Assigned(Drain),'Native symbols');
    SetLength(Pixels,640*360*4);FillChar(Pixels[0],Length(Pixels),100);
    Require(Open(640,360,30,1,2000000,Handle,@Error[0],SizeOf(Error))=0,'Native guard open');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,1000,1)=0,'Native first input');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,1000,0)=-1,'Native duplicate guard removed');
    Require(Pos('Non-increasing timestamp: pts=1000 last_pts=1000',string(ErrorText(Handle)))>0,'Native duplicate diagnostic');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,999,0)=-1,'Native backwards guard removed');
    Require(Pos('pts=999 last_pts=1000',string(ErrorText(Handle)))>0,'Native backwards diagnostic');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,-1,0)=-1,'Native negative guard removed');
    Require(Pos('Negative timestamp',string(ErrorText(Handle)))>0,'Native negative diagnostic');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,1001,2)=-1,'Native key guard removed');
    Require(Pos('Invalid keyframe flag',string(ErrorText(Handle)))>0,'Native key diagnostic');
    Close(Handle);Handle:=nil;
    Require(Open(640,360,30,1,2000000,Handle,@Error[0],SizeOf(Error))=0,'Native drain guard open');
    Require(Drain(Handle)=0,'Native empty drain');
    Require(Send(Handle,@Pixels[0],Length(Pixels),2560,1000,0)=-1,'Native drain guard removed');
    Require(Pos('Encoder is draining',string(ErrorText(Handle)))>0,'Native draining diagnostic');
  finally if Handle<>nil then Close(Handle);UnloadLibrary(Lib);end;
  WriteLn('PASS native timestamp/key/state guards remain strict and report exact input/last PTS');
end;
procedure TimestampSequence(GPU, Direct: Boolean);
const Raw: array[0..11] of QWord=(1000,1000,999,1033,1033,91000,91000,90999,91033,91066,91099,91132);
      Expected: array[0..11] of QWord=(1000,1001,1002,1033,1034,91000,91001,91002,91033,91066,91099,91132);
var E: TFFmpegH264Encoder; Encoder: IVideoEncoder; F: TCaptureFrame;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames; Frames: IDecodedVideoFrameSink;
    Surface: TTestGpuSurface; Desc: TD3D11Texture2DDesc; Feature: TD3DFeatureLevel;
    Guard: ID3D10Multithread; I, Cycle: Integer; Requested,Accepted,Limit: Cardinal;
    Initial: record Data: Pointer; Pitch, SlicePitch: Cardinal; end;
    Logger: TConsoleLogger; C: TVideoEncoderConfiguration; InvalidRejected: Boolean;
begin
  Logger:=TConsoleLogger.Create;E:=TFFmpegH264Encoder.Create('',Logger,Direct,TestCodec,TestSoftware);Encoder:=E;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),100);
  if GPU then begin
    Surface:=TTestGpuSurface.Create;F.Surface:=Surface;
    Require(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
      nil,0,D3D11_SDK_VERSION,Surface.Device,Feature,Surface.Context)>=0,'Timestamp GPU device');
    Require(Supports(Surface.Device,ID3D10Multithread,Guard),'Timestamp multithread interface');
    Guard.SetMultithreadProtected(True);
    Desc:=Default(TD3D11Texture2DDesc);Desc.Width:=640;Desc.Height:=360;
    Desc.MipLevels:=1;Desc.ArraySize:=1;Desc.SampleDesc.Count:=1;
    Desc.Format:=DXGI_FORMAT_B8G8R8A8_UNORM;Desc.Usage:=D3D11_USAGE_DEFAULT;
    Desc.BindFlags:=D3D11_BIND_RENDER_TARGET or D3D11_BIND_SHADER_RESOURCE;
    Initial.Data:=@F.Pixels[0];Initial.Pitch:=F.Stride;Initial.SlicePitch:=0;
    Require(Surface.Device.CreateTexture2D(Desc,@Initial,Surface.Texture)>=0,'Timestamp texture');
    F.Pixels:=nil;
  end;
  C:=TestConfiguration(640,360,30,2000000);
  for Cycle:=1 to 2 do begin
    Encoder.Configure(C);FS:=TFrames.Create;Frames:=FS;
    PS:=TPackets.Create;Sink:=PS;PS.Frames:=Frames;PS.RequestedKeyIndex:=6;
    PS.Decoder:=NewDecoder;PS.Decoder.Configure(C);
    SetLength(PS.Expected,Length(Expected));for I:=0 to High(Expected) do PS.Expected[I]:=Expected[I];
    for I:=0 to High(Raw) do begin
      if I=3 then begin
        F.TimestampMilliseconds:=QWord(High(Int64))+1;InvalidRejected:=False;
        try Encoder.EncodeFrame(F,Sink);except on EVideoEncoder do InvalidRejected:=True;end;
        Require(InvalidRejected,'Out-of-range timestamp accepted');
      end;
      if I=4 then Require(E.SetTargetBitrate(1000000),'Timestamp test bitrate decrease');
      if I=8 then Require(E.SetTargetBitrate(3000000),'Timestamp test bitrate increase');
      if I=6 then Require(E.RequestKeyFrame,'Keyframe on repeated timestamp');
      F.TimestampMilliseconds:=Raw[I];Encoder.EncodeFrame(F,Sink);
      Require(F.TimestampMilliseconds=Raw[I],'Capture timestamp was mutated');
    end;
    Encoder.Drain(Sink);PS.Decoder.Drain(Frames);
    E.NativeState(Requested,Accepted,Limit);
    Require((Requested=3000000) and (Accepted=Requested) and (Limit=ExpectedLimit),'Timestamp test bitrate lost');
    Require((PS.Count=12) and (FS.Count=12) and ((PS.Keys=2) or ((TestCodec=vcHevc) and (PS.Keys=3))),Format('Timestamp frame/key accounting: packets=%d frames=%d keys=%d',[PS.Count,FS.Count,PS.Keys]));
    Require(E.InputStatistics.Frames=12,'Timestamp adjustment inserted frames');
    Require(E.InputStatistics.TimestampAdjustments=5,'Timestamp correction count/reset');
    Require((E.InputStatistics.LastCaptureTimestamp=Raw[11]) and
      (E.InputStatistics.LastCodecTimestamp=Expected[11]),'Timestamp counters');
    if Direct then Require(E.InputStatistics.ReadbackBytes=0,'Timestamp sequence left direct GPU');
    Encoder.Reset;PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;Frames:=nil;
  end;
  Encoder:=nil;Logger.Free;
  WriteLn('PASS duplicate/backward timestamps, idle gap, key/rate, reset: GPU=',GPU,' direct=',Direct);
end;
procedure DeviceChangeFallback;
var Primary, Compatibility: TFFmpegH264Encoder; Combined: TFallbackVideoEncoder;
    E: IVideoEncoder; F: TCaptureFrame; C: TVideoEncoderConfiguration;
    PS: TPackets; Sink: IEncodedVideoPacketSink; FS: TFrames; Frames: IDecodedVideoFrameSink;
    Surface: TTestGpuSurface; Desc: TD3D11Texture2DDesc; Feature: TD3DFeatureLevel;
    Guard: ID3D10Multithread; I: Integer; Requested,Accepted,Limit: Cardinal;
    Initial: record Data: Pointer; Pitch, SlicePitch: Cardinal; end;
    Pixels: TBytes; Logger: TConsoleLogger;
  procedure NewDevice;
  begin
    Surface:=TTestGpuSurface.Create;F.Surface:=Surface;
    Require(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
      nil,0,D3D11_SDK_VERSION,Surface.Device,Feature,Surface.Context)>=0,'Replacement GPU device');
    Require(Supports(Surface.Device,ID3D10Multithread,Guard),'Replacement multithread interface');
    Guard.SetMultithreadProtected(True);
    Require(Surface.Device.CreateTexture2D(Desc,@Initial,Surface.Texture)>=0,'Replacement texture');
  end;
begin
  Logger:=TConsoleLogger.Create;
  Primary:=TFFmpegH264Encoder.Create('',Logger,True,TestCodec);
  Compatibility:=TFFmpegH264Encoder.Create('',Logger,False,TestCodec,TestSoftware);
  Combined:=TFallbackVideoEncoder.Create(Primary,Compatibility);E:=Combined;
  C:=TestConfiguration(640,360,30,2000000);E.Configure(C);
  FS:=TFrames.Create;Frames:=FS;
  PS:=TPackets.Create;Sink:=PS;PS.Frames:=Frames;
  PS.Decoder:=NewDecoder;PS.Decoder.Configure(C);
  SetLength(PS.Expected,12);for I:=0 to 11 do PS.Expected[I]:=1000+I*40;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(Pixels,F.Stride*F.Height);FillChar(Pixels[0],Length(Pixels),100);
  Initial.Data:=@Pixels[0];Initial.Pitch:=F.Stride;Initial.SlicePitch:=0;
  Desc:=Default(TD3D11Texture2DDesc);Desc.Width:=640;Desc.Height:=360;
  Desc.MipLevels:=1;Desc.ArraySize:=1;Desc.SampleDesc.Count:=1;
  Desc.Format:=DXGI_FORMAT_B8G8R8A8_UNORM;Desc.Usage:=D3D11_USAGE_DEFAULT;
  Desc.BindFlags:=D3D11_BIND_RENDER_TARGET or D3D11_BIND_SHADER_RESOURCE;
  NewDevice;
  for I:=0 to 11 do begin
    if I=4 then Require(Combined.SetTargetBitrate(1000000),'Rate before fallback');
    if I=6 then NewDevice;
    F.TimestampMilliseconds:=PS.Expected[I];E.EncodeFrame(F,Sink);
    if I<6 then Require(not Combined.UsingFallback,'Unexpected early GPU fallback');
  end;
  E.Drain(Sink);PS.Decoder.Drain(Frames);
  Require(Combined.UsingFallback,'Device mismatch did not activate compatibility path');
  Require((Compatibility.InputStatistics.GpuFrames=6) and
    (Compatibility.InputStatistics.ReadbackBytes=640*360*3 div 2*6),'Compatibility NV12 accounting');
  Compatibility.NativeState(Requested,Accepted,Limit);
  Require((Requested=1000000) and (Accepted=Requested) and (Limit=ExpectedLimit),'Fallback lost adaptive bitrate');
  Require((PS.Count=12) and (FS.Count=12) and (PS.Keys=2),'Fallback continuity/IDR');
  E.Reset;PS.Decoder:=nil;PS.Frames:=nil;Sink:=nil;Frames:=nil;E:=nil;Logger.Free;
  WriteLn('PASS device change falls back to NV12 readback with current bitrate and fresh IDR');
end;
procedure WorkerLifecycle;
var Worker: TLatestFrameVideoEncoder; E: IVideoEncoder;
    Collector: TCountPackets; Sink: IEncodedVideoPacketSink;
    F: TCaptureFrame; Cycle,I: Integer; Deadline: QWord;
    Stats: TLatestFrameVideoEncoderStatistics;
    Surface: TTestGpuSurface; Desc: TD3D11Texture2DDesc;
    Feature: TD3DFeatureLevel; Guard: ID3D10Multithread;
    Initial: record Data: Pointer; Pitch, SlicePitch: Cardinal; end;
begin
  Worker:=TLatestFrameVideoEncoder.Create(TFFmpegH264Encoder.Create('',nil,not TestSoftware,TestCodec,TestSoftware));
  E:=Worker;
  Collector:=TCountPackets.Create;Sink:=Collector;
  F:=Default(TCaptureFrame);F.Width:=640;F.Height:=360;F.Stride:=2560;
  SetLength(F.Pixels,F.Stride*F.Height);FillChar(F.Pixels[0],Length(F.Pixels),100);
  Surface:=TTestGpuSurface.Create; F.Surface:=Surface;
  Require(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_HARDWARE,0,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
    nil,0,D3D11_SDK_VERSION,Surface.Device,Feature,Surface.Context)>=0,'Worker GPU device');
  Require(Supports(Surface.Device,ID3D10Multithread,Guard),'Worker multithread interface');
  Guard.SetMultithreadProtected(True);
  Desc:=Default(TD3D11Texture2DDesc);Desc.Width:=640;Desc.Height:=360;
  Desc.MipLevels:=1;Desc.ArraySize:=1;Desc.SampleDesc.Count:=1;
  Desc.Format:=DXGI_FORMAT_B8G8R8A8_UNORM;Desc.Usage:=D3D11_USAGE_DEFAULT;
  Desc.BindFlags:=D3D11_BIND_RENDER_TARGET or D3D11_BIND_SHADER_RESOURCE;
  Initial.Data:=@F.Pixels[0];Initial.Pitch:=F.Stride;Initial.SlicePitch:=0;
  Require(Surface.Device.CreateTexture2D(Desc,@Initial,Surface.Texture)>=0,'Worker GPU texture');
  F.Pixels:=nil;
  for Cycle:=1 to 3 do begin
    E.Configure(TestConfiguration(640,360,30,2000000));
    for I:=0 to 3 do begin
      F.TimestampMilliseconds:=1000+I*40;
      E.EncodeFrame(F,Sink);
      Deadline:=GetTickCount64+10000;
      repeat
        Stats:=Worker.Statistics;
        Require(Stats.LastError='',Stats.LastError);
        if Stats.FramesEncoded>=QWord(I+1) then Break;
        Sleep(2);
      until GetTickCount64>=Deadline;
      Require(Stats.FramesEncoded=QWord(I+1),'Worker frame timeout');
    end;
    Sleep(100);
    Require(Worker.Statistics.FramesEncoded=4,'Idle submitted duplicate frames');
    E.Drain(Sink);
    Require(Collector.Count=Cycle*4,'Worker drain packet accounting');
    E.Reset;
  end;
  E:=nil;Sink:=nil;
  WriteLn('PASS worker owner-thread open/drain/reset/reconnect and idle without duplicate frames');
end;
begin
  try
    if TestSoftware then begin
      TimestampSequence(True,False);TimestampSequence(False,False);
      RunCase(1920,1080,True);RunCase(3840,2160,True);RunCase(1918,1078,True);RunCase(640,360);
      MissingLibraryFallback;DeviceChangeFallback;WorkerLifecycle;
      WriteLn('x264 integration tests passed: ',ParamStr(1));Halt(0);
    end;
    if TestCodec=vcHevc then begin
      HevcDecoderRecovery;
      Require((ProbeFFmpegHevc(nil) and 7)=7,'Local HEVC initialization probe');
      TimestampSequence(True,True);
      RunCase(1920,1080,True,False,True);RunCase(3840,2160,True,False,True);RunCase(1918,1078,True,False,True);
      RunCase(640,360,False,False,False);DeviceChangeFallback;WorkerLifecycle;
      WriteLn('HEVC codec integration tests passed: ',ParamStr(1));Halt(0);
    end;
    if (ParamStr(1)='--decode-gpu') or (ParamStr(1)='--decode-software') then begin
      TimestampSequence(True,True);
      RunCase(1920,1080,True,False,True);RunCase(3840,2160,True,False,True);RunCase(1918,1078,True,False,True);
      MissingLibraryFallback;
      if ParamStr(1)='--decode-gpu' then DecoderFallbackAndRecovery;
      WriteLn('FFmpeg decoder integration tests passed: ',ParamStr(1));Halt(0);
    end;
    NativeTimestampGuards;
    TimestampSequence(True,True);TimestampSequence(True,False);TimestampSequence(False,False);
    if ParamStr(1)='--timestamp-only' then Halt(0);
    RunCase(1920,1080,True,False,True);RunCase(3840,2160,True,False,True);RunCase(1918,1078,True,False,True);
    DeviceChangeFallback;WorkerLifecycle;
    if ParamStr(1)='--direct-only' then Halt(0);
    RunCase(1920,1080,True);RunCase(1920,1080);RunCase(3840,2160);
    RunCase(3840,2160,True);RunCase(1918,1078,True);
    RunCase(640,360,True,True);MissingLibraryFallback;
    WriteLn('All FFmpeg H264 integration tests passed.');
  except on E: Exception do begin WriteLn(E.ClassName,': ',E.Message);Halt(1);end;end;
end.
