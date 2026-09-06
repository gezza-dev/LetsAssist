unit LetsAssistStaticVideoRecovery;
{$mode objfpc}{$H+}
interface
type
  TStaticVideoRecoveryState = record
    LastFrames, LastTick: QWord;
    Armed: Boolean;
    IdleSamples: Cardinal;
  end;
{ A single recovery opportunity after real activity. The bitrate controller
  still owns the six healthy samples, cooldown, increment and profile ceiling. }
function ObserveStaticVideoRecovery(var S: TStaticVideoRecoveryState;
  ANow, AFrames, ALastChange: QWord; AIdle, ACapacityClear: Boolean): Boolean;
procedure ConsumeStaticVideoRecovery(var S: TStaticVideoRecoveryState);
implementation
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
  if (S.LastTick > 0) and (AFrames-S.LastFrames >= 8) then S.Armed := True;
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
