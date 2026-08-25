unit LetsAssistVideoRecovery;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TVideoRecoveryStatistics = record
    AutomaticRequestsIssued: QWord;
    ConsecutiveRequests: Cardinal;
    LastDecodedFrames: QWord;
    LastProgressTick: QWord;
    LastRequestTick: QWord;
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
  public
    constructor Create(AStallTimeoutMilliseconds,
      ACooldownMilliseconds: QWord; AMaximumConsecutiveRequests: Cardinal);
    function Observe(ANowTick, ADecodedFrames: QWord): Boolean;
    procedure Reset;
    function Statistics: TVideoRecoveryStatistics;
  end;

implementation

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
  Result := False;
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
end;

function TVideoRecoveryController.Statistics: TVideoRecoveryStatistics;
begin
  Result.AutomaticRequestsIssued := FRequestsIssued;
  Result.ConsecutiveRequests := FConsecutiveRequests;
  Result.LastDecodedFrames := FLastDecodedFrames;
  Result.LastProgressTick := FLastProgressTick;
  Result.LastRequestTick := FLastRequestTick;
end;

end.
