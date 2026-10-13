unit LetsAssistFallbackVideoEncoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf;

type
  TFallbackVideoEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderOutputPump, IVideoEncoderRecoveryState, IVideoEncoderCodecState,
    IVideoEncoderOutputNotification, IVideoEncoderInputCompletion, IVideoEncoderDropStatistics, IVideoEncoderFallbackControl)
  private
    FActive: IVideoEncoder;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FFallback: IVideoEncoder;
    FFallbackRequestPending: Boolean;
    FFallbackRequestReason: string;
    FFallbackReason: string;
    FLock: TRTLCriticalSection;
    FMaximumPrimaryEncodeDurationMilliseconds: QWord;
    FPrimary: IVideoEncoder;
    FSlowPrimaryFrameLimit: Cardinal;
    FSlowPrimarySampleCount: Cardinal;
    FSlowPrimarySampleIndex: Cardinal;
    FSlowPrimarySamples: array of Boolean;
    FSlowPrimarySamplesInWindow: Cardinal;
    FSlowPrimaryWindowSize: Cardinal;
    FUsingFallback: Boolean;
    FFallbackToH264,FAllowCodecChange,FStickyFallback,FRecoveryPending:Boolean;
    function ActiveEncoder:IVideoEncoder;
    procedure ApplyRequestedFallback;
    procedure RecordPrimaryEncodeDuration(ADurationMilliseconds: QWord);
    procedure ResetSlowPrimaryWindow;
    procedure SwitchToFallback(const AReason: string);
  public
    constructor Create(const APrimary, AFallback: IVideoEncoder;
      AMaximumPrimaryEncodeDurationMilliseconds: QWord = 750;
      ASlowPrimaryFrameLimit: Cardinal = 3;
      ASlowPrimaryWindowSize: Cardinal = 5;
      FallbackToH264:Boolean=False;AllowCodecChange:Boolean=True);
    destructor Destroy; override;
    function EncoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure EncodeFrame(const AFrame: TCaptureFrame;
      const APacketSink: IEncodedVideoPacketSink);
    procedure Drain(const APacketSink: IEncodedVideoPacketSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function RequestKeyFrame: Boolean;
    function SetTargetBitrate(ABitsPerSecond: Cardinal): Boolean;
    function RequestFallback(const AReason: string): Boolean;
    function PumpOutput(const APacketSink: IEncodedVideoPacketSink): Boolean;
    function NeedsReconfiguration:Boolean;
    function QueryAppliedBitrate(out BitsPerSecond:Cardinal):Boolean;
    function QueryActiveCodec(out Codec:TVideoCodec):Boolean;
    function SetOutputNotification(Callback:TVideoOutputReady;Context:Pointer):Boolean;
    procedure PumpReadyOutput(const Sink:IEncodedVideoPacketSink);
    function QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
    function NativeDroppedFrames:QWord;
    property UsingFallback: Boolean read FUsingFallback;
  end;

{ Shared policy: HEVC hardware -> H.264 hardware -> H.264/x264 software.
  Missing hardware stages are skipped; a legacy HEVC stream cannot change codec. }
function BuildCodecFallbackChain(const HevcHardware,H264Hardware,H264Software:IVideoEncoder;
  AllowCodecChange:Boolean;out Guard:TFallbackVideoEncoder):IVideoEncoder;

implementation

uses
  SysUtils;

constructor TFallbackVideoEncoder.Create(const APrimary,
  AFallback: IVideoEncoder; AMaximumPrimaryEncodeDurationMilliseconds: QWord;
  ASlowPrimaryFrameLimit: Cardinal; ASlowPrimaryWindowSize: Cardinal;FallbackToH264,AllowCodecChange:Boolean);
begin
  inherited Create;
  if not Assigned(APrimary) then
    raise EArgumentNilException.Create('Primary video encoder is required');
  if not Assigned(AFallback) then
    raise EArgumentNilException.Create('Fallback video encoder is required');
  FFallbackToH264:=FallbackToH264;FAllowCodecChange:=AllowCodecChange;
  FPrimary := APrimary;
  FFallback := AFallback;
  FActive := FPrimary;
  FMaximumPrimaryEncodeDurationMilliseconds :=
    AMaximumPrimaryEncodeDurationMilliseconds;
  FSlowPrimaryFrameLimit := ASlowPrimaryFrameLimit;
  FSlowPrimaryWindowSize := ASlowPrimaryWindowSize;
  if (FMaximumPrimaryEncodeDurationMilliseconds > 0) and
    (FSlowPrimaryFrameLimit = 0) then
    raise EArgumentOutOfRangeException.Create(
      'Slow primary frame limit must be greater than zero');
  if (FMaximumPrimaryEncodeDurationMilliseconds > 0) and
    ((FSlowPrimaryWindowSize = 0) or
    (FSlowPrimaryFrameLimit > FSlowPrimaryWindowSize)) then
    raise EArgumentOutOfRangeException.Create(
      'Slow primary window must contain the slow-frame limit');
  SetLength(FSlowPrimarySamples, FSlowPrimaryWindowSize);
  InitCriticalSection(FLock);
end;

destructor TFallbackVideoEncoder.Destroy;
begin
  try
    Reset;
  except
    { Destruction must not propagate an encoder cleanup failure. }
  end;
  FActive := nil;
  FFallback := nil;
  FPrimary := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TFallbackVideoEncoder.EncoderName: string;
var
  ActiveFallback: Boolean;
  Reason: string;
begin
  EnterCriticalSection(FLock);
  try
    ActiveFallback := FUsingFallback;
    Reason := FFallbackReason;
  finally
    LeaveCriticalSection(FLock);
  end;
  if ActiveFallback then
  begin
    Result := FFallback.EncoderName + ' (automatic fallback';
    if Reason <> '' then
      Result := Result + ': ' + Reason;
    Result := Result + ')';
  end
  else
    Result := FPrimary.EncoderName + ' with automatic software fallback';
end;

function BuildCodecFallbackChain(const HevcHardware,H264Hardware,H264Software:IVideoEncoder;
  AllowCodecChange:Boolean;out Guard:TFallbackVideoEncoder):IVideoEncoder;
var H264:IVideoEncoder;
begin
  Guard:=nil;
  if H264Software=nil then raise EVideoEncoder.Create('H.264/x264 software encoder is unavailable');
  H264:=H264Software;
  if H264Hardware<>nil then begin
    Guard:=TFallbackVideoEncoder.Create(H264Hardware,H264Software,750,3,5,True,True);
    H264:=Guard;
  end;
  if HevcHardware<>nil then begin
    Guard:=TFallbackVideoEncoder.Create(HevcHardware,H264,750,3,5,True,AllowCodecChange);
    Result:=Guard;
  end else Result:=H264;
end;

function TFallbackVideoEncoder.ActiveEncoder:IVideoEncoder;
begin
  EnterCriticalSection(FLock);
  try if FUsingFallback then Result:=FFallback else Result:=FPrimary;
  finally LeaveCriticalSection(FLock);end;
end;
procedure TFallbackVideoEncoder.Configure(const AConfiguration:TVideoEncoderConfiguration);
var KeepFallback:Boolean;
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  KeepFallback:=FFallbackToH264 and FStickyFallback;
  if FConfigured then Reset;
  FConfiguration:=AConfiguration;ResetSlowPrimaryWindow;
  EnterCriticalSection(FLock);
  try
    FUsingFallback:=KeepFallback;FRecoveryPending:=False;
    FFallbackRequestPending:=False;FFallbackRequestReason:='';
    if not KeepFallback then FFallbackReason:='';
  finally LeaveCriticalSection(FLock);end;
  if KeepFallback then begin
    FConfiguration.Codec:=vcH264;FActive:=FFallback;
    FFallback.Configure(FConfiguration);
  end else begin
    FActive:=FPrimary;
    try FPrimary.Configure(AConfiguration);
    except on E:EVideoEncoder do begin
      if not FFallbackToH264 then raise;
      SwitchToFallback('primary encoder configuration failure: '+E.Message);
      { No packets exist yet: the pipeline queries the actual codec and sends
        H.264 configuration before submitting any input. }
      EnterCriticalSection(FLock);
      try FRecoveryPending:=False;finally LeaveCriticalSection(FLock);end;
    end;end;
  end;
  FConfigured:=True;
end;
procedure TFallbackVideoEncoder.SwitchToFallback(const AReason:string);
var Configuration:TVideoEncoderConfiguration;
begin
  if FUsingFallback then Exit;
  Configuration:=FConfiguration;
  if FFallbackToH264 then begin
    if (Configuration.Codec<>vcH264) and not FAllowCodecChange then
      raise EVideoEncoder.Create('Encoder failed; peer cannot accept H.264 software fallback: '+AReason);
    Configuration.Codec:=vcH264;
  end;
  try FPrimary.Reset;except end;
  FFallback.Configure(Configuration);FActive:=FFallback;ResetSlowPrimaryWindow;
  EnterCriticalSection(FLock);
  try
    FUsingFallback:=True;FStickyFallback:=FFallbackToH264;
    FRecoveryPending:=FFallbackToH264 or (Configuration.Codec<>FConfiguration.Codec);
    FFallbackRequestPending:=False;FFallbackRequestReason:='';FFallbackReason:=AReason;
  finally LeaveCriticalSection(FLock);end;
end;
function TFallbackVideoEncoder.NeedsReconfiguration:Boolean;
var Recovery:IVideoEncoderRecoveryState;
begin
  EnterCriticalSection(FLock);
  try Result:=FRecoveryPending;finally LeaveCriticalSection(FLock);end;
  if not Result then Result:=Supports(ActiveEncoder,IVideoEncoderRecoveryState,Recovery) and Recovery.NeedsReconfiguration;
end;
function TFallbackVideoEncoder.QueryAppliedBitrate(out BitsPerSecond:Cardinal):Boolean;
var Recovery:IVideoEncoderRecoveryState;
begin BitsPerSecond:=0;Result:=Supports(ActiveEncoder,IVideoEncoderRecoveryState,Recovery) and Recovery.QueryAppliedBitrate(BitsPerSecond);end;
function TFallbackVideoEncoder.QueryActiveCodec(out Codec:TVideoCodec):Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result:=FConfigured;Codec:=FConfiguration.Codec;
    if FFallbackToH264 and FUsingFallback then Codec:=vcH264;
  finally LeaveCriticalSection(FLock);end;
end;
function TFallbackVideoEncoder.SetOutputNotification(Callback:TVideoOutputReady;Context:Pointer):Boolean;
var Primary,Fallback:IVideoEncoderOutputNotification;
begin
  Result:=False;
  if Supports(FPrimary,IVideoEncoderOutputNotification,Primary) then Result:=Primary.SetOutputNotification(Callback,Context);
  if Supports(FFallback,IVideoEncoderOutputNotification,Fallback) then Result:=Fallback.SetOutputNotification(Callback,Context) or Result;
end;
procedure TFallbackVideoEncoder.PumpReadyOutput(const Sink:IEncodedVideoPacketSink);
var Notification:IVideoEncoderOutputNotification;
begin
  if FRecoveryPending then Exit;
  if Supports(ActiveEncoder,IVideoEncoderOutputNotification,Notification) then
    try Notification.PumpReadyOutput(Sink);
    except on E:EVideoEncoder do begin
      if FUsingFallback then raise;
      RequestFallback('primary encoder ready-output failure: '+E.Message);
    end;end;
end;
function TFallbackVideoEncoder.QueryCompletedInput(out TimestampMilliseconds:QWord):Boolean;
var Completion:IVideoEncoderInputCompletion;
begin TimestampMilliseconds:=0;Result:=Supports(ActiveEncoder,IVideoEncoderInputCompletion,Completion) and Completion.QueryCompletedInput(TimestampMilliseconds);end;
function TFallbackVideoEncoder.NativeDroppedFrames:QWord;
var Statistics:IVideoEncoderDropStatistics;
begin Result:=0;if Supports(ActiveEncoder,IVideoEncoderDropStatistics,Statistics) then Result:=Statistics.NativeDroppedFrames;end;

procedure TFallbackVideoEncoder.ApplyRequestedFallback;
var
  Reason: string;
begin
  Reason := '';
  EnterCriticalSection(FLock);
  try
    if FFallbackRequestPending and not FUsingFallback then
    begin
      Reason := FFallbackRequestReason;
      FFallbackRequestPending := False;
      FFallbackRequestReason := '';
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Reason <> '' then
    SwitchToFallback(Reason);
end;

function TFallbackVideoEncoder.RequestKeyFrame: Boolean;
var
  Active: IVideoEncoder;
  Control: IVideoEncoderKeyFrameControl;
begin
  EnterCriticalSection(FLock);
  try
    Active := FActive;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := Assigned(Active) and
    Supports(Active, IVideoEncoderKeyFrameControl, Control) and
    Control.RequestKeyFrame;
end;

function TFallbackVideoEncoder.SetTargetBitrate(
  ABitsPerSecond: Cardinal): Boolean;
var
  Active: IVideoEncoder;
  Control: IVideoEncoderBitrateControl;
begin
  EnterCriticalSection(FLock);
  try
    Active := FActive;
  finally
    LeaveCriticalSection(FLock);
  end;
  Result := Assigned(Active) and
    Supports(Active, IVideoEncoderBitrateControl, Control) and
    Control.SetTargetBitrate(ABitsPerSecond);
  if Result then
  begin
    { A later fallback must inherit the current network budget, not the
      bitrate from the initial configuration. }
    EnterCriticalSection(FLock);
    try
      FConfiguration.TargetBitrateBitsPerSecond := ABitsPerSecond;
    finally
      LeaveCriticalSection(FLock);
    end;
  end;
end;

function TFallbackVideoEncoder.RequestFallback(const AReason:string):Boolean;
var Delegate:Boolean;Control:IVideoEncoderFallbackControl;
begin
  if Trim(AReason)='' then raise EArgumentException.Create('Fallback reason is required');
  EnterCriticalSection(FLock);
  try
    Delegate:=FUsingFallback;
    Result:=FConfigured and not Delegate and not FFallbackRequestPending;
    if Result then begin FFallbackRequestPending:=True;FFallbackRequestReason:=AReason;end;
  finally LeaveCriticalSection(FLock);end;
  if Delegate then Result:=Supports(FFallback,IVideoEncoderFallbackControl,Control) and Control.RequestFallback(AReason);
end;

procedure TFallbackVideoEncoder.ResetSlowPrimaryWindow;
begin
  if Length(FSlowPrimarySamples) > 0 then
    FillChar(FSlowPrimarySamples[0], Length(FSlowPrimarySamples) *
      SizeOf(Boolean), 0);
  FSlowPrimarySampleCount := 0;
  FSlowPrimarySampleIndex := 0;
  FSlowPrimarySamplesInWindow := 0;
end;

procedure TFallbackVideoEncoder.RecordPrimaryEncodeDuration(
  ADurationMilliseconds: QWord);
var
  Slow: Boolean;
begin
  if Length(FSlowPrimarySamples) = 0 then
    Exit;
  Slow := ADurationMilliseconds >
    FMaximumPrimaryEncodeDurationMilliseconds;
  if FSlowPrimarySampleCount = FSlowPrimaryWindowSize then
  begin
    if FSlowPrimarySamples[FSlowPrimarySampleIndex] then
      Dec(FSlowPrimarySamplesInWindow);
  end
  else
    Inc(FSlowPrimarySampleCount);
  FSlowPrimarySamples[FSlowPrimarySampleIndex] := Slow;
  if Slow then
    Inc(FSlowPrimarySamplesInWindow);
  FSlowPrimarySampleIndex := (FSlowPrimarySampleIndex + 1) mod
    FSlowPrimaryWindowSize;
  if FSlowPrimarySamplesInWindow >= FSlowPrimaryFrameLimit then
    SwitchToFallback(Format(
      '%d of the last %d primary encode calls exceeded %d ms',
      [FSlowPrimarySamplesInWindow, FSlowPrimarySampleCount,
      FMaximumPrimaryEncodeDurationMilliseconds]));
end;

procedure TFallbackVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
var
  EncodeDuration: QWord;
  EncodeStarted: QWord;
begin
  if not FConfigured then
    raise EVideoEncoder.Create('Fallback video encoder is not configured');
  ApplyRequestedFallback;
  if FRecoveryPending then Exit; { Wait for the new ordered codec configuration. }
  try
    EncodeStarted := GetTickCount64;
    FActive.EncodeFrame(AFrame, APacketSink);
    if not FUsingFallback and
      (FMaximumPrimaryEncodeDurationMilliseconds > 0) then
    begin
      EncodeDuration := GetTickCount64 - EncodeStarted;
      RecordPrimaryEncodeDuration(EncodeDuration);
    end;
  except
    on E: EVideoEncoder do
    begin
      if FUsingFallback then
        raise;
      SwitchToFallback('primary encoder failure: '+E.Message);
      if FRecoveryPending then Exit;
      FActive.EncodeFrame(AFrame, APacketSink);
    end;
  end;
end;

function TFallbackVideoEncoder.PumpOutput(
  const APacketSink: IEncodedVideoPacketSink): Boolean;
var
  Pump: IVideoEncoderOutputPump;
  PendingFallback: Boolean;
begin
  Result := False;
  EnterCriticalSection(FLock);
  try
    PendingFallback := FFallbackRequestPending;
  finally
    LeaveCriticalSection(FLock);
  end;
  if not FConfigured or PendingFallback or FRecoveryPending then Exit;
  if not Supports(FActive, IVideoEncoderOutputPump, Pump) then Exit;
  try
    Result := Pump.PumpOutput(APacketSink);
  except
    on E: EVideoEncoder do
    begin
      if FUsingFallback then raise;
      { The next real/forced input performs the existing fallback and supplies
        the image to the replacement encoder. Do not silently certify idle:
        the undelivered timestamp still blocks the watchdog's idle proof. }
      RequestFallback('primary encoder output failure: ' + E.Message);
    end;
  end;
end;

procedure TFallbackVideoEncoder.Drain(
  const APacketSink: IEncodedVideoPacketSink);
begin
  if not FConfigured then
    raise EVideoEncoder.Create('Fallback video encoder is not configured');
  try
    FActive.Drain(APacketSink);
  except
    on E: EVideoEncoder do
    begin
      if FUsingFallback then
        raise;
      SwitchToFallback('primary encoder drain failure');
      if FRecoveryPending then Exit;
      FActive.Drain(APacketSink);
    end;
  end;
end;

procedure TFallbackVideoEncoder.Reset;
begin
  if Assigned(FPrimary) then
  begin
    try
      FPrimary.Reset;
    except
      { The fallback must still be reset. }
    end;
  end;
  if Assigned(FFallback) then
    FFallback.Reset;
  FActive := FPrimary;
  FConfiguration := Default(TVideoEncoderConfiguration);
  FConfigured := False;
  EnterCriticalSection(FLock);
  try
    FUsingFallback := False;
    FFallbackRequestPending := False;
    FFallbackRequestReason := '';
    FFallbackReason := '';
  finally
    LeaveCriticalSection(FLock);
  end;
  ResetSlowPrimaryWindow;
end;

function TFallbackVideoEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured and Assigned(FActive) and FActive.IsConfigured;
end;

end.
