unit LetsAssistNativeFFmpegDecoder;
{$mode objfpc}{$H+}
{$interfaces com}
interface
uses SysUtils, Dynlibs, LetsAssistVideoDecoderIntf, LetsAssistVideoEncoderIntf, LetsAssistLog;
type
  TNativeFFmpegDecoder = class(TInterfacedObject, IVideoDecoder, IVideoDecoderBackendState)
  private
    FLibrary: TLibHandle;
    FHandle: Pointer;
    FNativeLibrary:IInterface;

    FReceiveSurface:function(Handle:Pointer;out Surface:Pointer;out Pixels:PByte;
      out W,H,Stride:Cardinal;out Pts:Int64;out Hardware:Cardinal):LongInt;cdecl;
    FSurfaceBuffer:function(Surface:Pointer):Pointer;cdecl;
    FSurfaceRelease:procedure(Surface:Pointer);cdecl;
    FSurfaceMaterialize:function(Surface:Pointer;out Pixels:PByte;out Stride:Cardinal):LongInt;cdecl;
    FHardware:function(Handle:Pointer):LongInt;cdecl;
    FHardwareLogged:Boolean;
    FBackendKind:TVideoDecoderBackendKind;
    FSoftwareFallback,FPacketProducedFrame:Boolean;
    FConfiguration:TVideoEncoderConfiguration;
    FLogger:ILogger;

    FCodec: TVideoCodec;
    FLastSink: IDecodedVideoFrameSink;
    FPreferHardware: Boolean;
    FOpen: function(Codec,W,H,Hardware: Cardinal; out Handle: Pointer;
      Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
    FClose: procedure(Handle: Pointer); cdecl;
    FSend: function(Handle: Pointer; Data: PByte; Bytes: Cardinal; Pts: Int64): LongInt; cdecl;
    FReceive: function(Handle: Pointer; out Pixels: PByte; out W,H,Stride: Cardinal;
      out Pts: Int64; out Hardware: Cardinal): LongInt; cdecl;
    FDrain: function(Handle: Pointer): LongInt; cdecl;
    FError: function(Handle: Pointer): PAnsiChar; cdecl;
    procedure OpenBackend(Hardware:Boolean);
    procedure Check(Status: LongInt);
    procedure Pull(const Sink: IDecodedVideoFrameSink);
  public
    class function SoftwareEncoding(const LibraryPath:string):Cardinal;static;
    class function HardwareH264Encoding(const LibraryPath:string;out Detail:string):Boolean;static;
    class function HardwareHevcEncoding(const LibraryPath:string):Boolean;static;overload;
    class function HardwareHevcEncoding(const LibraryPath:string;out Detail:string):Boolean;static;overload;
    constructor Create(const LibraryPath: string; PreferHardware: Boolean = True; const Logger:ILogger=nil);
    destructor Destroy; override;
    function DecoderName: string;
    function DecoderBackendInfo:TVideoDecoderBackendInfo;
    procedure Configure(const Configuration: TVideoEncoderConfiguration);
    procedure DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
    procedure Drain(const Sink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

function NativeDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;

{ Internal Mac renderer access: the returned pixels are read-only and are
  borrowed while the surface reference remains alive. }
procedure OwnNativeDecodedFrame(var Frame:TDecodedVideoFrame);
function TryNativeDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;

implementation
const
  {$ifdef darwin}VideoSymbolPrefix='la_mac_video_'; HardwareName='VideoToolbox';{$else}
  {$ifdef linux}VideoSymbolPrefix='la_linux_video_'; HardwareName='VAAPI';
  {$else}{$fatal Unsupported native FFmpeg decoder platform}{$endif}{$endif}
type
  ENativeDecoderBackend=class(EVideoDecoder);
  TNativeVideoLibrary=class(TInterfacedObject)
    Handle:TLibHandle;
    constructor Create(const Path:string);
    destructor Destroy;override;
  end;
constructor TNativeVideoLibrary.Create(const Path:string);
begin
  inherited Create;Handle:=LoadLibrary(Path);
  if Handle=NilHandle then raise EVideoDecoder.Create('Cannot load native video decoder: '+GetLoadErrorStr);
end;
destructor TNativeVideoLibrary.Destroy;
begin if Handle<>NilHandle then UnloadLibrary(Handle);inherited Destroy;end;

type
  INativePixelBufferSurface=interface
    ['{886BB8E2-2600-49C5-A264-AEA46C1844E8}']
    function PixelBuffer:Pointer;
  end;
  TNativePixelBufferSurface=class(TInterfacedObject,IDecodedVideoFrameSurface,INativePixelBufferSurface)
  private
    FLease:IInterface;
    FSurface:Pointer;
    FHeight:Cardinal;
    FBuffer:function(Surface:Pointer):Pointer;cdecl;
    FRelease:procedure(Surface:Pointer);cdecl;
    FMaterialize:function(Surface:Pointer;out Pixels:PByte;out Stride:Cardinal):LongInt;cdecl;
  public
    constructor Create(Owner:TNativeFFmpegDecoder;Surface:Pointer;Height:Cardinal);
    destructor Destroy;override;
    function BackendName:string;
    function PixelBuffer:Pointer;
    procedure Materialize(out Pixels:TBytes;out Stride:Cardinal);
  end;
constructor TNativePixelBufferSurface.Create(Owner:TNativeFFmpegDecoder;Surface:Pointer;Height:Cardinal);
begin
 inherited Create;FLease:=Owner.FNativeLibrary;FSurface:=Surface;FHeight:=Height;
 FBuffer:=Owner.FSurfaceBuffer;FRelease:=Owner.FSurfaceRelease;FMaterialize:=Owner.FSurfaceMaterialize;
end;
destructor TNativePixelBufferSurface.Destroy;
begin FRelease(FSurface);FLease:=nil;inherited Destroy;end;
function TNativePixelBufferSurface.BackendName:string;
begin {$IFDEF LINUX}Result:='Linux VAAPI surface';{$ELSE}Result:='macOS VideoToolbox CVPixelBuffer';{$ENDIF}end;
function TNativePixelBufferSurface.PixelBuffer:Pointer;
begin Result:=FBuffer(FSurface);end;
procedure TNativePixelBufferSurface.Materialize(out Pixels:TBytes;out Stride:Cardinal);
var Native:PByte;
begin
 if FMaterialize(FSurface,Native,Stride)<>1 then raise EVideoDecoder.Create('GPU frame materialization failed');
 SetLength(Pixels,SizeInt(Stride)*FHeight);Move(Native^,Pixels[0],Length(Pixels));
end;
function NativeDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;
var Access:INativePixelBufferSurface;
begin
 Result:=nil;if Supports(Frame.Surface,INativePixelBufferSurface,Access) then Result:=Access.PixelBuffer;
end;

type
  INativeDecodedFramePixels=interface
    ['{69846CC4-F8D1-446C-9271-76E9A4843DF8}']
    procedure View(out Frame:TDecodedVideoFrame);
  end;
  TOwnedDecodedFrame=class(TInterfacedObject,IDecodedVideoFrameSurface,INativeDecodedFramePixels)
  private
    FFrame:TDecodedVideoFrame;
  public
    constructor Create(const Frame:TDecodedVideoFrame);
    destructor Destroy;override;
    function BackendName:string;
    procedure Materialize(out Pixels:TBytes;out Stride:Cardinal);
    procedure View(out Frame:TDecodedVideoFrame);
  end;
constructor TOwnedDecodedFrame.Create(const Frame:TDecodedVideoFrame);
begin inherited Create;FFrame:=Frame;end;
destructor TOwnedDecodedFrame.Destroy;
begin ClearDecodedVideoFrame(FFrame);inherited Destroy;end;
function TOwnedDecodedFrame.BackendName:string;
begin Result:='Owned BGRA';end;
procedure TOwnedDecodedFrame.Materialize(out Pixels:TBytes;out Stride:Cardinal);
begin Pixels:=Copy(FFrame.Pixels);Stride:=FFrame.Stride;end;
procedure TOwnedDecodedFrame.View(out Frame:TDecodedVideoFrame);
begin Frame:=FFrame;end;
procedure OwnNativeDecodedFrame(var Frame:TDecodedVideoFrame);
begin
  ValidateDecodedVideoFrame(Frame);
  if Assigned(Frame.Surface) then raise EVideoDecoder.Create('Decoded frame is already owned');
  Frame.Surface:=TOwnedDecodedFrame.Create(Frame);
  Frame.Pixels:=nil; { Transfer the single BGRA allocation to the lease. }
end;
function TryNativeDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;
var Pixels:INativeDecodedFramePixels;
begin
  View:=Default(TDecodedVideoFrame);
  Result:=Supports(Frame.Surface,INativeDecodedFramePixels,Pixels);
  if Result then Pixels.View(View);
end;

class function TNativeFFmpegDecoder.SoftwareEncoding(const LibraryPath:string):Cardinal;
type TAvailable=function:Cardinal;cdecl;
var Lib:TLibHandle;Available:TAvailable;
begin
  Result:=0;Lib:=LoadLibrary(LibraryPath);if Lib=NilHandle then Exit;
  try Pointer(Available):=GetProcedureAddress(Lib,'la_ffmpeg_software_codecs');
    if Assigned(Available) then Result:=Available();
  finally UnloadLibrary(Lib);end;
end;
class function TNativeFFmpegDecoder.HardwareHevcEncoding(const LibraryPath:string):Boolean;
var Detail:string;
begin Result:=HardwareHevcEncoding(LibraryPath,Detail);end;
function ProbeNativeCodec(const LibraryPath,SymbolName:string;out Detail:string):Boolean;
type TProbe=function(Error:PAnsiChar;Capacity:Cardinal):Cardinal;cdecl;
var Lib:TLibHandle;Probe:TProbe;Error:array[0..511] of AnsiChar;
begin
  Result:=False;Detail:='';Lib:=LoadLibrary(LibraryPath);
  if Lib=NilHandle then begin Detail:=GetLoadErrorStr;Exit;end;
  try
    Pointer(Probe):=GetProcedureAddress(Lib,SymbolName);
    FillChar(Error,SizeOf(Error),0);
    if Assigned(Probe) then begin
      Result:=(Probe(@Error[0],SizeOf(Error)) and 1)<>0;
      if not Result then Detail:=string(PAnsiChar(@Error[0]));
    end else Detail:='Missing native codec probe: '+SymbolName;
  finally UnloadLibrary(Lib);end;
end;
class function TNativeFFmpegDecoder.HardwareHevcEncoding(const LibraryPath:string;out Detail:string):Boolean;
begin Result:=ProbeNativeCodec(LibraryPath,'la_ffmpeg_probe_hevc',Detail);end;
class function TNativeFFmpegDecoder.HardwareH264Encoding(const LibraryPath:string;out Detail:string):Boolean;
begin Result:=ProbeNativeCodec(LibraryPath,'la_ffmpeg_probe_h264',Detail);end;
constructor TNativeFFmpegDecoder.Create(const LibraryPath: string; PreferHardware: Boolean; const Logger:ILogger);
type TAbi = function: Cardinal; cdecl;
var Abi: TAbi; Lib:TNativeVideoLibrary;
  function Symbol(const Name: string): Pointer;
  begin
    Result := GetProcedureAddress(FLibrary, Name);
    if Result = nil then raise EVideoDecoder.Create('Missing native video symbol: ' + Name);
  end;
begin
  inherited Create;
  FPreferHardware := PreferHardware;FLogger:=Logger;
  Lib:=TNativeVideoLibrary.Create(LibraryPath);FNativeLibrary:=Lib;FLibrary:=Lib.Handle;
  Pointer(Abi) := Symbol(VideoSymbolPrefix+'abi');
  if Abi() <> 1 then raise EVideoDecoder.Create('Unsupported native video ABI');
  Pointer(FOpen) := Symbol(VideoSymbolPrefix+'open'); Pointer(FClose) := Symbol(VideoSymbolPrefix+'close');
  Pointer(FSend) := Symbol(VideoSymbolPrefix+'send'); Pointer(FReceive) := Symbol(VideoSymbolPrefix+'receive');
  Pointer(FDrain) := Symbol(VideoSymbolPrefix+'drain'); Pointer(FError) := Symbol(VideoSymbolPrefix+'error');

  Pointer(FReceiveSurface):=GetProcedureAddress(FLibrary,VideoSymbolPrefix+'receive_surface');
  Pointer(FSurfaceBuffer):=GetProcedureAddress(FLibrary,VideoSymbolPrefix+'surface_buffer');
  Pointer(FSurfaceRelease):=GetProcedureAddress(FLibrary,VideoSymbolPrefix+'surface_release');
  Pointer(FSurfaceMaterialize):=GetProcedureAddress(FLibrary,VideoSymbolPrefix+'surface_materialize');
  Pointer(FHardware):=Symbol(VideoSymbolPrefix+'decoder_hardware');
  if Assigned(FReceiveSurface) and (not Assigned(FSurfaceBuffer) or not Assigned(FSurfaceRelease) or
    not Assigned(FSurfaceMaterialize)) then raise EVideoDecoder.Create('Incomplete native decoded surface ABI');

end;
destructor TNativeFFmpegDecoder.Destroy;
begin Reset;FNativeLibrary:=nil;FLibrary:=NilHandle;inherited Destroy;end;
function TNativeFFmpegDecoder.DecoderName: string;
begin
  if FPreferHardware and not FSoftwareFallback then Result := 'FFmpeg / '+HardwareName+' with software fallback'
  else Result := 'FFmpeg software';
end;
procedure TNativeFFmpegDecoder.Check(Status: LongInt);
begin if Status < 0 then raise ENativeDecoderBackend.Create(string(FError(FHandle))); end;
function TNativeFFmpegDecoder.DecoderBackendInfo:TVideoDecoderBackendInfo;
begin
  Result:=Default(TVideoDecoderBackendInfo);
  Result.Configured:=FHandle<>nil;Result.Codec:=FCodec;Result.Kind:=FBackendKind;
end;
procedure TNativeFFmpegDecoder.OpenBackend(Hardware:Boolean);
var Error:array[0..255] of AnsiChar;
begin
  if FHandle<>nil then FClose(FHandle);
  FHandle:=nil;FillChar(Error,SizeOf(Error),0);
  if FOpen(Ord(FConfiguration.Codec),FConfiguration.Width,FConfiguration.Height,
    Ord(Hardware),FHandle,@Error[0],SizeOf(Error))<>0 then
    raise ENativeDecoderBackend.Create(string(PAnsiChar(@Error[0])));
  FHardwareLogged:=False;
  FBackendKind:=vdbUnknown;
  if not Hardware then FBackendKind:=vdbSoftware;
end;
procedure TNativeFFmpegDecoder.Configure(const Configuration:TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(Configuration);
  Reset;FConfiguration:=Configuration;FCodec:=Configuration.Codec;
  { Once a hardware backend has failed, retain software for this decoder's
    lifetime, including subsequent resolution/configuration boundaries. }
  try OpenBackend(FPreferHardware and not FSoftwareFallback);
  except on E:ENativeDecoderBackend do begin
    if not FPreferHardware or FSoftwareFallback then raise;
    FSoftwareFallback:=True;
    if FLogger<>nil then
      try FLogger.Log(llWarning,'Video decoder hardware open failed; using software: '+E.Message);except end;
    OpenBackend(False);
  end;end;
end;
procedure TNativeFFmpegDecoder.Pull(const Sink: IDecodedVideoFrameSink);
var Frame: TDecodedVideoFrame; Pixels: PByte; Pts: Int64; Hardware: Cardinal; Status: LongInt;
   Surface:Pointer;
begin
  try
  repeat
    Frame := Default(TDecodedVideoFrame);

    Surface:=nil;
    if Assigned(FReceiveSurface) then
      Status:=FReceiveSurface(FHandle,Surface,Pixels,Frame.Width,Frame.Height,Frame.Stride,Pts,Hardware)
    else Status:=FReceive(FHandle,Pixels,Frame.Width,Frame.Height,Frame.Stride,Pts,Hardware);
    Check(Status); if Status = 0 then Exit;

    { Prefer the public physical-acceleration property when it is exposed.
      Otherwise report the active VideoToolbox/CPU backend, not its preference.
      Hardware=1 identifies an actual VideoToolbox output, independently of
      the subsequent Metal/bitmap renderer. Physical verification stays in logs. }
    if not FHardwareLogged then case FHardware(FHandle) of
      0:FBackendKind:=vdbSoftware;
      1:FBackendKind:=vdbHardware;
      else if Hardware<>0 then FBackendKind:=vdbHardware
        else FBackendKind:=vdbSoftware;
    end;

      if not FHardwareLogged then begin
        WriteLn('Video decoder: ',HardwareName,' surface=',Hardware,'; physical hardware=',FHardware(FHandle),
          ' (-1=not verified, 0=software, 1=hardware)');Flush(Output);
        if FLogger<>nil then
          try FLogger.Log(llInfo,Format('Video decoder active: surface=%d physical_hardware=%d software_fallback=%s',
            [Hardware,FHardware(FHandle),BoolToStr(FSoftwareFallback,True)]));except end;
        FHardwareLogged:=True;
      end;

    if Surface<>nil then begin
      Frame.Surface:=TNativePixelBufferSurface.Create(Self,Surface,Frame.Height);
      Frame.PixelFormat:=vpfBgra32;
      if Pts>=0 then Frame.TimestampMilliseconds:=Pts;
      try ValidateDecodedVideoFrame(Frame);Sink.ConsumeDecodedFrame(Frame);FPacketProducedFrame:=True;
      finally ClearDecodedVideoFrame(Frame);end;
      Continue;
    end;

    if (Frame.Width > 8192) or (Frame.Height > 8192) or
      (QWord(Frame.Width)*Frame.Height > 33554432) or (Pixels = nil) or
      (Frame.Stride <> Frame.Width*4) then raise EVideoDecoder.Create('Invalid native video frame');
    Frame.PixelFormat := vpfBgra32;
    if Pts >= 0 then Frame.TimestampMilliseconds := Pts;
    SetLength(Frame.Pixels, SizeInt(Frame.Stride)*Frame.Height);
    Move(Pixels^, Frame.Pixels[0], Length(Frame.Pixels));

    OwnNativeDecodedFrame(Frame);

    try ValidateDecodedVideoFrame(Frame); Sink.ConsumeDecodedFrame(Frame);FPacketProducedFrame:=True;
    finally ClearDecodedVideoFrame(Frame); end;
  until False;
  except
    on E:ENativeDecoderBackend do raise;
    on E: Exception do
    raise EVideoDecoder.Create('Frame receive: ' + E.Message + ' at ' + BackTraceStrFunc(ExceptAddr));
  end;
end;
procedure TNativeFFmpegDecoder.DecodePacket(const Packet:TEncodedVideoPacket;const Sink:IDecodedVideoFrameSink);
  procedure Submit;
  var Status:LongInt;
  begin
    Status:=FSend(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds);
    if Status=1 then begin
      Pull(Sink);Status:=FSend(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds);
    end;
    if Status=1 then raise ENativeDecoderBackend.Create('Video decoder made no progress');
    Check(Status);Pull(Sink);
  end;
begin
  if not IsConfigured then raise EVideoDecoder.Create('Video decoder is not configured');
  if (Packet.Codec<>FCodec) or (Length(Packet.Data)=0) or
    (Length(Packet.Data)>32*1024*1024) then raise EVideoDecoder.Create('Invalid encoded video packet');
  FLastSink:=Sink;FPacketProducedFrame:=False;
  try Submit;
  except on E:ENativeDecoderBackend do begin
    if not FPreferHardware or FSoftwareFallback then raise;
    if FLogger<>nil then
      try FLogger.Log(llWarning,
        'Video decoder hardware failed; reopening same codec in software: '+E.Message);except end;
    FSoftwareFallback:=True;OpenBackend(False);
    if (vpfKeyFrame in Packet.Flags) and not FPacketProducedFrame then Submit
    else raise EVideoDecoderRecoveryNeeded.Create('Software decoder awaits a new keyframe');
  end;end;
end;
procedure TNativeFFmpegDecoder.Drain(const Sink: IDecodedVideoFrameSink);
var Status: LongInt;
begin
  if not IsConfigured then Exit;
  Status := FDrain(FHandle);
  if Status = 1 then begin Pull(Sink); Status := FDrain(FHandle); end;
  if Status = 1 then raise EVideoDecoder.Create('Video drain made no progress');
  Check(Status); Pull(Sink);
end;
procedure TNativeFFmpegDecoder.Reset;
begin if FHandle <> nil then FClose(FHandle); FHandle := nil; FLastSink := nil;FBackendKind:=vdbUnknown; end;
function TNativeFFmpegDecoder.IsConfigured: Boolean;
begin Result := FHandle <> nil; end;
end.
