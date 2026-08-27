unit LetsAssistFallbackVideoEncoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistVideoEncoderIntf;

type
  TFallbackVideoEncoder = class(TInterfacedObject, IVideoEncoder)
  private
    FActive: IVideoEncoder;
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FFallback: IVideoEncoder;
    FFallbackReason: string;
    FMaximumPrimaryEncodeDurationMilliseconds: QWord;
    FPrimary: IVideoEncoder;
    FSlowPrimaryFrameLimit: Cardinal;
    FSlowPrimarySampleCount: Cardinal;
    FSlowPrimarySampleIndex: Cardinal;
    FSlowPrimarySamples: array of Boolean;
    FSlowPrimarySamplesInWindow: Cardinal;
    FSlowPrimaryWindowSize: Cardinal;
    FUsingFallback: Boolean;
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
  inherited Destroy;
end;

function TFallbackVideoEncoder.EncoderName: string;
begin
  if FUsingFallback then
  begin
    Result := FFallback.EncoderName + ' (automatic fallback';
    if FFallbackReason <> '' then
      Result := Result + ': ' + FFallbackReason;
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
  FUsingFallback := False;
  ResetSlowPrimaryWindow;
  FFallbackReason := '';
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
  FUsingFallback := True;
  ResetSlowPrimaryWindow;
  FFallbackReason := AReason;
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
  FUsingFallback := False;
  ResetSlowPrimaryWindow;
  FFallbackReason := '';
end;

function TFallbackVideoEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured and Assigned(FActive) and FActive.IsConfigured;
end;

end.
