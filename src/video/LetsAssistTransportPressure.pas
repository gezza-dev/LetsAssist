unit LetsAssistTransportPressure;
{$mode objfpc}{$H+}
interface
type
  TTransportPressureReason = (tprClear, tprObserving, tprSustained, tprNoProgress);
  TTransportPressureStatistics = record
    ObservedTick, WindowTick: QWord;
    CompletionBitsPerSecond, QueueResidenceMilliseconds: QWord;
    PendingPermille, BadWindows: Cardinal;
    NoProgressMilliseconds: QWord;
    ConvergenceWindows: Cardinal;
    ConvergenceCompletionBitsPerSecond: QWord;
    Reason: TTransportPressureReason;
  end;
  TTransportPressureState = record
    Initialized: Boolean;
    LastTick, LastCompleted, LastPending, LastProgressTick: QWord;
    WindowStart, WindowCompleted, PendingMilliseconds, PendingByteMilliseconds: QWord;
    PreviousConvergenceRate: QWord;
    Statistics: TTransportPressureStatistics;
  end;
procedure ObserveTransportPressure(var S: TTransportPressureState;
  ANow, APending, ACompleted: QWord; ATargetBitsPerSecond: Cardinal);
function TransportPressureConfirmed(const S: TTransportPressureStatistics; ANow: QWord): Boolean;
function InitialTransportBitrateTarget(const S: TTransportPressureStatistics;
  ANow: QWord; ACurrentBitsPerSecond: Cardinal): Cardinal;
function TransportPressureReasonText(AReason: TTransportPressureReason): string;
implementation
function TransportPressureReasonText(AReason: TTransportPressureReason): string;
begin
  case AReason of
    tprClear: Result:='clear';
    tprObserving: Result:='unconfirmed slow drain';
    tprSustained: Result:='sustained slow drain';
    tprNoProgress: Result:='pending without completions';
  end;
end;
function TransportPressureConfirmed(const S: TTransportPressureStatistics; ANow: QWord): Boolean;
begin
  Result := (ANow >= S.ObservedTick) and (ANow-S.ObservedTick <= 1500) and
    (S.Reason in [tprSustained,tprNoProgress]);
end;
function InitialTransportBitrateTarget(const S: TTransportPressureStatistics;
  ANow: QWord; ACurrentBitsPerSecond: Cardinal): Cardinal;
var Candidate: QWord;
begin
  Result := 0;
  { A stall alone has no usable rate. Require two stronger, data-bearing
    windows, a fresh pair and at least a 2:1 mismatch. Completion rate is
    a working estimate under load, not a measurement of spare link capacity. }
  if not TransportPressureConfirmed(S, ANow) or (S.Reason <> tprSustained) or
    (ANow < S.WindowTick) or (ANow-S.WindowTick > 1500) or
    (S.ConvergenceWindows < 2) or (S.ConvergenceCompletionBitsPerSecond = 0) or
    (S.ConvergenceCompletionBitsPerSecond > QWord(ACurrentBitsPerSecond) div 2) then Exit;
  { Use the faster of the two windows plus 15%, rounded UP to 100 kbit/s:
    one low window cannot drag the target down to its rate. The controller
    retains its profile floor and only accepts this if below a normal cut. }
  Candidate := S.ConvergenceCompletionBitsPerSecond * 115 div 100;
  Candidate := ((Candidate + 99999) div 100000) * 100000;
  if (Candidate > 0) and (Candidate < ACurrentBitsPerSecond) then
    Result := Cardinal(Candidate);
end;
procedure ObserveTransportPressure(var S: TTransportPressureState;
  ANow, APending, ACompleted: QWord; ATargetBitsPerSecond: Cardinal);
