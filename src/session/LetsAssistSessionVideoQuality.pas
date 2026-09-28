unit LetsAssistSessionVideoQuality;
{$mode objfpc}{$H+}
interface
uses SysUtils, LetsAssistLog, LetsAssistVideoEncodingPipeline;
type
  TSendVideoQuality = function(const Message: UTF8String): Boolean of object;
  TApplyVideoQuality = procedure(Profile: TVideoQualityProfile) of object;
  TQualityLog = procedure(Level: TLogLevel; const Message: string) of object;
  { Original Windows command/acknowledgement policy, owned by the GUI thread.
    Platform adapters supply the existing session channel and capture pipeline. }
  TSessionVideoQuality = class
  private
    FProfile, FRequested: TVideoQualityProfile;
    FPending: Boolean;
    FRequestedAt: QWord;
    FSend: TSendVideoQuality;
    FApply: TApplyVideoQuality;
    FLog: TQualityLog;
  public
    constructor Create(Send: TSendVideoQuality; Apply: TApplyVideoQuality; Log: TQualityLog);
    procedure Reset;
    function Request(Allowed: Boolean; Profile: TVideoQualityProfile; NowTick: QWord): Boolean;
    { True means a remote error confirmation, for the original warning dialog. }
    function Receive(Negotiated, Receiver: Boolean; const Message: UTF8String): Boolean;
    procedure Poll(NowTick: QWord);
    property Profile: TVideoQualityProfile read FProfile;
    property Pending: Boolean read FPending;
  end;
function VideoQualityWireName(Profile: TVideoQualityProfile): UTF8String;
implementation
function VideoQualityWireName(Profile: TVideoQualityProfile): UTF8String;
begin
  case Profile of
    vqpBalanced: Result := 'balanced';
    vqpDataSaver: Result := 'data-saver';
  else Result := 'quality'; end;
end;
constructor TSessionVideoQuality.Create(Send: TSendVideoQuality; Apply: TApplyVideoQuality; Log: TQualityLog);
begin inherited Create; FSend:=Send; FApply:=Apply; FLog:=Log; Reset; end;
procedure TSessionVideoQuality.Reset;
begin FProfile:=vqpQuality; FRequested:=vqpQuality; FPending:=False; FRequestedAt:=0; end;
function TSessionVideoQuality.Request(Allowed: Boolean; Profile: TVideoQualityProfile; NowTick: QWord): Boolean;
begin
  Result:=False;
  if not Allowed or FPending or (Profile=FProfile) then Exit;
  if not Assigned(FSend) or not FSend(VideoQualityWireName(Profile)) then Exit;
  FRequested:=Profile; FRequestedAt:=NowTick; FPending:=True; Result:=True;
end;
function TSessionVideoQuality.Receive(Negotiated, Receiver: Boolean; const Message: UTF8String): Boolean;
var Next: TVideoQualityProfile; Configuration: TVideoProfileConfiguration;
begin
  Result:=False;
  if not Negotiated then Exit;
  if Receiver then begin
    if Message='quality' then Next:=vqpQuality
    else if Message='balanced' then Next:=vqpBalanced
    else if Message='data-saver' then Next:=vqpDataSaver else Exit;
    try
      if not Assigned(FApply) then raise Exception.Create('Video sender is not ready');
      FApply(Next); FProfile:=Next;
      Configuration:=VideoQualityProfileConfiguration(Next);
      if Assigned(FLog) then FLog(llInfo,Format('Remote video quality %s requested: peak %d FPS, idle %d FPS, ceiling %d bit/s, maximum %dx%d',
        [VideoQualityProfileName(Next),Configuration.FramesPerSecond,Configuration.IdleFramesPerSecond,
         Configuration.TargetBitrateBitsPerSecond,Configuration.MaxWidth,Configuration.MaxHeight]));
      if Assigned(FSend) then FSend('ok:'+VideoQualityWireName(Next));
    except on E:Exception do begin
      if Assigned(FLog) then FLog(llWarning,'Video quality change failed: '+E.Message);
      if Assigned(FSend) then FSend('error');
    end; end;
  end else if FPending then begin
    if Message='ok:'+VideoQualityWireName(FRequested) then begin
      FProfile:=FRequested; FPending:=False;
    end else if Message='error' then begin FPending:=False; Result:=True; end;
  end;
end;
procedure TSessionVideoQuality.Poll(NowTick: QWord);
begin
  if FPending and ((NowTick<FRequestedAt) or (NowTick-FRequestedAt>10000)) then begin
    FPending:=False;
    if Assigned(FLog) then FLog(llWarning,'Video quality command confirmation timed out');
  end;
end;
end.
