unit LetsAssistStaticVideoRecovery;
{$mode objfpc}{$H+}
interface
type
  TStaticVideoRecoveryState = record
    LastFrames, LastTick: QWord;
    Armed: Boolean;
    IdleSamples: Cardinal;
  end;
  TInitialVideoRefinementState = record
    FirstPictureTick, LastTick, LastFeedbackTick: QWord;
    HealthyReports: Cardinal;
    Done: Boolean;
  end;
{ One initial refinement train at the existing bitrate. No motion is required
  and silence is not evidence of bandwidth for progressive rate growth. }
function ObserveInitialVideoRefinement(var S: TInitialVideoRefinementState;
  ANow, APictures, AFeedbackTick: QWord;
  AIdle, ACapacityClear, AFeedbackHealthy: Boolean): Boolean;
{ A single recovery opportunity after real activity. The bitrate controller
  owns the increment and profile ceiling. Two healthy idle samples qualify
  the single static step; motion keeps its six samples and cooldown. }
function ObserveStaticVideoRecovery(var S: TStaticVideoRecoveryState;
  ANow, AFrames, ALastChange: QWord; AIdle, ACapacityClear: Boolean): Boolean;
procedure ConsumeStaticVideoRecovery(var S: TStaticVideoRecoveryState);
implementation
function ObserveInitialVideoRefinement(var S: TInitialVideoRefinementState;
  ANow, APictures, AFeedbackTick: QWord;
  AIdle, ACapacityClear, AFeedbackHealthy: Boolean): Boolean;
begin
  Result := False;
  if S.Done then Exit;
  if ANow < S.LastTick then begin S.Done := True; Exit; end;
  S.LastTick := ANow;
  if APictures = 0 then Exit;
  if S.FirstPictureTick = 0 then S.FirstPictureTick := ANow;
  if ANow-S.FirstPictureTick >= 10000 then begin S.Done := True; Exit; end;
  if (AFeedbackTick < S.FirstPictureTick) or (AFeedbackTick = 0) or
    (ANow < AFeedbackTick) or (ANow-AFeedbackTick > 3000) or
    not AFeedbackHealthy then S.HealthyReports := 0
  else if AFeedbackTick > S.LastFeedbackTick then
  begin
    if (S.LastFeedbackTick > 0) and
      (AFeedbackTick-S.LastFeedbackTick > 3000) then S.HealthyReports := 0;
    S.LastFeedbackTick := AFeedbackTick;
    if S.HealthyReports < 2 then Inc(S.HealthyReports);
  end;
  Result := AIdle and ACapacityClear and (S.HealthyReports >= 2) and
    (ANow-S.FirstPictureTick >= 1000);
  if Result then S.Done := True;
end;

procedure ConsumeStaticVideoRecovery(var S: TStaticVideoRecoveryState);
begin S.Armed := False; S.IdleSamples := 0; end;
function ObserveStaticVideoRecovery(var S: TStaticVideoRecoveryState;
  ANow, AFrames, ALastChange: QWord; AIdle, ACapacityClear: Boolean): Boolean;
begin
  Result := False;
  if (ANow < S.LastTick) or (ANow-S.LastTick > 7500) or
    (AFrames < S.LastFrames) then
  begin
    S := Default(TStaticVideoRecoveryState);
    S.LastFrames := AFrames; S.LastTick := ANow;
    Exit;
  end;
  { Sparse desktop changes, cursor updates and our three refinement inputs
    cannot rearm the opportunity. No need for pixels or a GPU readback. }
  if not AIdle and (S.LastTick > 0) and (AFrames-S.LastFrames >= 8) then
    S.Armed := True;
  S.LastFrames := AFrames; S.LastTick := ANow;
  if (ALastChange = 0) or (ANow < ALastChange) or
    (ANow-ALastChange > 120000) then ConsumeStaticVideoRecovery(S);
  if not S.Armed or not AIdle or not ACapacityClear or
    (ANow-ALastChange < 1000) then S.IdleSamples := 0
  else if S.IdleSamples < 2 then Inc(S.IdleSamples);
  { First idle sample breaks any clear-sample streak inherited from motion. }
  Result := S.Armed and (S.IdleSamples >= 2);
end;
end.
