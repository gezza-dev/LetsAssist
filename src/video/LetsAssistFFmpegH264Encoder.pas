unit LetsAssistFFmpegH264Encoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses SysUtils, Math, Dynlibs, LetsAssistLog, LetsAssistNv12Preparation, LetsAssistCaptureIntf, LetsAssistVideoEncoderIntf;

type
  TFFmpegInputStatistics = record
    Frames, GpuFrames, CpuFrames, GpuFallbacks, ReadbackBytes: QWord;
    TimestampAdjustments, LastCaptureTimestamp, LastCodecTimestamp: QWord;
    OpenUs, GpuSetupUs, GpuSubmitUs, GpuReadbackUs, CpuMaterializeUs: QWord;
    NativeFrames, BridgePrepareUs, CodecSendUs, CodecReceiveUs: QWord;
  end;
  TFFmpegH264Encoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderOutputPump,
    IVideoEncoderRecoveryState, IVideoEncoderDropStatistics
    {$IFDEF DARWIN}, IVideoEncoderOutputNotification, IVideoEncoderInputCompletion{$ENDIF})
  private
    type
      TNativeStatistics = record
        Callbacks, Dropped, NullSamples, CallbackErrors: QWord;
        NodesAllocated, NodesFreed, Pending: QWord;
        RequestedBps, AcceptedBps, LimitBps, RateFailures, LimitSupported: QWord;
      end;
      TDiagnostics = function(Handle: Pointer; out Stats: TNativeStatistics;
        Size: Cardinal): LongInt; cdecl;
      {$IFDEF DARWIN}
      TNativeTiming = record
        Submissions, SubmitUs, SubmitMaxUs, Callbacks, CallbackUs, CallbackMaxUs: QWord;
      end;
      TTiming = function(Handle: Pointer; out Timing: TNativeTiming;
        Size: Cardinal): LongInt; cdecl;
      TLiveOutputStatistics = record
        LowLatencyRequested, LowLatencyCreated: QWord;
        IdleCompletions, IdleUs, IdleMaxUs, IdleErrors, IdleCompletedPictures: QWord;
      end;
      TLiveOutput = function(Handle: Pointer; out Stats: TLiveOutputStatistics;
        Size: Cardinal): LongInt; cdecl;
      TOutputTrace = record
        Sequence, SubmittedUs, ReadyUs, ExtractedUs, ReceivedUs: QWord;
        Pts: Int64;
      end;
      TNotify = function(Handle: Pointer; Callback: TVideoOutputReady;
        Context: Pointer): LongInt; cdecl;
      TTrace = function(Handle: Pointer; out Trace: TOutputTrace;
        Size: Cardinal): LongInt; cdecl;
      TClock = function: QWord; cdecl;
      {$ENDIF}
      TAbi = function: Cardinal; cdecl;
      TOpenHardware = function(Backend, Codec: Cardinal; Device: Pointer; W,H,FN,FD,Rate: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
      TOpenCodec = function(Codec: Cardinal; Device: Pointer; W,H,FN,FD,Rate: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
      TOpen = function(W,H,FN,FD,Rate: Cardinal; out Handle: Pointer;
        Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
      TOpenGpu = function(Device: Pointer; W,H,FN,FD,Rate: Cardinal; out Handle: Pointer; Error: PAnsiChar; Capacity: Cardinal): LongInt; cdecl;
      TSendGpu = function(Handle, Texture: Pointer; Timestamp: Int64; Key: Cardinal): LongInt; cdecl;
      TClose = procedure(Handle: Pointer); cdecl;
      TSend = function(Handle: Pointer; Pixels: PByte; Bytes: QWord;
        Stride: Cardinal; Timestamp: Int64; Key: Cardinal): LongInt; cdecl;
      TReceive = function(Handle: Pointer; out Data: PByte; out Bytes: Cardinal;
        out Timestamp: Int64; out Key: Cardinal): LongInt; cdecl;
      TRate = function(Handle: Pointer; Rate: Cardinal): LongInt; cdecl;
      TDrain = function(Handle: Pointer): LongInt; cdecl;
      TState = function(Handle: Pointer; out Requested, Accepted, Limit: Cardinal): LongInt; cdecl;
      TMetrics = function(Handle: Pointer; out Frames, PrepUs, SendUs, ReceiveUs: QWord): LongInt; cdecl;
      TError = function(Handle: Pointer): PAnsiChar; cdecl;
  private
    {$IFDEF DARWIN}
    FOpenSoftwareCodec: TOpenCodec;
    FNativeTiming: TTiming;
    FCompleteIdle: TDrain;
    FLiveOutput: TLiveOutput;
    FReceiveReady: TReceive;
    FNotify: TNotify;
    FTrace: TTrace;
    FClock: TClock;
    FReadyCallback: TVideoOutputReady;
    FReadyContext: Pointer;
    {$ENDIF}
    FLibrary: TLibHandle;
    FHandle: Pointer;
    FPath: string;
    FLogger: ILogger;
    FLoggedRequested, FLoggedAccepted: Cardinal;

    FConfiguration: TVideoEncoderConfiguration;
    FConfigured, FKeyPending: Boolean;
    FPendingRate: Cardinal;
    FRateRejected: Boolean;
    FAppliedBitrate: Cardinal;
    FDiagnostics: TDiagnostics;
    FPreparation: INv12Preparation;
    FGpuDisabled: Boolean;
    FLastPerformanceLog: QWord;
    FInputStatistics: TFFmpegInputStatistics;
    FSendNv12: TSend;
    FMetrics: TMetrics;
    FLock: TRTLCriticalSection;
    FDirectGpu: Boolean;
    FSoftware: Boolean;
    FOpenSoftware: TOpen;
    FCodec: TVideoCodec;
    FOpenCodec: TOpenCodec;
    FLastCodecTimestamp: Int64;
    FOpenGpu: TOpenGpu; FSendGpu: TSendGpu;
    FOpen: TOpen; FClose: TClose; FSend: TSend; FReceive: TReceive;
    FRate: TRate; FDrain: TDrain; FState: TState; FError: TError;
    FLowPower: TDrain;
    FOpenHardware: TOpenHardware;
    FNativeName: TError;
    {$IFDEF DARWIN}procedure RecoverSoftware(const Detail: string);{$ENDIF}
    procedure LogPerformance(Final: Boolean);
    procedure LogState;
    procedure EnsureOpen(Device: Pointer = nil);
    procedure Check(Status: LongInt);
    function ReceivePackets(const Sink: IEncodedVideoPacketSink;
      ReadyOnly: Boolean = False): LongInt;
  public
    constructor Create(const LibraryPath: string = ''; const Logger: ILogger = nil; DirectGpu: Boolean = False; Codec: TVideoCodec = vcH264; Software: Boolean = False);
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
    function NeedsReconfiguration: Boolean;
    function QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
    {$IFDEF DARWIN}
    function SetOutputNotification(Callback: TVideoOutputReady;
      Context: Pointer): Boolean;
    procedure PumpReadyOutput(const Sink: IEncodedVideoPacketSink);
    function QueryCompletedInput(out TimestampMilliseconds: QWord): Boolean;
    {$ENDIF}
    function NativeDroppedFrames: QWord;
    procedure NativeState(out Requested, Accepted, Limit: Cardinal);
    function InputStatistics: TFFmpegInputStatistics; { Owner thread only. }
  end;

implementation
{$IFDEF DARWIN}
uses MacCaptureSurface;
type EMacEncoderBackend = class(EVideoEncoder);
{$ENDIF}
{$IFDEF WINDOWS}
uses Windows, WindowsD3D11Nv12Preparation;
{$ENDIF}

function PreparationTimeUs: QWord;
begin
  {$IFDEF WINDOWS}
  Result := VideoPreparationMicroseconds;
  {$ELSE}
  Result := GetTickCount64 * 1000;
  {$ENDIF}
end;

constructor TFFmpegH264Encoder.Create(const LibraryPath: string; const Logger: ILogger; DirectGpu: Boolean; Codec: TVideoCodec; Software: Boolean);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FLogger := Logger; FDirectGpu := DirectGpu;
  {$IFDEF DARWIN}
  FDirectGpu:=not Software;
  {$ENDIF}
  {$IFNDEF DARWIN}
  if Software and ((Codec<>vcH264) or DirectGpu) then
    raise EVideoEncoder.Create('x264 requires H.264 memory input');
  {$ENDIF}
  FSoftware:=Software;FCodec:=Codec;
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
  Result := 'FFmpeg H.264 automatic hardware';
  if FSoftware then Result:='FFmpeg H.264 x264 software (veryfast, zerolatency, CBR VBV)';
  if FCodec=vcHevc then Result:='FFmpeg H.265 automatic hardware (Main 8-bit)';
  {$IFDEF DARWIN}
  if FSoftware then begin
    if FCodec=vcHevc then Result:='FFmpeg libx265 software'
    else Result:='FFmpeg libx264 software';
    Result:=Result+' (ultrafast, zerolatency)';
  end;
  {$ENDIF}
  if (FHandle<>nil) and Assigned(FNativeName) then Result:='FFmpeg '+string(FNativeName(FHandle));
  if FDirectGpu then Result:=Result+' GPU surface input' else Result:=Result+' CPU-memory input';
end;

procedure TFFmpegH264Encoder.Check(Status: LongInt);
begin
  if Status < 0 then
    {$IFDEF DARWIN}raise EMacEncoderBackend.Create('FFmpeg: ' + string(FError(FHandle)));
    {$ELSE}raise EVideoEncoder.Create('FFmpeg: ' + string(FError(FHandle)));{$ENDIF}
end;

procedure TFFmpegH264Encoder.EnsureOpen(Device: Pointer);
var
  Abi: TAbi;
  Error: array[0..511] of AnsiChar;
  Status: LongInt;
  Started: QWord;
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
    FLibrary := LoadLibrary(FPath);
    {$ENDIF}
    if FLibrary = NilHandle then raise EVideoEncoder.Create(
      'Cannot load optional FFmpeg bridge or its dependencies: ' + FPath);
    try
      Pointer(Abi) := Symbol('la_ffmpeg_abi');
      if Abi() <> 3 then raise EVideoEncoder.Create('Unsupported FFmpeg bridge ABI');
      Pointer(FOpen) := Symbol('la_ffmpeg_open');
      Pointer(FOpenHardware) := GetProcedureAddress(FLibrary,'la_ffmpeg_open_hardware');
      Pointer(FNativeName) := GetProcedureAddress(FLibrary,'la_ffmpeg_encoder_name');
      {$IFDEF DARWIN}
      Pointer(FOpenSoftwareCodec):=Symbol('la_ffmpeg_open_software_codec');
      {$ELSE}
      if FSoftware then Pointer(FOpenSoftware):=Symbol('la_ffmpeg_open_x264');
      {$ENDIF}
      Pointer(FOpenCodec) := Symbol('la_ffmpeg_open_codec');
      {$IFDEF DARWIN}
      if FDirectGpu then begin
        Pointer(FOpenCodec):=Symbol('la_ffmpeg_open_cvpixelbuffer');
        Pointer(FSendGpu):=Symbol('la_ffmpeg_send_cvpixelbuffer');
      end;
      {$ENDIF}
      {$IFDEF WINDOWS}
      Pointer(FOpenGpu) := Symbol('la_ffmpeg_open_d3d11');
      Pointer(FSendGpu) := Symbol('la_ffmpeg_send_d3d11');
      {$ENDIF}
      Pointer(FClose) := Symbol('la_ffmpeg_close');
      Pointer(FSend) := Symbol('la_ffmpeg_send');
      Pointer(FSendNv12) := Symbol('la_ffmpeg_send_nv12');
      Pointer(FMetrics) := Symbol('la_ffmpeg_metrics');
      Pointer(FDiagnostics) := GetProcedureAddress(FLibrary, 'la_ffmpeg_encoder_diagnostics');
      Pointer(FReceive) := Symbol('la_ffmpeg_receive');
      {$IFDEF DARWIN}
      Pointer(FReceiveReady) := Symbol('la_ffmpeg_receive_ready');
      Pointer(FNotify) := Symbol('la_ffmpeg_output_notify');
      Pointer(FTrace) := Symbol('la_ffmpeg_output_trace');
      Pointer(FClock) := Symbol('la_ffmpeg_clock_us');
      Pointer(FNativeTiming) := GetProcedureAddress(FLibrary, 'la_ffmpeg_native_timing');
      Pointer(FCompleteIdle) := Symbol('la_ffmpeg_complete_idle');
      Pointer(FLiveOutput) := Symbol('la_ffmpeg_live_output');
      {$ENDIF}
      Pointer(FRate) := Symbol('la_ffmpeg_bitrate');
      Pointer(FDrain) := Symbol('la_ffmpeg_drain');
      Pointer(FLowPower) := GetProcedureAddress(FLibrary, 'la_ffmpeg_low_power');
      Pointer(FState) := Symbol('la_ffmpeg_state');
      Pointer(FError) := Symbol('la_ffmpeg_error');
    except
      UnloadLibrary(FLibrary); FLibrary := NilHandle; raise;
    end;
  end;
  FillChar(Error, SizeOf(Error), 0);
  Started := PreparationTimeUs;
  {$IFDEF DARWIN}
  if FSoftware then
    Status:=FOpenSoftwareCodec(Ord(FCodec),nil,FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  else
  {$ENDIF}
  if FSoftware then
    Status:=FOpenSoftware(FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  {$IFDEF DARWIN}
  else if FDirectGpu then
    Status:=FOpenCodec(Ord(FCodec),Device,FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  {$ENDIF}
  else if Assigned(FOpenHardware) then
    Status:=FOpenHardware(0,Ord(FCodec),Device,FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  else if FCodec=vcHevc then
    Status:=FOpenCodec(Ord(FCodec),Device,FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  else if FDirectGpu then
    Status := FOpenGpu(Device,FConfiguration.Width,FConfiguration.Height,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      FConfiguration.TargetBitrateBitsPerSecond,FHandle,@Error[0],SizeOf(Error))
  else
  Status := FOpen(FConfiguration.Width, FConfiguration.Height,
    FConfiguration.FramesPerSecondNumerator, FConfiguration.FramesPerSecondDenominator,
    FConfiguration.TargetBitrateBitsPerSecond, FHandle, @Error[0], SizeOf(Error));
  FInputStatistics.OpenUs := PreparationTimeUs - Started;
  if Status <> 0 then
    {$IFDEF DARWIN}raise EMacEncoderBackend.Create('FFmpeg open: ' + string(PAnsiChar(@Error[0])));
    {$ELSE}raise EVideoEncoder.Create('FFmpeg open: ' + string(PAnsiChar(@Error[0])));{$ENDIF}
  {$IFDEF DARWIN}
  Check(FNotify(FHandle, FReadyCallback, FReadyContext));
  {$ENDIF}
  if FLogger<>nil then FLogger.Log(llInfo,'Video encoder active: '+EncoderName);
end;

{$IFDEF DARWIN}
procedure TFFmpegH264Encoder.RecoverSoftware(const Detail: string);
begin
  { Owner thread only. Do not drain the failed backend into the current stream.
    The shared recovery state orders configuration + headers + IDR before
    packets from the replacement encoder. Software errors remain fatal. }
  if FSoftware then raise EVideoEncoder.Create(Detail);
  if FLogger<>nil then
    try FLogger.Log(llWarning,
      'Video encoder hardware failed; reopening same codec in software: '+Detail);except end;
  if FHandle<>nil then begin FClose(FHandle);FHandle:=nil;end;
  FSoftware:=True;FDirectGpu:=False;
  EnterCriticalSection(FLock);
  try FRateRejected:=True; finally LeaveCriticalSection(FLock);end;
end;
{$ENDIF}

procedure TFFmpegH264Encoder.Configure(const Configuration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(Configuration);
  if Configuration.Codec<>FCodec then raise EVideoEncoder.Create('FFmpeg encoder codec does not match configuration');
  Reset;
  FConfiguration := Configuration;
  EnterCriticalSection(FLock);
  try FConfigured := True; FKeyPending := True;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.ReceivePackets(const Sink: IEncodedVideoPacketSink;
  ReadyOnly: Boolean): LongInt;
var Data: PByte; Bytes, Key: Cardinal; Timestamp: Int64;
    Packet: TEncodedVideoPacket; Count: Integer;
    {$IFDEF DARWIN}
    Trace: TOutputTrace; SinkStart, SinkEnd: QWord; Traced: Boolean;
    {$ENDIF}
begin
  if Sink = nil then raise EVideoEncoder.Create('FFmpeg packet sink is required');
  for Count := 1 to 64 do
  begin
    {$IFDEF DARWIN}
    if ReadyOnly then
      Result := FReceiveReady(FHandle, Data, Bytes, Timestamp, Key)
    else
    {$ENDIF}
      Result := FReceive(FHandle, Data, Bytes, Timestamp, Key);
    Check(Result);
    if Result <> 0 then Exit;
    if (Bytes = 0) or (Bytes > 16777216) or (Data = nil) or (Timestamp < 0) then
      raise EVideoEncoder.Create('Invalid FFmpeg packet');
    Packet := Default(TEncodedVideoPacket);
    Packet.Codec := FCodec;
    if Key <> 0 then Include(Packet.Flags, vpfKeyFrame);
    Packet.TimestampMilliseconds := Timestamp;
    Packet.DurationMilliseconds := Max(1,
      (QWord(FConfiguration.FramesPerSecondDenominator) * 1000) div
      FConfiguration.FramesPerSecondNumerator);
    SetLength(Packet.Data, Bytes);
    Move(Data^, Packet.Data[0], Bytes);
    {$IFDEF DARWIN}
    Traced := FTrace(FHandle, Trace, SizeOf(Trace)) = 0;
    SinkStart := FClock();
    {$ENDIF}
    Sink.ConsumePacket(Packet);
    {$IFDEF DARWIN}
    SinkEnd := FClock();
    if Traced and (FLogger <> nil) and
      ((Trace.Sequence <= 4) or (Trace.Sequence mod 30 = 0)) then
      FLogger.Log(llInfo, Format('VideoToolbox packet: path=%s seq=%d pts=%d submit_us=%d callback_ready_us=%d extract_us=%d bridge_receive_us=%d sink_start_us=%d sink_return_us=%d; sink return alone does not certify transport enqueue',
        ['callback', Trace.Sequence,
         Timestamp, Trace.SubmittedUs, Trace.ReadyUs, Trace.ExtractedUs,
         Trace.ReceivedUs, SinkStart, SinkEnd]));
    {$ENDIF}
  end;
  raise EVideoEncoder.Create('FFmpeg output exceeded the bounded packet limit');
end;

procedure TFFmpegH264Encoder.EncodeFrame(const Frame: TCaptureFrame;
  const Sink: IEncodedVideoPacketSink);
var CPU: TCaptureFrame; Rate, Key, Stride: Cardinal; Status: LongInt;
    NV12: TBytes; IsNv12: Boolean; Send: TSend; Pixels: PByte; Bytes: QWord;
    Times: TNv12PreparationTimes; Started: QWord; GpuSurface: INv12GpuSurface;
    CodecTimestamp: Int64;
    {$IFDEF DARWIN}MacSurface:IMacCaptureSurface;{$ENDIF}
  function SendInput: LongInt;
  begin
    if FDirectGpu then
    {$IFDEF DARWIN}
      Result:=FSendGpu(FHandle,MacSurface.NativePixelBuffer,CodecTimestamp,Key)
    {$ELSE}
      Result:=FSendGpu(FHandle,GpuSurface.NativeTexture,CodecTimestamp,Key)
    {$ENDIF}
    else Result:=Send(FHandle,Pixels,Bytes,Stride,CodecTimestamp,Key);
  end;
begin
  if Sink = nil then raise EVideoEncoder.Create('FFmpeg packet sink is required');
  if (Frame.Width <> FConfiguration.Width) or (Frame.Height <> FConfiguration.Height) or
    (Frame.PixelFormat <> cpfBgra32) or
    (Frame.TimestampMilliseconds > QWord(High(Int64))) then
    raise EVideoEncoder.Create('Invalid FFmpeg capture frame');
  { Capture/recovery callbacks can share a millisecond or arrive out of order.
    Preserve their capture metadata, but give the codec a monotonic media PTS.
    Commit only on accepted input, so EAGAIN retries reuse exactly the same PTS. }
  CodecTimestamp:=Int64(Frame.TimestampMilliseconds);
  if CodecTimestamp<=FLastCodecTimestamp then begin
    if FLastCodecTimestamp=High(Int64) then
      raise EVideoEncoder.CreateFmt('FFmpeg timestamp range exhausted: capture=%d last_codec=%d',
        [Frame.TimestampMilliseconds,FLastCodecTimestamp]);
    CodecTimestamp:=FLastCodecTimestamp+1;
  end;
  try
  IsNv12 := False;
  if FDirectGpu then
  begin
    {$IFDEF DARWIN}
    if not Supports(Frame.Surface,IMacCaptureSurface,MacSurface) then
      raise EVideoEncoder.Create('Direct macOS input requires a retained capture surface');
    EnsureOpen(MacSurface.NativePixelBuffer);
    {$ELSE}
    {$IFDEF WINDOWS}
    if FPreparation=nil then FPreparation:=TWindowsD3D11Nv12Preparation.Create;
    {$ENDIF}
    if (FPreparation=nil) or not FPreparation.TryPrepareGpu(Frame,
      FConfiguration.FramesPerSecondNumerator,FConfiguration.FramesPerSecondDenominator,
      GpuSurface,Times) then raise EVideoEncoder.Create('Direct GPU input requires a D3D11 capture surface');
    EnsureOpen(GpuSurface.NativeDevice);
    Inc(FInputStatistics.GpuSetupUs,Times.SetupUs);
    Inc(FInputStatistics.GpuSubmitUs,Times.SubmitUs);
    {$ENDIF}
    IsNv12:=True;
  end
  else
  begin
  EnsureOpen;
  if not FGpuDisabled and Assigned(Frame.Surface) then
  begin
    try
      {$IFDEF WINDOWS}
      if FPreparation = nil then FPreparation := TWindowsD3D11Nv12Preparation.Create;
      {$ENDIF}
      if FPreparation <> nil then
        IsNv12 := FPreparation.TryPrepare(Frame,
          FConfiguration.FramesPerSecondNumerator, FConfiguration.FramesPerSecondDenominator,
          NV12, Times);
    except
      on E: Exception do
      begin
        FGpuDisabled := True; FPreparation := nil;
        Inc(FInputStatistics.GpuFallbacks);
        if FLogger <> nil then
          try FLogger.Log(llWarning, 'FFmpeg GPU NV12 preparation failed; using BGRA CPU input until reconfigure: ' + E.Message);
          except end;
      end;
    end;
  end;
  if IsNv12 then
  begin
    Stride := Frame.Width; Pixels := @NV12[0]; Bytes := Length(NV12); Send := FSendNv12;
    Inc(FInputStatistics.GpuSetupUs, Times.SetupUs);
    Inc(FInputStatistics.GpuSubmitUs, Times.SubmitUs);
    Inc(FInputStatistics.GpuReadbackUs, Times.ReadbackUs);
    Inc(FInputStatistics.ReadbackBytes, Bytes);
  end
  else
  begin
    CPU := Frame;
    Started := PreparationTimeUs;
    MaterializeCaptureFrame(CPU);
    Inc(FInputStatistics.CpuMaterializeUs, PreparationTimeUs-Started);
    if (CPU.Stride < CPU.Width*4) or
      (QWord(Length(CPU.Pixels)) < QWord(CPU.Stride)*CPU.Height) then
      raise EVideoEncoder.Create('Invalid FFmpeg BGRA storage');
    if (Length(Frame.Pixels)=0) and Assigned(Frame.Surface) then
      Inc(FInputStatistics.ReadbackBytes,QWord(CPU.Width)*CPU.Height*4);
    Stride := CPU.Stride; Pixels := @CPU.Pixels[0]; Bytes := Length(CPU.Pixels); Send := FSend;
  end;
  end;
  EnterCriticalSection(FLock);
  try
    Rate := FPendingRate; FPendingRate := 0;
    Key := Ord(FKeyPending); FKeyPending := False;
  finally LeaveCriticalSection(FLock); end;
  if NeedsReconfiguration then Exit;
  if Rate <> 0 then
  begin
    Status := FRate(FHandle, Rate);
    if Status = -2 then
    begin
      EnterCriticalSection(FLock);
      try FRateRejected := True; finally LeaveCriticalSection(FLock); end;
      LogState;
      if FLogger <> nil then
        try FLogger.Log(llWarning, 'FFmpeg bitrate rejected; existing pipeline reconfiguration required'); except end;
      Exit; { Do not submit another picture with partly applied properties. }
    end;
    Check(Status);
    FConfiguration.TargetBitrateBitsPerSecond := Rate;
  end;
  ReceivePackets(Sink);
  Status := SendInput;
  if Status = 1 then
  begin
    ReceivePackets(Sink);
    Status := SendInput;
  end;
  Check(Status);
  if Status <> 0 then
    {$IFDEF DARWIN}raise EMacEncoderBackend.Create('FFmpeg made no input progress');
    {$ELSE}raise EVideoEncoder.Create('FFmpeg made no input progress');{$ENDIF}
  FLastCodecTimestamp:=CodecTimestamp;
  FInputStatistics.LastCaptureTimestamp:=Frame.TimestampMilliseconds;
  FInputStatistics.LastCodecTimestamp:=QWord(CodecTimestamp);
  if QWord(CodecTimestamp)<>Frame.TimestampMilliseconds then begin
    Inc(FInputStatistics.TimestampAdjustments);
    if (FLogger<>nil) and ((FInputStatistics.TimestampAdjustments<=8) or
      (FInputStatistics.TimestampAdjustments mod 100=0)) then
      try FLogger.Log(llInfo,Format('FFmpeg timestamp adjusted: capture=%d codec=%d delta=%d ms, count=%d, direct GPU %s',
        [Frame.TimestampMilliseconds,CodecTimestamp,QWord(CodecTimestamp)-Frame.TimestampMilliseconds,
         FInputStatistics.TimestampAdjustments,BoolToStr(FDirectGpu,True)]));except end;
  end;
  Inc(FInputStatistics.Frames);
  if IsNv12 then Inc(FInputStatistics.GpuFrames) else Inc(FInputStatistics.CpuFrames);
  LogState;
  ReceivePackets(Sink);
  LogPerformance(False);
  except
    {$IFDEF DARWIN}
    on E: EMacEncoderBackend do RecoverSoftware(E.Message);
    {$ENDIF}
    on E: Exception do begin
      if FDirectGpu and (FLogger<>nil) then
        try FLogger.Log(llWarning,'FFmpeg direct GPU input failed; compatibility fallback required: '+E.Message);except end;
      raise;
    end;
  end;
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
  if FHandle <> nil then
  begin
    try LogPerformance(True); except end;
    FClose(FHandle); FHandle := nil;
  end;
  FLastCodecTimestamp:=-1;
  FPreparation := nil; FGpuDisabled := False; FLastPerformanceLog := 0;
  FInputStatistics := Default(TFFmpegInputStatistics);
  EnterCriticalSection(FLock);
  try FConfigured := False; FKeyPending := False; FPendingRate := 0; FRateRejected := False; FAppliedBitrate := 0;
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
    Result := FConfigured and not FRateRejected and (BitsPerSecond >= 50000) and (BitsPerSecond <= 100000000);
    if Result then FPendingRate := BitsPerSecond;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.PumpOutput(const Sink: IEncodedVideoPacketSink): Boolean;
{$IFDEF DARWIN}var Completed: LongInt; Live: TLiveOutputStatistics;{$ENDIF}
begin
  {$IFDEF DARWIN}try{$ENDIF}
  if (FHandle <> nil) and not NeedsReconfiguration then
  begin
    ReceivePackets(Sink);
    {$IFDEF DARWIN}
    Completed := FCompleteIdle(FHandle);
    Check(Completed);
    if Completed > 0 then
    begin
      ReceivePackets(Sink, True);
      if (FLogger <> nil) and (FLiveOutput(FHandle, Live, SizeOf(Live)) = 0) then
        try FLogger.Log(llInfo, Format('HEVC idle output completed: calls=%d pictures=%d average/max=%d/%d us errors=%d; live stream, no EOS',
          [Live.IdleCompletions,Live.IdleCompletedPictures,
           Live.IdleUs div Max(QWord(1),Live.IdleCompletions),Live.IdleMaxUs,Live.IdleErrors]));except end;
    end;
    {$ENDIF}
  end;
  {$IFDEF DARWIN}
  LogPerformance(False);
  except on E:EMacEncoderBackend do RecoverSoftware(E.Message);end;
  {$ENDIF}
  Result := False;
end;

{$IFDEF DARWIN}
function TFFmpegH264Encoder.QueryCompletedInput(out TimestampMilliseconds: QWord): Boolean;
var Timing: TNativeTiming; Stats: TNativeStatistics;
begin
  TimestampMilliseconds := 0;
  Result := FHandle<>nil;
  if not Result then Exit;
  if FSoftware then begin
    TimestampMilliseconds:=FInputStatistics.LastCaptureTimestamp;Exit;
  end;
  Check(FNativeTiming(FHandle, Timing, SizeOf(Timing)));
  Check(FDiagnostics(FHandle, Stats, SizeOf(Stats)));
  { Output has already been drained on this owner thread. A dropped/null
    callback also completes input; it must not wait for an impossible packet. }
  if (Timing.Submissions > 0) and (Timing.Callbacks >= Timing.Submissions) and
    (Stats.Pending = 0) and (Stats.CallbackErrors = 0) then
    TimestampMilliseconds := FInputStatistics.LastCaptureTimestamp;
end;

function TFFmpegH264Encoder.SetOutputNotification(Callback: TVideoOutputReady;
  Context: Pointer): Boolean;
begin
  FReadyCallback := Callback;
  FReadyContext := Context;
  Result := True;
  if FHandle <> nil then Check(FNotify(FHandle, Callback, Context));
end;
procedure TFFmpegH264Encoder.PumpReadyOutput(const Sink: IEncodedVideoPacketSink);
begin
  try
    if (FHandle <> nil) and not NeedsReconfiguration then ReceivePackets(Sink, True);
    LogPerformance(False);
  except on E:EMacEncoderBackend do RecoverSoftware(E.Message);end;
end;
{$ENDIF}

function TFFmpegH264Encoder.NeedsReconfiguration: Boolean;
begin
  EnterCriticalSection(FLock);
  try Result := FRateRejected; finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.QueryAppliedBitrate(out BitsPerSecond: Cardinal): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := True; { The native state may remain 0 until driver confirmation. }
    BitsPerSecond := FAppliedBitrate;
  finally LeaveCriticalSection(FLock); end;
end;

function TFFmpegH264Encoder.NativeDroppedFrames: QWord;
var Stats: TNativeStatistics;
begin
  Result := 0;
  if (FHandle <> nil) and Assigned(FDiagnostics) then
  begin
    Check(FDiagnostics(FHandle, Stats, SizeOf(Stats)));
    Result := Stats.Dropped;
  end;
end;

procedure TFFmpegH264Encoder.LogState;
var Requested, Accepted, Limit: Cardinal; Mode: LongInt;
begin
  Check(FState(FHandle, Requested, Accepted, Limit));
  EnterCriticalSection(FLock);
  try FAppliedBitrate := Accepted; finally LeaveCriticalSection(FLock); end;
  if (Requested = FLoggedRequested) and (Accepted = FLoggedAccepted) then Exit;
  FLoggedRequested := Requested; FLoggedAccepted := Accepted;
  if FLogger <> nil then
    try
      if Assigned(FNativeName) and (Pos('_videotoolbox', string(FNativeName(FHandle))) > 0) then
        FLogger.Log(llInfo, Format('FFmpeg VideoToolbox: requested_bps=%d accepted_bps=%d limit_bps=%d (0 unconfirmed/unsupported)',
          [Requested, Accepted, Limit]))
      {$IFDEF DARWIN}
      else if FSoftware then
        FLogger.Log(llInfo,Format('FFmpeg %s software: requested_bps=%d accepted_bps=%d; low delay, reopen on rate change',
          [string(FNativeName(FHandle)),Requested,Accepted]))
      {$ELSE}
      else if FSoftware then
        FLogger.Log(llInfo,Format('FFmpeg x264 software: requested_bps=%d accepted_bps=%d; CBR VBV=250KB; B-frames/lookahead=0/0', [Requested,Accepted]))
      {$ENDIF}
      else if Assigned(FNativeName) and
        ((Pos('_amf',string(FNativeName(FHandle)))>0) or (Pos('_nvenc',string(FNativeName(FHandle)))>0)) then
        FLogger.Log(llInfo,Format('FFmpeg %s: requested_bps=%d accepted_bps=%d (0 pending driver confirmation); CBR, B-frames/lookahead=0/0',
          [string(FNativeName(FHandle)),Requested,Accepted]))
      else if FCodec=vcHevc then begin
        Mode:=-1;if Assigned(FLowPower) then Mode:=FLowPower(FHandle);
        FLogger.Log(llInfo,Format('FFmpeg H265 QSV: requested_bps=%d accepted_bps=%d; BRC=250KB; low_power=auto, runtime VDENC=%d (-1 unknown, 0 off, 1 on)', [Requested,Accepted,Mode]));
      end
      else FLogger.Log(llInfo, Format('FFmpeg H264 QSV: requested_bps=%d accepted_bps=%d BitrateLimit=%d; BRC=250KB',
        [Requested, Accepted, Limit]));
    except
      { Diagnostics must not interrupt video encoding. }
    end;
end;

function TFFmpegH264Encoder.InputStatistics: TFFmpegInputStatistics;
begin
  if FHandle <> nil then
    Check(FMetrics(FHandle,FInputStatistics.NativeFrames,FInputStatistics.BridgePrepareUs,
      FInputStatistics.CodecSendUs,FInputStatistics.CodecReceiveUs));
  Result := FInputStatistics;
end;

procedure TFFmpegH264Encoder.LogPerformance(Final: Boolean);
var S: TFFmpegInputStatistics; N, G, C: QWord;
    {$IFDEF DARWIN}Native: TNativeStatistics; Timing: TNativeTiming; Live: TLiveOutputStatistics;{$ENDIF}
begin
  if (FHandle=nil) or (FInputStatistics.Frames=0) then Exit;
  if not Final and (FLastPerformanceLog<>0) and
    (GetTickCount64-FLastPerformanceLog<5000) then Exit;
  FLastPerformanceLog := GetTickCount64;
  S := InputStatistics;
  N := Max(QWord(1),S.Frames); G := Max(QWord(1),S.GpuFrames); C := Max(QWord(1),S.CpuFrames);
  if FLogger<>nil then
    try
      FLogger.Log(llInfo,Format('FFmpeg input cumulative: direct GPU %s, frames %d, GPU NV12/CPU BGRA %d/%d, GPU fallbacks %d, readback %d bytes; open %d us; average GPU setup/submit/readback %d/%d/%d us, CPU materialize %d us, bridge prepare/codec send/receive %d/%d/%d us; final %s; timestamp adjustments %d, last capture/codec %d/%d',
        [BoolToStr(FDirectGpu,True),S.Frames,S.GpuFrames,S.CpuFrames,S.GpuFallbacks,S.ReadbackBytes,S.OpenUs,
         S.GpuSetupUs div G,S.GpuSubmitUs div G,S.GpuReadbackUs div G,S.CpuMaterializeUs div C,
         S.BridgePrepareUs div N,S.CodecSendUs div N,S.CodecReceiveUs div N,BoolToStr(Final,True),S.TimestampAdjustments,S.LastCaptureTimestamp,S.LastCodecTimestamp]));
      {$IFDEF DARWIN}
      if not FSoftware and Assigned(FDiagnostics) and (FDiagnostics(FHandle, Native, SizeOf(Native)) = 0) then
        FLogger.Log(llInfo, Format('VideoToolbox counters cumulative: callbacks=%d dropped=%d null=%d errors=%d pending=%d nodes allocated/freed=%d/%d requested/accepted/limit=%d/%d/%d rate failures=%d; final %s; pending includes completed output not yet extracted, not a capture-pool occupancy',
          [Native.Callbacks,Native.Dropped,Native.NullSamples,Native.CallbackErrors,
           Native.Pending,Native.NodesAllocated,Native.NodesFreed,Native.RequestedBps,
           Native.AcceptedBps,Native.LimitBps,Native.RateFailures,BoolToStr(Final,True)]));
      if not FSoftware and Assigned(FNativeTiming) and (FNativeTiming(FHandle, Timing, SizeOf(Timing)) = 0) then
        FLogger.Log(llInfo, Format('VideoToolbox timing cumulative: submissions=%d submit average/max=%d/%d us callbacks=%d submit-to-callback average/max=%d/%d us; final %s; callback latency includes native queuing, not pure hardware cost',
          [Timing.Submissions,Timing.SubmitUs div Max(QWord(1),Timing.Submissions),
           Timing.SubmitMaxUs,Timing.Callbacks,Timing.CallbackUs div Max(QWord(1),Timing.Callbacks),
           Timing.CallbackMaxUs,BoolToStr(Final,True)]));
      if not FSoftware and Assigned(FLiveOutput) and (FLiveOutput(FHandle, Live, SizeOf(Live)) = 0) then
        FLogger.Log(llInfo, Format('VideoToolbox live output: low-latency selection requested/created=%d/%d (creation acceptance, not measured latency); idle completions/pictures=%d/%d average/max=%d/%d us errors=%d; final %s',
          [Live.LowLatencyRequested,Live.LowLatencyCreated,Live.IdleCompletions,
           Live.IdleCompletedPictures,Live.IdleUs div Max(QWord(1),Live.IdleCompletions),
           Live.IdleMaxUs,Live.IdleErrors,BoolToStr(Final,True)]));
      {$ENDIF}
    except end;
end;

procedure TFFmpegH264Encoder.NativeState(out Requested, Accepted, Limit: Cardinal);
begin
  EnsureOpen;
  Check(FState(FHandle, Requested, Accepted, Limit));
end;

end.
