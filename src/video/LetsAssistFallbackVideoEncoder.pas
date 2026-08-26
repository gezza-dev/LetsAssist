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
    FPrimary: IVideoEncoder;
    FUsingFallback: Boolean;
    procedure SwitchToFallback;
  public
    constructor Create(const APrimary, AFallback: IVideoEncoder);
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
  AFallback: IVideoEncoder);
begin
  inherited Create;
  if not Assigned(APrimary) then
    raise EArgumentNilException.Create('Primary video encoder is required');
  if not Assigned(AFallback) then
    raise EArgumentNilException.Create('Fallback video encoder is required');
  FPrimary := APrimary;
  FFallback := AFallback;
  FActive := FPrimary;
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
    Result := FFallback.EncoderName + ' (automatic fallback)'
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
  FActive := FPrimary;
  FPrimary.Configure(AConfiguration);
  FConfigured := True;
end;

procedure TFallbackVideoEncoder.SwitchToFallback;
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
end;

procedure TFallbackVideoEncoder.EncodeFrame(const AFrame: TCaptureFrame;
  const APacketSink: IEncodedVideoPacketSink);
begin
  if not FConfigured then
    raise EVideoEncoder.Create('Fallback video encoder is not configured');
  try
    FActive.EncodeFrame(AFrame, APacketSink);
  except
    on E: EVideoEncoder do
    begin
      if FUsingFallback then
        raise;
      SwitchToFallback;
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
      SwitchToFallback;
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
end;

function TFallbackVideoEncoder.IsConfigured: Boolean;
begin
  Result := FConfigured and Assigned(FActive) and FActive.IsConfigured;
end;

end.
