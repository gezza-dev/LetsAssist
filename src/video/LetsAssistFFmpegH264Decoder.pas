unit LetsAssistFFmpegH264Decoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses SysUtils, Dynlibs, LetsAssistLog, LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf;

type
  TFFmpegDecoderModule = class(TInterfacedObject)
  public
    LibraryHandle: TLibHandle;
    Open: function(W,H,Gpu: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
    OpenCodec: function(Codec,W,H,Gpu: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
    Close: procedure(Handle: Pointer); cdecl;
    Send: function(Handle: Pointer; Data: PByte; Bytes: Cardinal; Pts: Int64): LongInt; cdecl;
    Receive: function(Handle: Pointer; out Picture: Pointer; out W,H: Cardinal; out Pts: Int64; out Gpu: Cardinal): LongInt; cdecl;
    Drain: function(Handle: Pointer): LongInt; cdecl;
    Error: function(Handle: Pointer): PAnsiChar; cdecl;
    FreePicture: procedure(Picture: Pointer); cdecl;
    GpuPicture: function(Picture: Pointer; out Device,Context,Texture: Pointer; out Slice: Cardinal): LongInt; cdecl;
    BgraPicture: function(Picture: Pointer; Data: PByte; Bytes: QWord; Stride: Cardinal; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
    Metrics: function(Handle: Pointer; out Gpu,Cpu,Readbacks: QWord): LongInt; cdecl;
    constructor Create(const Path: string);
    destructor Destroy; override;
  end;

function ProbeFFmpegHevc(const Logger: ILogger): Cardinal;
function ProbeFFmpegH264Profiles(const Logger: ILogger): Byte;

type
  TFFmpegH264Decoder = class(TInterfacedObject, IVideoDecoder, IVideoDecoderBackendState)
  private
    FModule: TFFmpegDecoderModule;
    FModuleRef: IInterface;
    FHandle: Pointer;
    FPath: string;
    FLogger: ILogger;
    FCompatibility: IVideoDecoder;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured, FDrained, FPreferHardware, FAllowFallback: Boolean;
    FMode: Integer; { 0 D3D11VA, 1 FFmpeg software, 2 compatibility }
    FFrames, FLastLog: QWord;
    FNameLock: TRTLCriticalSection;
    FName: string;
    FBackendKind:TVideoDecoderBackendKind;
    procedure SetName(const Value: string);
    procedure EnsureOpen;
    procedure Check(Status: LongInt);
    procedure CloseNative;
    procedure NextBackend(const Reason: string);
    function Pull(const Sink: IDecodedVideoFrameSink): LongInt;
    procedure LogMetrics(Final: Boolean);
  public
    constructor Create(const LibraryPath: string = ''; const Logger: ILogger = nil;
      const Compatibility: IVideoDecoder = nil; PreferHardware: Boolean = True;
      AllowFallback: Boolean = True);
    destructor Destroy; override;
    function DecoderName: string;
    function DecoderBackendInfo:TVideoDecoderBackendInfo;
    procedure Configure(const Configuration: TVideoEncoderConfiguration);
    procedure DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
    procedure Drain(const Sink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

implementation

uses Windows, D3D11DxgiMinimal;

function ProbeFFmpegH264Profiles(const Logger: ILogger): Byte;
type
 TOpenHW=function(Backend,Codec:Cardinal;Device:Pointer;W,H,FN,FD,Rate:Cardinal;out Handle:Pointer;Error:PAnsiChar;Capacity:Cardinal):LongInt;cdecl;
 TOpenSW=function(W,H,FN,FD,Rate:Cardinal;out Handle:Pointer;Error:PAnsiChar;Capacity:Cardinal):LongInt;cdecl;
 TClose=procedure(Handle:Pointer);cdecl;
var Lib:TLibHandle;OpenHW:TOpenHW;OpenSW:TOpenSW;Close:TClose;Handle:Pointer;
 Error:array[0..511] of AnsiChar;Path:string;
begin
 Result:=0;Path:=ExtractFilePath(ParamStr(0))+'ffmpeg'+DirectorySeparator+'letsassist_ffmpeg.dll';
 Lib:=LoadLibraryExW(PWideChar(UnicodeString(Path)),0,$100 or $1000);if Lib=NilHandle then Exit;
 try
  Pointer(OpenHW):=GetProcedureAddress(Lib,'la_ffmpeg_open_hardware');
  Pointer(OpenSW):=GetProcedureAddress(Lib,'la_ffmpeg_open_x264');
  Pointer(Close):=GetProcedureAddress(Lib,'la_ffmpeg_close');if not Assigned(Close) then Exit;
  Handle:=nil;FillChar(Error,SizeOf(Error),0);
  if Assigned(OpenHW) and (OpenHW(0,0,nil,320,180,30,1,2000000,Handle,@Error[0],SizeOf(Error))=0) then Result:=Result or 1;
  if Handle<>nil then Close(Handle);
  Handle:=nil;FillChar(Error,SizeOf(Error),0);
  if Assigned(OpenSW) and (OpenSW(320,180,30,1,2000000,Handle,@Error[0],SizeOf(Error))=0) then Result:=Result or 2;
  if Handle<>nil then Close(Handle);
  if Logger<>nil then Logger.Log(llInfo,Format('H.264 codec catalog probe: hardware %s, software %s',
    [BoolToStr((Result and 1)<>0,True),BoolToStr((Result and 2)<>0,True)]));
 finally UnloadLibrary(Lib);end;
end;

function ProbeFFmpegHevc(const Logger: ILogger): Cardinal;
type TProbe = function(Error: PAnsiChar; Capacity: Cardinal): Cardinal; cdecl;
var Lib: TLibHandle; Probe: TProbe; Error: array[0..511] of AnsiChar; Path: string;
begin
  Result:=0;Path:=ExtractFilePath(ParamStr(0))+'ffmpeg'+DirectorySeparator+'letsassist_ffmpeg.dll';
  Lib:=LoadLibraryExW(PWideChar(UnicodeString(Path)),0,$100 or $1000);
  if Lib=NilHandle then begin if Logger<>nil then Logger.Log(llWarning,'HEVC unavailable: optional FFmpeg libraries could not load; using H.264');Exit;end;
  try
    Pointer(Probe):=GetProcedureAddress(Lib,'la_ffmpeg_probe_hevc');
    if not Assigned(Probe) then Exit;
    FillChar(Error,SizeOf(Error),0);Result:=Probe(@Error[0],SizeOf(Error));
    if Logger<>nil then Logger.Log(llInfo,Format('HEVC initialization probe: encoder %s, GPU decoder %s, software decoder %s; %s',
      [BoolToStr((Result and 1)<>0,True),BoolToStr((Result and 2)<>0,True),BoolToStr((Result and 4)<>0,True),string(PAnsiChar(@Error[0]))]));
  finally UnloadLibrary(Lib);end;
end;

type
  EFFmpegDecodeNative = class(EVideoDecoder);
  TFFmpegDecodedSurface = class(TInterfacedObject, IDecodedVideoFrameSurface,
    ID3D11DecodedFrameSurfaceAccess)
  private
    FModule: TFFmpegDecoderModule;
    FModuleRef: IInterface;
    FPicture, FDevice, FContext, FTexture: Pointer;
    FWidth,FHeight,FSlice: Cardinal;
  public
    constructor Create(Module: TFFmpegDecoderModule; Picture: Pointer; W,H: Cardinal);
    destructor Destroy; override;
    function BackendName: string;
    procedure Materialize(out Pixels: TBytes; out Stride: Cardinal);
    function GetD3D11Device: ID3D11Device;
    function GetD3D11Context: ID3D11DeviceContext;
    function GetD3D11Texture: ID3D11Texture2D;
    function GetD3D11SubresourceIndex: Cardinal;
  end;

constructor TFFmpegDecoderModule.Create(const Path: string);
type TAbi = function: Cardinal; cdecl;
var Abi: TAbi;
  function Symbol(const Name: AnsiString): Pointer;
  begin
    Result:=GetProcedureAddress(LibraryHandle,Name);
    if Result=nil then raise EFFmpegDecodeNative.Create('Missing FFmpeg decoder symbol: '+Name);
  end;
begin
  inherited Create;
  LibraryHandle:=LoadLibraryExW(PWideChar(UnicodeString(Path)),0,$100 or $1000);
  if LibraryHandle=NilHandle then raise EFFmpegDecodeNative.Create('Cannot load optional FFmpeg decoder: '+Path);
  Pointer(Abi):=Symbol('la_ffmpeg_decoder_abi');
  if Abi()<>1 then raise EFFmpegDecodeNative.Create('Unsupported FFmpeg decoder ABI');
  Pointer(Open):=Symbol('la_ffmpeg_decoder_open');Pointer(Close):=Symbol('la_ffmpeg_decoder_close');
  Pointer(OpenCodec):=Symbol('la_ffmpeg_decoder_open_codec');
  Pointer(Send):=Symbol('la_ffmpeg_decoder_send');Pointer(Receive):=Symbol('la_ffmpeg_decoder_receive');
  Pointer(Drain):=Symbol('la_ffmpeg_decoder_drain');Pointer(Error):=Symbol('la_ffmpeg_decoder_error');
  Pointer(FreePicture):=Symbol('la_ffmpeg_picture_free');Pointer(GpuPicture):=Symbol('la_ffmpeg_picture_gpu');
  Pointer(BgraPicture):=Symbol('la_ffmpeg_picture_bgra');Pointer(Metrics):=Symbol('la_ffmpeg_decoder_metrics');
end;

destructor TFFmpegDecoderModule.Destroy;
begin
  if LibraryHandle<>NilHandle then UnloadLibrary(LibraryHandle);
  inherited Destroy;
end;

constructor TFFmpegDecodedSurface.Create(Module: TFFmpegDecoderModule; Picture: Pointer; W,H: Cardinal);
begin
  inherited Create;
  FModule:=Module;FModuleRef:=Module;FWidth:=W;FHeight:=H;
  if Module.GpuPicture(Picture,FDevice,FContext,FTexture,FSlice)<>0 then
    raise EFFmpegDecodeNative.Create('Invalid FFmpeg GPU picture');
  FPicture:=Picture; { Adopt only after successful construction. }
end;

destructor TFFmpegDecodedSurface.Destroy;
begin
  if FPicture<>nil then FModule.FreePicture(FPicture);
  FModuleRef:=nil;inherited Destroy;
end;
function TFFmpegDecodedSurface.BackendName: string;
begin Result:='FFmpeg D3D11VA decoded surface';end;
function TFFmpegDecodedSurface.GetD3D11Device: ID3D11Device;
begin Result:=ID3D11Device(FDevice);end;
function TFFmpegDecodedSurface.GetD3D11Context: ID3D11DeviceContext;
begin Result:=ID3D11DeviceContext(FContext);end;
function TFFmpegDecodedSurface.GetD3D11Texture: ID3D11Texture2D;
begin Result:=ID3D11Texture2D(FTexture);end;
function TFFmpegDecodedSurface.GetD3D11SubresourceIndex: Cardinal;
begin Result:=FSlice;end;
procedure TFFmpegDecodedSurface.Materialize(out Pixels: TBytes; out Stride: Cardinal);
var Error: array[0..511] of AnsiChar;
begin
  Stride:=FWidth*4;SetLength(Pixels,QWord(Stride)*FHeight);
  if FModule.BgraPicture(FPicture,@Pixels[0],Length(Pixels),Stride,@Error[0],SizeOf(Error))<>0 then
    raise EVideoDecoder.Create('FFmpeg frame readback: '+string(PAnsiChar(@Error[0])));
end;

constructor TFFmpegH264Decoder.Create(const LibraryPath: string; const Logger: ILogger;
  const Compatibility: IVideoDecoder; PreferHardware: Boolean; AllowFallback: Boolean);
begin
  inherited Create;InitCriticalSection(FNameLock);
  FLogger:=Logger;FCompatibility:=Compatibility;FPreferHardware:=PreferHardware;FAllowFallback:=AllowFallback;
  FPath:=LibraryPath;
  if FPath='' then FPath:=ExtractFilePath(ParamStr(0))+'ffmpeg'+DirectorySeparator+'letsassist_ffmpeg.dll';
  FPath:=ExpandFileName(FPath);SetName('FFmpeg H.264 decoder (initializing)');
end;
destructor TFFmpegH264Decoder.Destroy;
begin
  Reset;FModuleRef:=nil;FModule:=nil;DoneCriticalSection(FNameLock);inherited Destroy;
end;
procedure TFFmpegH264Decoder.SetName(const Value: string);
begin EnterCriticalSection(FNameLock);try FName:=Value;finally LeaveCriticalSection(FNameLock);end;end;
function TFFmpegH264Decoder.DecoderName: string;
begin EnterCriticalSection(FNameLock);try Result:=FName;finally LeaveCriticalSection(FNameLock);end;end;
function TFFmpegH264Decoder.DecoderBackendInfo:TVideoDecoderBackendInfo;
var State:IVideoDecoderBackendState;
begin
  if (FMode=2) and Supports(FCompatibility,IVideoDecoderBackendState,State) then
    Exit(State.DecoderBackendInfo);
  Result:=Default(TVideoDecoderBackendInfo);
  Result.Configured:=FConfigured;Result.Codec:=FConfiguration.Codec;
  Result.Kind:=FBackendKind;
end;
procedure TFFmpegH264Decoder.Check(Status: LongInt);
begin
  if Status<0 then raise EFFmpegDecodeNative.Create('FFmpeg decode: '+string(FModule.Error(FHandle)));
end;
procedure TFFmpegH264Decoder.EnsureOpen;
var Error: array[0..511] of AnsiChar; Status: LongInt;
begin
  if FHandle<>nil then Exit;
  if FModule=nil then begin FModule:=TFFmpegDecoderModule.Create(FPath);FModuleRef:=FModule;end;
  Status:=FModule.OpenCodec(Ord(FConfiguration.Codec),FConfiguration.Width,FConfiguration.Height,Ord(FMode=0),FHandle,@Error[0],SizeOf(Error));
  if Status<>0 then raise EFFmpegDecodeNative.Create('FFmpeg decoder open: '+string(PAnsiChar(@Error[0])));
  if FMode=0 then SetName('FFmpeg H.264 D3D11VA GPU decoder') else SetName('FFmpeg H.264 software decoder');
  if FConfiguration.Codec=vcHevc then
    if FMode=0 then SetName('FFmpeg H.265 D3D11VA GPU decoder') else SetName('FFmpeg H.265 software decoder');
  if FLogger<>nil then FLogger.Log(llInfo,'Video decoder active: '+DecoderName);
end;
procedure TFFmpegH264Decoder.LogMetrics(Final: Boolean);
var G,C,R: QWord;
begin
  if (FHandle=nil) or ((not Final) and (FLastLog<>0) and (GetTickCount64-FLastLog<5000)) then Exit;
  FLastLog:=GetTickCount64;
  if FModule.Metrics(FHandle,G,C,R)<>0 then Exit;
  if FLogger<>nil then try FLogger.Log(llInfo,Format(
    'FFmpeg decode cumulative: GPU/software frames %d/%d, compatibility readbacks %d, final %s',
    [G,C,R,BoolToStr(Final,True)]));except end;
end;
procedure TFFmpegH264Decoder.CloseNative;
begin
  if FHandle<>nil then begin LogMetrics(True);FModule.Close(FHandle);FHandle:=nil;end;
end;
procedure TFFmpegH264Decoder.NextBackend(const Reason: string);
begin
  if not FAllowFallback then raise EFFmpegDecodeNative.Create(Reason);
  CloseNative;FBackendKind:=vdbUnknown;Inc(FMode);
  if (FModule=nil) and (FMode=1) then Inc(FMode); { Missing DLL cannot provide software either. }
  if (FMode>2) or ((FMode=2) and ((FCompatibility=nil) or (FConfiguration.Codec<>vcH264))) then raise EFFmpegDecodeNative.Create(Reason);
  if FMode=2 then begin FCompatibility.Configure(FConfiguration);SetName('Compatibility H.264 decoder');end
  else if FConfiguration.Codec=vcHevc then SetName('FFmpeg H.265 software decoder (initializing)')
  else SetName('FFmpeg H.264 software decoder (initializing)');
  if FLogger<>nil then FLogger.Log(llWarning,'Video decoder fallback: '+Reason+'; selected '+DecoderName);
end;
procedure TFFmpegH264Decoder.Configure(const Configuration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(Configuration);Reset;
  FConfiguration:=Configuration;FConfigured:=True;FMode:=Ord(not FPreferHardware);
  FBackendKind:=vdbUnknown;
end;
function TFFmpegH264Decoder.Pull(const Sink: IDecodedVideoFrameSink): LongInt;
var P: Pointer; W,H,Gpu: Cardinal; Pts: Int64; Frame: TDecodedVideoFrame;
    Error: array[0..511] of AnsiChar; I: Integer;
begin
  for I:=1 to 64 do begin
    P:=nil;Result:=FModule.Receive(FHandle,P,W,H,Pts,Gpu);Check(Result);
    if Result<>0 then Exit;
    if Gpu<>0 then FBackendKind:=vdbHardware else FBackendKind:=vdbSoftware;
    try
      Frame:=Default(TDecodedVideoFrame);Frame.Width:=W;Frame.Height:=H;Frame.TimestampMilliseconds:=Pts;
      if Gpu<>0 then begin Frame.Surface:=TFFmpegDecodedSurface.Create(FModule,P,W,H);P:=nil;end
      else begin
        Frame.Stride:=W*4;SetLength(Frame.Pixels,QWord(Frame.Stride)*H);
        if FModule.BgraPicture(P,@Frame.Pixels[0],Length(Frame.Pixels),Frame.Stride,@Error[0],SizeOf(Error))<>0 then
          raise EFFmpegDecodeNative.Create('FFmpeg decoded pixels: '+string(PAnsiChar(@Error[0])));
      end;
    finally if P<>nil then FModule.FreePicture(P);end;
    Inc(FFrames);Sink.ConsumeDecodedFrame(Frame);Frame:=Default(TDecodedVideoFrame);
  end;
  raise EFFmpegDecodeNative.Create('FFmpeg decoded output exceeded bounded limit');
end;
procedure TFFmpegH264Decoder.DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
var Status: LongInt; Before: QWord;
begin
  if not FConfigured or FDrained or (Sink=nil) then raise EVideoDecoder.Create('Invalid FFmpeg decoder state/sink');
  if (Packet.Codec<>FConfiguration.Codec) or (Length(Packet.Data)>16777216) or
    (Packet.TimestampMilliseconds>QWord(High(Int64))) then raise EVideoDecoder.Create('Invalid H.264 packet');
  if Length(Packet.Data)=0 then begin if vpfEndOfStream in Packet.Flags then Drain(Sink);Exit;end;
  Before:=FFrames;
  repeat
    if FMode=2 then begin FCompatibility.DecodePacket(Packet,Sink);SetName(FCompatibility.DecoderName);Exit;end;
    try
      EnsureOpen;
      Status:=FModule.Send(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds);Check(Status);
      if Status=1 then begin Pull(Sink);Status:=FModule.Send(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds);Check(Status);end;
      if Status<>0 then raise EFFmpegDecodeNative.Create('FFmpeg decoder made no input progress');
      Pull(Sink);LogMetrics(False);Exit;
    except on E: EFFmpegDecodeNative do begin
      NextBackend(E.Message);
      if not (vpfKeyFrame in Packet.Flags) or (FFrames<>Before) then
        raise EVideoDecoderRecoveryNeeded.Create('Decoder switched backend; a new keyframe is required');
    end;end;
  until False;
end;
procedure TFFmpegH264Decoder.Drain(const Sink: IDecodedVideoFrameSink);
var Status: LongInt;
begin
  if not FConfigured or (Sink=nil) then raise EVideoDecoder.Create('Invalid decoder drain');
  if FDrained then Exit;
  if FMode=2 then FCompatibility.Drain(Sink)
  else if FHandle<>nil then begin
    Status:=FModule.Drain(FHandle);Check(Status);
    if Status=1 then begin Pull(Sink);Status:=FModule.Drain(FHandle);Check(Status);end;
    if Status<>0 then raise EVideoDecoder.Create('FFmpeg drain made no progress');
    Pull(Sink);
  end;
  FDrained:=True;
end;
procedure TFFmpegH264Decoder.Reset;
begin
  CloseNative;if FCompatibility<>nil then FCompatibility.Reset;
  FConfigured:=False;FDrained:=False;FFrames:=0;FLastLog:=0;FBackendKind:=vdbUnknown;
  SetName('FFmpeg H.264 decoder (initializing)');
end;
function TFFmpegH264Decoder.IsConfigured: Boolean;
begin Result:=FConfigured;end;
end.
