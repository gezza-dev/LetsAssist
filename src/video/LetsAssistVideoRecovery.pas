unit LetsAssistVideoRecovery;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCaptureWorker,
  LetsAssistProtocol,
  LetsAssistVideoEncodingPipeline,
  SysUtils;

const
  VIDEO_SENDER_ACTIVITY_INTERVAL_MS = 1000;
  VIDEO_SENDER_ACTIVITY_LEASE_MS = 3000;
  VIDEO_SENDER_CAPTURE_FRESH_MS = 2000;

type
  TVideoRecoveryStatistics = record
    AutomaticRequestsIssued: QWord;
    ConsecutiveRequests: Cardinal;
    LastDecodedFrames: QWord;
    LastProgressTick: QWord;
    LastRequestTick: QWord;
    HealthyIdle: Boolean;
    HealthyIdleObservations: QWord;
    SenderActivityReports: QWord;
  end;

  TVideoRecoveryController = class
  private
    FCooldownMilliseconds: QWord;
    FLastDecodedFrames: QWord;
    FLastProgressTick: QWord;
    FLastRequestTick: QWord;
    FMaximumConsecutiveRequests: Cardinal;
    FRequestsIssued: QWord;
    FConsecutiveRequests: Cardinal;
    FStarted: Boolean;
    FStallTimeoutMilliseconds: QWord;
    FSenderActivity: TVideoSenderActivity;
    FSenderActivityTick: QWord;
    FSenderActivityAvailable: Boolean;
    FHealthyIdle: Boolean;
    FHealthyIdleObservations: QWord;
    FSenderActivityReports: QWord;
  public
    constructor Create(AStallTimeoutMilliseconds,
      ACooldownMilliseconds: QWord; AMaximumConsecutiveRequests: Cardinal);
    function Observe(ANowTick, ADecodedFrames: QWord): Boolean; overload;
    function Observe(ANowTick, ADecodedFrames,
      ALastDecodedTimestamp: QWord): Boolean; overload;
    procedure NoteSenderActivity(const AActivity: TVideoSenderActivity;
      AReceivedTick: QWord);
    procedure Reset;
    function Statistics: TVideoRecoveryStatistics;
  end;

function BuildVideoSenderActivity(ANowTick: QWord;
  const ACapture: TCaptureWorkerStatistics;
  const AChange: TVideoChangeStatistics;
  const AEncoding: TVideoEncodingStatistics;
  APendingBytes: QWord): TVideoSenderActivity;

implementation

function BuildVideoSenderActivity(ANowTick: QWord;
  const ACapture: TCaptureWorkerStatistics;
  const AChange: TVideoChangeStatistics;
  const AEncoding: TVideoEncodingStatistics;
  APendingBytes: QWord): TVideoSenderActivity;
begin
  Result := Default(TVideoSenderActivity);
  Result.LastFrameTimestampMilliseconds := AEncoding.LastFrameTimestampMilliseconds;
  { A completed discard has no image for the receiver to present. Advertise
    the last actual output, not the newer discarded input, during idle. }
  if AEncoding.InputCompletionKnown and
    (AEncoding.LastCompletedInputTimestamp >= AEncoding.LastFrameTimestampMilliseconds) and
    (AEncoding.LastPacketTimestampMilliseconds < AEncoding.LastFrameTimestampMilliseconds) then
    Result.LastFrameTimestampMilliseconds := AEncoding.LastPacketTimestampMilliseconds;
  Result.Idle := (ACapture.State = cwsRunning) and
    (ACapture.LastCompletedIterationTick > 0) and
    (ANowTick >= ACapture.LastCompletedIterationTick) and
    (ANowTick - ACapture.LastCompletedIterationTick <= VIDEO_SENDER_CAPTURE_FRESH_MS) and
    (AChange.FramesForwarded > 0) and not AChange.DeliveryPending and
    (ANowTick >= AChange.LastChangedTick) and
    (ANowTick - AChange.LastChangedTick >= VIDEO_SENDER_ACTIVITY_INTERVAL_MS) and
    (AEncoding.LastFrameTimestampMilliseconds > 0) and
    (((AEncoding.InputCompletionKnown) and
      (AEncoding.LastCompletedInputTimestamp >= AEncoding.LastFrameTimestampMilliseconds)) or
     ((not AEncoding.InputCompletionKnown) and
      (AEncoding.LastPacketTimestampMilliseconds >= AEncoding.LastFrameTimestampMilliseconds))) and
    (APendingBytes = 0);
