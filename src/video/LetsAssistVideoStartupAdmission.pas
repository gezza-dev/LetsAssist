unit LetsAssistVideoStartupAdmission;
{$mode objfpc}{$H+}
interface
uses LetsAssistTransportQueueEstimate;
type
  TVideoStartupAdmissionState = record
    Started, Finished: Boolean;
    StartTick, LastTick: QWord;
    Estimate: TTransportQueueEstimateState;
  end;
function StartupAdmissionBudget(var S: TVideoStartupAdmissionState;
  ANow, APending, ACompleted, ANormalBudget: QWord): QWord;
implementation
function StartupAdmissionBudget(var S: TVideoStartupAdmissionState;
  ANow, APending, ACompleted, ANormalBudget: QWord): QWord;
var Candidate: QWord;
begin
  Result := ANormalBudget;
  if S.Finished then Exit;
  if not S.Started then
  begin
    S.Started := True;
    S.StartTick := ANow;
  end;
  { Never rearm after idle, a bitrate change or a backwards clock. }
  if (ANow < S.LastTick) or (ANow-S.StartTick >= 30000) then
  begin
    S.Finished := True;
    Exit;
  end;
  S.LastTick := ANow;
  ObserveTransportQueueEstimate(S.Estimate, ANow, APending, ACompleted);
  Candidate := 128*1024;
  { A fresh, data-bearing busy window can enlarge the admission allowance.
    Empty/unknown epochs cannot carry an old fast rate into new movement. }
  if S.Estimate.Statistics.Kind = tqeMeasured then
  begin
    if S.Estimate.Statistics.CompletionBytesPerSecond > High(QWord) div 350 then
      Candidate := ANormalBudget
    else if S.Estimate.Statistics.CompletionBytesPerSecond * 350 div 1000 > Candidate then
      Candidate := S.Estimate.Statistics.CompletionBytesPerSecond * 350 div 1000;
  end;
  if Candidate < Result then Result := Candidate;
end;
end.
