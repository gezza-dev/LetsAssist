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
    constructor Create(const LibraryPath: string; PreferHardware: Boolean = True);
    destructor Destroy; override;
    function DecoderName: string;
    procedure Configure(const Configuration: TVideoEncoderConfiguration);
    procedure DecodePacket(const Packet: TEncodedVideoPacket; const Sink: IDecodedVideoFrameSink);
    procedure Drain(const Sink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
  end;
implementation
constructor TMacVideoDecoder.Create(const LibraryPath: string; PreferHardware: Boolean);
type TAbi = function: Cardinal; cdecl;
var Abi: TAbi;
  function Symbol(const Name: string): Pointer;
  begin
    Result := GetProcedureAddress(FLibrary, Name);
    if Result = nil then raise EVideoDecoder.Create('Missing macOS video symbol: ' + Name);
  end;
begin
  inherited Create;
  FPreferHardware := PreferHardware;
  FLibrary := LoadLibrary(LibraryPath);
  if FLibrary = NilHandle then raise EVideoDecoder.Create('Cannot load macOS video decoder: ' + GetLoadErrorStr);
  Pointer(Abi) := Symbol('la_mac_video_abi');
  if Abi() <> 1 then raise EVideoDecoder.Create('Unsupported macOS video ABI');
  Pointer(FOpen) := Symbol('la_mac_video_open'); Pointer(FClose) := Symbol('la_mac_video_close');
  Pointer(FSend) := Symbol('la_mac_video_send'); Pointer(FReceive) := Symbol('la_mac_video_receive');
  Pointer(FDrain) := Symbol('la_mac_video_drain'); Pointer(FError) := Symbol('la_mac_video_error');
end;
destructor TMacVideoDecoder.Destroy;
begin Reset; if FLibrary <> NilHandle then UnloadLibrary(FLibrary); inherited Destroy; end;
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
end;
procedure TMacVideoDecoder.Pull(const Sink: IDecodedVideoFrameSink);
var Frame: TDecodedVideoFrame; Pixels: PByte; Pts: Int64; Hardware: Cardinal; Status: LongInt;
begin
  try
  repeat
    Frame := Default(TDecodedVideoFrame);
    Status := FReceive(FHandle,Pixels,Frame.Width,Frame.Height,Frame.Stride,Pts,Hardware);
    Check(Status); if Status = 0 then Exit;
    if (Frame.Width > 8192) or (Frame.Height > 8192) or
      (QWord(Frame.Width)*Frame.Height > 33554432) or (Pixels = nil) or
      (Frame.Stride <> Frame.Width*4) then raise EVideoDecoder.Create('Invalid native video frame');
    Frame.PixelFormat := vpfBgra32;
    if Pts >= 0 then Frame.TimestampMilliseconds := Pts;
    SetLength(Frame.Pixels, SizeInt(Frame.Stride)*Frame.Height);
    Move(Pixels^, Frame.Pixels[0], Length(Frame.Pixels));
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
