unit LetsAssistFFmpegH264Encoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses SysUtils, Math, Dynlibs, LetsAssistLog, LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf;

type
  TFFmpegH264Encoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderOutputPump)
  private
    type
      TAbi = function: Cardinal; cdecl;
      TOpen = function(W,H,FN,FD,Rate: Cardinal; out Handle: Pointer;
        Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
      TClose = procedure(Handle: Pointer); cdecl;
      TSend = function(Handle: Pointer; Pixels: PByte; Bytes: QWord;
        Stride: Cardinal; Timestamp: Int64; Key: Cardinal): LongInt; cdecl;
      TReceive = function(Handle: Pointer; out Data: PByte; out Bytes: Cardinal;
        out Timestamp: Int64; out Key: Cardinal): LongInt; cdecl;
      TRate = function(Handle: Pointer; Rate: Cardinal): LongInt; cdecl;
      TDrain = function(Handle: Pointer): LongInt; cdecl;
      TState = function(Handle: Pointer; out Requested, Accepted, Limit: Cardinal): LongInt; cdecl;
      TError = function(Handle: Pointer): PAnsiChar; cdecl;
  private
    FLibrary: TLibHandle;
    FHandle: Pointer;
    FPath: string;
    FLogger: ILogger;
    FLoggedRequested, FLoggedAccepted: Cardinal;

    FConfiguration: TVideoEncoderConfiguration;
    FConfigured, FKeyPending: Boolean;
    FPendingRate: Cardinal;
    FLock: TRTLCriticalSection;
    FOpen: TOpen; FClose: TClose; FSend: TSend; FReceive: TReceive;
    FRate: TRate; FDrain: TDrain; FState: TState; FError: TError;
    procedure LogState;
    procedure EnsureOpen;
    procedure Check(Status: LongInt);
    function ReceivePackets(const Sink: IEncodedVideoPacketSink): LongInt;
  public
    constructor Create(const LibraryPath: string = ''; const Logger: ILogger = nil);
    destructor Destroy; override;
    function EncoderName: string;
    procedure Configure(const Configuration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const Frame: TCaptureFrame; const Sink: IEncodedVideoPacketSink);
    procedure Drain(const Sink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function RequestKeyFrame: Boolean;
    function SetTargetBitrate(BitsPerSecond: Cardinal): Boolean;
    function PumpOutput(const Sink: IEncodedVideoPacketSink): Boolean;
    procedure NativeState(out Requested, Accepted, Limit: Cardinal);
  end;

implementation
{$IFDEF WINDOWS}
uses Windows;
{$ENDIF}

constructor TFFmpegH264Encoder.Create(const LibraryPath: string; const Logger: ILogger);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FLogger := Logger;
  FPath := LibraryPath;
  if FPath = '' then
    FPath := ExtractFilePath(ParamStr(0)) + 'ffmpeg' + DirectorySeparator +
      'letsassist_ffmpeg.dll';
  FPath := ExpandFileName(FPath);
end;

destructor TFFmpegH264Encoder.Destroy;
begin
  Reset;
  if FLibrary <> NilHandle then UnloadLibrary(FLibrary);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TFFmpegH264Encoder.EncoderName: string;
begin
  Result := 'FFmpeg H.264 QSV (experimental, BitrateLimit OFF)';
end;

procedure TFFmpegH264Encoder.Check(Status: LongInt);
begin
  if Status < 0 then
    raise EVideoEncoder.Create('FFmpeg: ' + string(FError(FHandle)));
end;

procedure TFFmpegH264Encoder.EnsureOpen;
var
  Abi: TAbi;
  Error: array[0..511] of AnsiChar;
  Status: LongInt;
  function Symbol(const Name: AnsiString): Pointer;
  begin
    Result := GetProcedureAddress(FLibrary, Name);
    if Result = nil then raise EVideoEncoder.Create('Missing FFmpeg bridge symbol: ' + Name);
  end;
begin
  if not FConfigured then raise EVideoEncoder.Create('FFmpeg encoder is not configured');
  if FHandle <> nil then Exit;
  if FLibrary = NilHandle then
  begin
    {$IFDEF WINDOWS}
    { Resolve private FFmpeg DLLs beside the bridge, never through the current directory. }
    FLibrary := LoadLibraryExW(PWideChar(UnicodeString(FPath)), 0, $00000100 or $00001000);
    {$ELSE}
    raise EVideoEncoder.Create('FFmpeg QSV device selection is not available on this platform yet');
    {$ENDIF}
    if FLibrary = NilHandle then raise EVideoEncoder.Create(
      'Cannot load optional FFmpeg bridge or its dependencies: ' + FPath);
    try
      Pointer(Abi) := Symbol('la_ffmpeg_abi');
      if Abi() <> 1 then raise EVideoEncoder.Create('Unsupported FFmpeg bridge ABI');
      Pointer(FOpen) := Symbol('la_ffmpeg_open');
      Pointer(FClose) := Symbol('la_ffmpeg_close');
      Pointer(FSend) := Symbol('la_ffmpeg_send');
      Pointer(FReceive) := Symbol('la_ffmpeg_receive');
      Pointer(FRate) := Symbol('la_ffmpeg_bitrate');
      Pointer(FDrain) := Symbol('la_ffmpeg_drain');
      Pointer(FState) := Symbol('la_ffmpeg_state');
      Pointer(FError) := Symbol('la_ffmpeg_error');
    except
      UnloadLibrary(FLibrary); FLibrary := NilHandle; raise;
    end;
  end;
  FillChar(Error, SizeOf(Error), 0);
  Status := FOpen(FConfiguration.Width, FConfiguration.Height,
    FConfiguration.FramesPerSecondNumerator, FConfiguration.FramesPerSecondDenominator,
    FConfiguration.TargetBitrateBitsPerSecond, FHandle, @Error[0], SizeOf(Error));
  if Status <> 0 then raise EVideoEncoder.Create('FFmpeg open: ' + string(PAnsiChar(@Error[0])));
end;

procedure TFFmpegH264Encoder.Configure(const Configuration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(Configuration);
  Reset;
  FConfiguration := Configuration;
  EnterCriticalSection(FLock);
  try FConfigured := True; FKeyPending := True;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.ReceivePackets(const Sink: IEncodedVideoPacketSink): LongInt;
var Data: PByte; Bytes, Key: Cardinal; Timestamp: Int64;
    Packet: TEncodedVideoPacket; Count: Integer;
begin
  if Sink = nil then raise EVideoEncoder.Create('FFmpeg packet sink is required');
  for Count := 1 to 64 do
  begin
    Result := FReceive(FHandle, Data, Bytes, Timestamp, Key);
    Check(Result);
    if Result <> 0 then Exit;
    if (Bytes = 0) or (Bytes > 16777216) or (Data = nil) or (Timestamp < 0) then
      raise EVideoEncoder.Create('Invalid FFmpeg packet');
    Packet := Default(TEncodedVideoPacket);
    Packet.Codec := vcH264;
    if Key <> 0 then Include(Packet.Flags, vpfKeyFrame);
    Packet.TimestampMilliseconds := Timestamp;
    Packet.DurationMilliseconds := Max(1,
      (QWord(FConfiguration.FramesPerSecondDenominator) * 1000) div
      FConfiguration.FramesPerSecondNumerator);
    SetLength(Packet.Data, Bytes);
    Move(Data^, Packet.Data[0], Bytes);
    Sink.ConsumePacket(Packet);
  end;
  raise EVideoEncoder.Create('FFmpeg output exceeded the bounded packet limit');
end;

procedure TFFmpegH264Encoder.EncodeFrame(const Frame: TCaptureFrame;
  const Sink: IEncodedVideoPacketSink);
var CPU: TCaptureFrame; Rate, Key: Cardinal; Status: LongInt;
begin
  if Sink = nil then raise EVideoEncoder.Create('FFmpeg packet sink is required');
  EnsureOpen;
  CPU := Frame;
  MaterializeCaptureFrame(CPU);
  if (CPU.Width <> FConfiguration.Width) or (CPU.Height <> FConfiguration.Height) or
    (CPU.PixelFormat <> cpfBgra32) or (CPU.Stride < CPU.Width * 4) or
    (QWord(Length(CPU.Pixels)) < QWord(CPU.Stride) * CPU.Height) or
    (CPU.TimestampMilliseconds > QWord(High(Int64))) then
    raise EVideoEncoder.Create('Invalid FFmpeg capture frame');
  EnterCriticalSection(FLock);
  try
    Rate := FPendingRate; FPendingRate := 0;
    Key := Ord(FKeyPending); FKeyPending := False;
  finally LeaveCriticalSection(FLock); end;
  if Rate <> 0 then
  begin
    Check(FRate(FHandle, Rate));
    FConfiguration.TargetBitrateBitsPerSecond := Rate;
  end;
  ReceivePackets(Sink);
  Status := FSend(FHandle, @CPU.Pixels[0], Length(CPU.Pixels), CPU.Stride,
    CPU.TimestampMilliseconds, Key);
  if Status = 1 then
  begin
    ReceivePackets(Sink);
    Status := FSend(FHandle, @CPU.Pixels[0], Length(CPU.Pixels), CPU.Stride,
      CPU.TimestampMilliseconds, Key);
  end;
  Check(Status);
  if Status <> 0 then raise EVideoEncoder.Create('FFmpeg made no input progress');
  LogState;
  ReceivePackets(Sink);
end;

procedure TFFmpegH264Encoder.Drain(const Sink: IEncodedVideoPacketSink);
var Status: LongInt;
begin
  if FHandle = nil then Exit;
  ReceivePackets(Sink);
  Status := FDrain(FHandle);
  if Status = 1 then begin ReceivePackets(Sink); Status := FDrain(FHandle); end;
  Check(Status);
  if Status <> 0 then raise EVideoEncoder.Create('FFmpeg made no drain progress');
  if ReceivePackets(Sink) <> 2 then raise EVideoEncoder.Create('FFmpeg drain did not reach EOF');
end;

procedure TFFmpegH264Encoder.Reset;
begin
  if FHandle <> nil then begin FClose(FHandle); FHandle := nil; end;
  EnterCriticalSection(FLock);
  try FConfigured := False; FKeyPending := False; FPendingRate := 0;
    FLoggedRequested := 0; FLoggedAccepted := 0;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.IsConfigured: Boolean;
begin
  EnterCriticalSection(FLock);
  try Result := FConfigured; finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.RequestKeyFrame: Boolean;
begin
  EnterCriticalSection(FLock);
  try Result := FConfigured; if Result then FKeyPending := True;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.SetTargetBitrate(BitsPerSecond: Cardinal): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FConfigured and (BitsPerSecond >= 50000) and (BitsPerSecond <= 100000000);
    if Result then FPendingRate := BitsPerSecond;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.PumpOutput(const Sink: IEncodedVideoPacketSink): Boolean;
begin
  if FHandle <> nil then ReceivePackets(Sink);
  Result := False;
end;

procedure TFFmpegH264Encoder.LogState;
var Requested, Accepted, Limit: Cardinal;
begin
  Check(FState(FHandle, Requested, Accepted, Limit));
  if (Requested = FLoggedRequested) and (Accepted = FLoggedAccepted) then Exit;
  FLoggedRequested := Requested; FLoggedAccepted := Accepted;
  if FLogger <> nil then
    try
      FLogger.Log(llInfo, Format('FFmpeg H264 QSV: requested_bps=%d accepted_bps=%d BitrateLimit=%d; BGRA CPU input, BRC=250KB',
        [Requested, Accepted, Limit]));
    except
      { Diagnostics must not interrupt video encoding. }
    end;
end;

procedure TFFmpegH264Encoder.NativeState(out Requested, Accepted, Limit: Cardinal);
begin
  EnsureOpen;
  Check(FState(FHandle, Requested, Accepted, Limit));
end;

end.
