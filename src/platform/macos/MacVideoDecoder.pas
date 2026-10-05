unit MacVideoDecoder;
{$mode objfpc}{$H+}
{$interfaces com}
interface
uses SysUtils, Dynlibs, LetsAssistVideoDecoderIntf, LetsAssistVideoEncoderIntf;
type
  TMacVideoDecoder = class(TInterfacedObject, IVideoDecoder)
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
    procedure Check(Status: LongInt);
    procedure Pull(const Sink: IDecodedVideoFrameSink);
  public
    class function HardwareH264Encoding(const LibraryPath:string;out Detail:string):Boolean;static;
    class function HardwareHevcEncoding(const LibraryPath:string):Boolean;static;overload;
    class function HardwareHevcEncoding(const LibraryPath:string;out Detail:string):Boolean;static;overload;
    constructor Create(const LibraryPath: string; PreferHardware: Boolean = True);
    destructor Destroy; override;
    function DecoderName: string;
    procedure Configure(const Configuration: TVideoEncoderConfiguration);
    procedure DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
    procedure Drain(const Sink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;

function MacDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;

{ Internal Mac renderer access: the returned pixels are read-only and are
  borrowed while the surface reference remains alive. }
procedure OwnMacDecodedFrame(var Frame:TDecodedVideoFrame);
function TryMacDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;

implementation
type
  TMacVideoLibrary=class(TInterfacedObject)
    Handle:TLibHandle;
    constructor Create(const Path:string);
    destructor Destroy;override;
  end;
constructor TMacVideoLibrary.Create(const Path:string);
begin
  inherited Create;Handle:=LoadLibrary(Path);
  if Handle=NilHandle then raise EVideoDecoder.Create('Cannot load macOS video decoder: '+GetLoadErrorStr);
end;
destructor TMacVideoLibrary.Destroy;
begin if Handle<>NilHandle then UnloadLibrary(Handle);inherited Destroy;end;

type
  IMacPixelBufferSurface=interface
    ['{886BB8E2-2600-49C5-A264-AEA46C1844E8}']
    function PixelBuffer:Pointer;
  end;
  TMacPixelBufferSurface=class(TInterfacedObject,IDecodedVideoFrameSurface,IMacPixelBufferSurface)
  private
    FLease:IInterface;
    FSurface:Pointer;
    FHeight:Cardinal;
    FBuffer:function(Surface:Pointer):Pointer;cdecl;
    FRelease:procedure(Surface:Pointer);cdecl;
    FMaterialize:function(Surface:Pointer;out Pixels:PByte;out Stride:Cardinal):LongInt;cdecl;
  public
    constructor Create(Owner:TMacVideoDecoder;Surface:Pointer;Height:Cardinal);
    destructor Destroy;override;
    function BackendName:string;
    function PixelBuffer:Pointer;
    procedure Materialize(out Pixels:TBytes;out Stride:Cardinal);
  end;
constructor TMacPixelBufferSurface.Create(Owner:TMacVideoDecoder;Surface:Pointer;Height:Cardinal);
begin
 inherited Create;FLease:=Owner.FNativeLibrary;FSurface:=Surface;FHeight:=Height;
 FBuffer:=Owner.FSurfaceBuffer;FRelease:=Owner.FSurfaceRelease;FMaterialize:=Owner.FSurfaceMaterialize;
end;
destructor TMacPixelBufferSurface.Destroy;
begin FRelease(FSurface);FLease:=nil;inherited Destroy;end;
function TMacPixelBufferSurface.BackendName:string;
begin Result:='macOS VideoToolbox CVPixelBuffer';end;
function TMacPixelBufferSurface.PixelBuffer:Pointer;
begin Result:=FBuffer(FSurface);end;
procedure TMacPixelBufferSurface.Materialize(out Pixels:TBytes;out Stride:Cardinal);
var Native:PByte;
begin
 if FMaterialize(FSurface,Native,Stride)<>1 then raise EVideoDecoder.Create('GPU frame materialization failed');
 SetLength(Pixels,SizeInt(Stride)*FHeight);Move(Native^,Pixels[0],Length(Pixels));
end;
function MacDecodedPixelBuffer(const Frame:TDecodedVideoFrame):Pointer;
var Access:IMacPixelBufferSurface;
begin
 Result:=nil;if Supports(Frame.Surface,IMacPixelBufferSurface,Access) then Result:=Access.PixelBuffer;
end;

type
  IMacDecodedFramePixels=interface
    ['{69846CC4-F8D1-446C-9271-76E9A4843DF8}']
    procedure View(out Frame:TDecodedVideoFrame);
  end;
  TMacOwnedDecodedFrame=class(TInterfacedObject,IDecodedVideoFrameSurface,IMacDecodedFramePixels)
  private
    FFrame:TDecodedVideoFrame;
  public
    constructor Create(const Frame:TDecodedVideoFrame);
    destructor Destroy;override;
    function BackendName:string;
    procedure Materialize(out Pixels:TBytes;out Stride:Cardinal);
    procedure View(out Frame:TDecodedVideoFrame);
  end;
constructor TMacOwnedDecodedFrame.Create(const Frame:TDecodedVideoFrame);
begin inherited Create;FFrame:=Frame;end;
destructor TMacOwnedDecodedFrame.Destroy;
begin ClearDecodedVideoFrame(FFrame);inherited Destroy;end;
function TMacOwnedDecodedFrame.BackendName:string;
begin Result:='macOS owned BGRA';end;
procedure TMacOwnedDecodedFrame.Materialize(out Pixels:TBytes;out Stride:Cardinal);
begin Pixels:=Copy(FFrame.Pixels);Stride:=FFrame.Stride;end;
procedure TMacOwnedDecodedFrame.View(out Frame:TDecodedVideoFrame);
begin Frame:=FFrame;end;
procedure OwnMacDecodedFrame(var Frame:TDecodedVideoFrame);
begin
  ValidateDecodedVideoFrame(Frame);
  if Assigned(Frame.Surface) then raise EVideoDecoder.Create('Decoded frame is already owned');
  Frame.Surface:=TMacOwnedDecodedFrame.Create(Frame);
  Frame.Pixels:=nil; { Transfer the single BGRA allocation to the lease. }
end;
function TryMacDecodedFrameView(const Frame:TDecodedVideoFrame;out View:TDecodedVideoFrame):Boolean;
var Pixels:IMacDecodedFramePixels;
begin
  View:=Default(TDecodedVideoFrame);
  Result:=Supports(Frame.Surface,IMacDecodedFramePixels,Pixels);
  if Result then Pixels.View(View);
end;

class function TMacVideoDecoder.HardwareHevcEncoding(const LibraryPath:string):Boolean;
var Detail:string;
begin Result:=HardwareHevcEncoding(LibraryPath,Detail);end;
function ProbeMacCodec(const LibraryPath,SymbolName:string;out Detail:string):Boolean;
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
    end else Detail:='Missing macOS codec probe: '+SymbolName;
  finally UnloadLibrary(Lib);end;
end;
class function TMacVideoDecoder.HardwareHevcEncoding(const LibraryPath:string;out Detail:string):Boolean;
begin Result:=ProbeMacCodec(LibraryPath,'la_ffmpeg_probe_hevc',Detail);end;
class function TMacVideoDecoder.HardwareH264Encoding(const LibraryPath:string;out Detail:string):Boolean;
begin Result:=ProbeMacCodec(LibraryPath,'la_ffmpeg_probe_h264',Detail);end;
constructor TMacVideoDecoder.Create(const LibraryPath: string; PreferHardware: Boolean);
type TAbi = function: Cardinal; cdecl;
var Abi: TAbi; Lib:TMacVideoLibrary;
  function Symbol(const Name: string): Pointer;
  begin
    Result := GetProcedureAddress(FLibrary, Name);
    if Result = nil then raise EVideoDecoder.Create('Missing macOS video symbol: ' + Name);
  end;
begin
  inherited Create;
  FPreferHardware := PreferHardware;
  Lib:=TMacVideoLibrary.Create(LibraryPath);FNativeLibrary:=Lib;FLibrary:=Lib.Handle;
  Pointer(Abi) := Symbol('la_mac_video_abi');
  if Abi() <> 1 then raise EVideoDecoder.Create('Unsupported macOS video ABI');
  Pointer(FOpen) := Symbol('la_mac_video_open'); Pointer(FClose) := Symbol('la_mac_video_close');
  Pointer(FSend) := Symbol('la_mac_video_send'); Pointer(FReceive) := Symbol('la_mac_video_receive');
  Pointer(FDrain) := Symbol('la_mac_video_drain'); Pointer(FError) := Symbol('la_mac_video_error');

  Pointer(FReceiveSurface):=Symbol('la_mac_video_receive_surface');
  Pointer(FSurfaceBuffer):=Symbol('la_mac_video_surface_buffer');
  Pointer(FSurfaceRelease):=Symbol('la_mac_video_surface_release');
  Pointer(FSurfaceMaterialize):=Symbol('la_mac_video_surface_materialize');
  Pointer(FHardware):=Symbol('la_mac_video_decoder_hardware');

end;
destructor TMacVideoDecoder.Destroy;
begin Reset;FNativeLibrary:=nil;FLibrary:=NilHandle;inherited Destroy;end;
function TMacVideoDecoder.DecoderName: string;
begin
  if FPreferHardware then Result := 'FFmpeg / VideoToolbox with software fallback'
  else Result := 'FFmpeg software';
end;
procedure TMacVideoDecoder.Check(Status: LongInt);
begin if Status < 0 then raise EVideoDecoder.Create(string(FError(FHandle))); end;
procedure TMacVideoDecoder.Configure(const Configuration: TVideoEncoderConfiguration);
var Error: array[0..255] of AnsiChar;
begin
  if IsConfigured and Assigned(FLastSink) then Drain(FLastSink);
  Reset; FillChar(Error, SizeOf(Error), 0);
  if FOpen(Ord(Configuration.Codec),Configuration.Width,Configuration.Height,
    Ord(FPreferHardware),FHandle,@Error[0],SizeOf(Error)) <> 0 then
    raise EVideoDecoder.Create(string(PAnsiChar(@Error[0])));
  FCodec := Configuration.Codec;
  FHardwareLogged:=False;
end;
procedure TMacVideoDecoder.Pull(const Sink: IDecodedVideoFrameSink);
var Frame: TDecodedVideoFrame; Pixels: PByte; Pts: Int64; Hardware: Cardinal; Status: LongInt;
   Surface:Pointer;
begin
  try
  repeat
    Frame := Default(TDecodedVideoFrame);

    Surface:=nil;
    Status:=FReceiveSurface(FHandle,Surface,Pixels,Frame.Width,Frame.Height,Frame.Stride,Pts,Hardware);
    Check(Status); if Status = 0 then Exit;

      if not FHardwareLogged then begin
        WriteLn('Video decoder: VideoToolbox surface=',Hardware,'; physical hardware=',FHardware(FHandle),
          ' (-1=not verified, 0=software, 1=hardware)');Flush(Output);FHardwareLogged:=True;
      end;

    if Surface<>nil then begin
      Frame.Surface:=TMacPixelBufferSurface.Create(Self,Surface,Frame.Height);
      Frame.PixelFormat:=vpfBgra32;
      if Pts>=0 then Frame.TimestampMilliseconds:=Pts;
      try ValidateDecodedVideoFrame(Frame);Sink.ConsumeDecodedFrame(Frame);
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

    OwnMacDecodedFrame(Frame);

    try ValidateDecodedVideoFrame(Frame); Sink.ConsumeDecodedFrame(Frame);
    finally ClearDecodedVideoFrame(Frame); end;
  until False;
  except on E: Exception do
    raise EVideoDecoder.Create('Frame receive: ' + E.Message + ' at ' + BackTraceStrFunc(ExceptAddr));
  end;
end;
procedure TMacVideoDecoder.DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
var Status: LongInt;
begin
  if not IsConfigured then raise EVideoDecoder.Create('Video decoder is not configured');
  if (Packet.Codec <> FCodec) or (Length(Packet.Data) = 0) or
    (Length(Packet.Data) > 32*1024*1024) then raise EVideoDecoder.Create('Invalid encoded video packet');
  FLastSink := Sink;
  Status := FSend(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds);
  if Status = 1 then begin Pull(Sink); Status := FSend(FHandle,@Packet.Data[0],Length(Packet.Data),Packet.TimestampMilliseconds); end;
  if Status = 1 then raise EVideoDecoder.Create('Video decoder made no progress');
  Check(Status); Pull(Sink);
end;
procedure TMacVideoDecoder.Drain(const Sink: IDecodedVideoFrameSink);
var Status: LongInt;
begin
  if not IsConfigured then Exit;
  Status := FDrain(FHandle);
  if Status = 1 then begin Pull(Sink); Status := FDrain(FHandle); end;
  if Status = 1 then raise EVideoDecoder.Create('Video drain made no progress');
  Check(Status); Pull(Sink);
end;
procedure TMacVideoDecoder.Reset;
begin if FHandle <> nil then FClose(FHandle); FHandle := nil; FLastSink := nil; end;
function TMacVideoDecoder.IsConfigured: Boolean;
begin Result := FHandle <> nil; end;
end.