var Delta, Elapsed, Completed: QWord; Slow, Strong: Boolean;
begin
  if not S.Initialized or (ANow < S.LastTick) or (ANow-S.LastTick > 1500) or
    (ACompleted < S.LastCompleted) then
  begin
    S:=Default(TTransportPressureState);
    S.Initialized:=True;S.LastTick:=ANow;S.LastCompleted:=ACompleted;
    S.LastPending:=APending;S.LastProgressTick:=ANow;
    S.WindowStart:=ANow;S.WindowCompleted:=ACompleted;S.Statistics.ObservedTick:=ANow;
    Exit;
  end;
  Delta:=ANow-S.LastTick;
  if Delta=0 then Exit; { Repeated polling at one timestamp is not new evidence. }
  if S.LastPending>0 then Inc(S.PendingMilliseconds,Delta);
  { The application bounds outstanding video; cap arithmetic defensively as
    malformed counters must not wrap into a false bandwidth measurement. }
  if S.LastPending <= (High(QWord)-S.PendingByteMilliseconds) div Delta then
    Inc(S.PendingByteMilliseconds,S.LastPending*Delta)
  else S.PendingByteMilliseconds:=High(QWord);
  if (ACompleted>S.LastCompleted) or (APending=0) then S.LastProgressTick:=ANow;
  S.Statistics.ObservedTick:=ANow;
  S.Statistics.NoProgressMilliseconds:=ANow-S.LastProgressTick;
  if APending=0 then
  begin
    S.Statistics.BadWindows:=0;S.Statistics.Reason:=tprClear;
    S.Statistics.ConvergenceWindows:=0;
    S.Statistics.ConvergenceCompletionBitsPerSecond:=0;
    S.PreviousConvergenceRate:=0;
  end;
  Elapsed:=ANow-S.WindowStart;
  if Elapsed>=1000 then
  begin
    Completed:=ACompleted-S.WindowCompleted;
    S.Statistics.WindowTick:=ANow;
    S.Statistics.CompletionBitsPerSecond:=0;
    S.Statistics.QueueResidenceMilliseconds:=0;
    if Completed>0 then
    begin
      if Completed<=High(QWord) div 8000 then
        S.Statistics.CompletionBitsPerSecond:=Completed*8000 div Elapsed
      else S.Statistics.CompletionBitsPerSecond:=High(QWord);
      { Integral(queue bytes dt) / completed bytes: a window estimate of
        residence, independent of stale EWMA readings after an idle period. }
      S.Statistics.QueueResidenceMilliseconds:=S.PendingByteMilliseconds div Completed;
    end;
    S.Statistics.PendingPermille:=S.PendingMilliseconds*1000 div Elapsed;
    Slow:=(APending>0) and (Completed>0) and (ATargetBitsPerSecond>0) and
      (S.Statistics.PendingPermille>=750) and
      (S.Statistics.QueueResidenceMilliseconds>=150) and
      (S.Statistics.CompletionBitsPerSecond < QWord(ATargetBitsPerSecond)*9 div 10);
    if Slow then
    begin
      if S.Statistics.BadWindows<2 then Inc(S.Statistics.BadWindows);
      if S.Statistics.BadWindows>=2 then S.Statistics.Reason:=tprSustained
      else S.Statistics.Reason:=tprObserving;
    end
    else begin S.Statistics.BadWindows:=0;S.Statistics.Reason:=tprClear;end;
    Strong := Slow and (Completed >= 16384) and
      (S.Statistics.PendingPermille >= 900) and
      (S.Statistics.QueueResidenceMilliseconds >= 350);
    if Strong then
    begin
      if S.Statistics.ConvergenceWindows < 2 then Inc(S.Statistics.ConvergenceWindows);
      S.Statistics.ConvergenceCompletionBitsPerSecond := S.Statistics.CompletionBitsPerSecond;
      if S.PreviousConvergenceRate > S.Statistics.ConvergenceCompletionBitsPerSecond then
        S.Statistics.ConvergenceCompletionBitsPerSecond := S.PreviousConvergenceRate;
      S.PreviousConvergenceRate := S.Statistics.CompletionBitsPerSecond;
    end
    else
    begin
      S.Statistics.ConvergenceWindows := 0;
      S.Statistics.ConvergenceCompletionBitsPerSecond := 0;
      S.PreviousConvergenceRate := 0;
    end;
    S.WindowStart:=ANow;S.WindowCompleted:=ACompleted;
    S.PendingMilliseconds:=0;S.PendingByteMilliseconds:=0;
  end;
  if (APending>0) and (S.Statistics.NoProgressMilliseconds>=2000) then
    S.Statistics.Reason:=tprNoProgress;
  if (S.Statistics.Reason=tprNoProgress) and (S.Statistics.NoProgressMilliseconds=0) then
    S.Statistics.Reason:=tprClear;
  S.LastTick:=ANow;S.LastCompleted:=ACompleted;S.LastPending:=APending;
end;
end.
