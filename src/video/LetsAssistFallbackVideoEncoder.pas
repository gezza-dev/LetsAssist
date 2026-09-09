unit LetsAssistFallbackVideoEncoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf;

type
  TFallbackVideoEncoder = class(TInterfacedObject, IVideoEncoder,
    IVideoEncoderKeyFrameControl, IVideoEncoderBitrateControl, IVideoEncoderOutputPump)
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
    procedure ApplyRequestedFallback;
    procedure RecordPrimaryEncodeDuration(ADurationMilliseconds: QWord);
    procedure ResetSlowPrimaryWindow;
    procedure SwitchToFallback(const AReason: string);
  public
    constructor Create(const APrimary, AFallback: IVideoEncoder;
      AMaximumPrimaryEncodeDurationMilliseconds: QWord = 750;
      ASlowPrimaryFrameLimit: Cardinal = 3;
      ASlowPrimaryWindowSize: Cardinal = 5);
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
    property UsingFallback: Boolean read FUsingFallback;
  end;

implementation

uses
  SysUtils;

constructor TFallbackVideoEncoder.Create(const APrimary,
  AFallback: IVideoEncoder; AMaximumPrimaryEncodeDurationMilliseconds: QWord;
  ASlowPrimaryFrameLimit: Cardinal; ASlowPrimaryWindowSize: Cardinal);
begin
  inherited Create;
  if not Assigned(APrimary) then
    raise EArgumentNilException.Create('Primary video encoder is required');
  if not Assigned(AFallback) then
    raise EArgumentNilException.Create('Fallback video encoder is required');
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

procedure TFallbackVideoEncoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  ValidateVideoEncoderConfiguration(AConfiguration);
  if FConfigured then
    Reset;
  FConfiguration := AConfiguration;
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
  FActive := FPrimary;
  FPrimary.Configure(AConfiguration);
  FConfigured := True;
end;

procedure TFallbackVideoEncoder.SwitchToFallback(const AReason: string);
begin
  if FUsingFallback then
    Exit;
  try
    FPrimary.Reset;
  except
    { Preserve the original encode failure and continue with the fallback. }
  end;
  FFallback.Configure(FConfiguration);
  FActive := FFallback;
  ResetSlowPrimaryWindow;
  EnterCriticalSection(FLock);
  try
    FUsingFallback := True;
    FFallbackRequestPending := False;
    FFallbackRequestReason := '';
    FFallbackReason := AReason;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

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

function TFallbackVideoEncoder.RequestFallback(const AReason: string): Boolean;
begin
  if Trim(AReason) = '' then
    raise EArgumentException.Create('Fallback reason is required');
  EnterCriticalSection(FLock);
  try
    Result := FConfigured and not FUsingFallback and
      not FFallbackRequestPending;
    if Result then
    begin
      FFallbackRequestPending := True;
      FFallbackRequestReason := AReason;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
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
      SwitchToFallback('primary encoder failure');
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
  if not FConfigured or PendingFallback then Exit;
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