end;

procedure TVideoRecoveryController.NoteSenderActivity(
  const AActivity: TVideoSenderActivity; AReceivedTick: QWord);
begin
  FSenderActivity := AActivity;
  FSenderActivityTick := AReceivedTick;
  FSenderActivityAvailable := True;
  Inc(FSenderActivityReports);
end;

constructor TVideoRecoveryController.Create(AStallTimeoutMilliseconds,
  ACooldownMilliseconds: QWord; AMaximumConsecutiveRequests: Cardinal);
begin
  inherited Create;
  if AStallTimeoutMilliseconds = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Video recovery stall timeout must be positive');
  if ACooldownMilliseconds = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Video recovery cooldown must be positive');
  if AMaximumConsecutiveRequests = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Video recovery request limit must be positive');
  FStallTimeoutMilliseconds := AStallTimeoutMilliseconds;
  FCooldownMilliseconds := ACooldownMilliseconds;
  FMaximumConsecutiveRequests := AMaximumConsecutiveRequests;
end;

function TVideoRecoveryController.Observe(ANowTick,
  ADecodedFrames: QWord): Boolean;
begin
  Result := Observe(ANowTick, ADecodedFrames, 0);
end;

function TVideoRecoveryController.Observe(ANowTick, ADecodedFrames,
  ALastDecodedTimestamp: QWord): Boolean;
begin
  Result := False;
  FHealthyIdle := False;
  if not FStarted then
  begin
    FStarted := True;
    FLastDecodedFrames := ADecodedFrames;
    FLastProgressTick := ANowTick;
    Exit;
  end;
  if (ANowTick < FLastProgressTick) or
    (ADecodedFrames <> FLastDecodedFrames) then
  begin
    FLastDecodedFrames := ADecodedFrames;
    FLastProgressTick := ANowTick;
    FConsecutiveRequests := 0;
    Exit;
  end;
  { Silence is healthy only while the sender keeps certifying capture health
    and its final image has reached decoded output. Control/video streams may
    arrive in either order, so the timestamp watermark is required. Missing
    or old-peer reports retain the bounded legacy watchdog. }
  FHealthyIdle := FSenderActivityAvailable and FSenderActivity.Idle and
    (ANowTick >= FSenderActivityTick) and
    (ANowTick - FSenderActivityTick <= VIDEO_SENDER_ACTIVITY_LEASE_MS) and
    (ADecodedFrames > 0) and
    (FSenderActivity.LastFrameTimestampMilliseconds > 0) and
    (ALastDecodedTimestamp >= FSenderActivity.LastFrameTimestampMilliseconds);
  if FHealthyIdle then
  begin
    FLastProgressTick := ANowTick;
    FConsecutiveRequests := 0;
    Inc(FHealthyIdleObservations);
    Exit;
  end;
  if ANowTick - FLastProgressTick < FStallTimeoutMilliseconds then
    Exit;
  if FConsecutiveRequests >= FMaximumConsecutiveRequests then
    Exit;
  if (FRequestsIssued > 0) and
    ((ANowTick < FLastRequestTick) or
    (ANowTick - FLastRequestTick < FCooldownMilliseconds)) then
    Exit;
  FLastRequestTick := ANowTick;
  Inc(FRequestsIssued);
  Inc(FConsecutiveRequests);
  Result := True;
end;

procedure TVideoRecoveryController.Reset;
begin
  FLastDecodedFrames := 0;
  FLastProgressTick := 0;
  FLastRequestTick := 0;
  FRequestsIssued := 0;
  FConsecutiveRequests := 0;
  FStarted := False;
  FSenderActivity := Default(TVideoSenderActivity);
  FSenderActivityTick := 0;
  FSenderActivityAvailable := False;
  FHealthyIdle := False;
  FHealthyIdleObservations := 0;
  FSenderActivityReports := 0;
end;

function TVideoRecoveryController.Statistics: TVideoRecoveryStatistics;
begin
  Result.AutomaticRequestsIssued := FRequestsIssued;
  Result.ConsecutiveRequests := FConsecutiveRequests;
  Result.LastDecodedFrames := FLastDecodedFrames;
  Result.LastProgressTick := FLastProgressTick;
  Result.LastRequestTick := FLastRequestTick;
  Result.HealthyIdle := FHealthyIdle;
  Result.HealthyIdleObservations := FHealthyIdleObservations;
  Result.SenderActivityReports := FSenderActivityReports;
end;

end.
