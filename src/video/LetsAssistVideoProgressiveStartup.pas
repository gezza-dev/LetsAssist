unit LetsAssistVideoProgressiveStartup;
{$mode objfpc}{$H+}
interface
type
  TProgressiveVideoStartup = record
    Enabled, Finished, Initialized: Boolean;
    LastTick, LastChange, LastMotion: QWord;
    Submitted, Completed, Captured, Encoded, Pending: QWord;
    CompletionBitsPerSecond: QWord;
    HealthyWindows, BadWindows, Increases, Rollbacks: Cardinal;
    PreviousBitrate: Cardinal;
    ReceiverFeedbackTick, ReceiverReports: QWord;
    ReceiverHealthyReports: Cardinal;
  end;
procedure NoteProgressiveReceiverFeedback(var S: TProgressiveVideoStartup;
  ANow, AReceivedTick: QWord; AHealthy: Boolean);
function ProgressiveReceiverReady(const S: TProgressiveVideoStartup;
  ANow: QWord): Boolean;
function ObserveProgressiveVideoStartup(var S: TProgressiveVideoStartup;
  ANow, AStart, ASubmitted, ACompleted, ACaptured, AEncoded, APending: QWord;
  AIdle, AHealthy, ABlocked: Boolean; ACurrent, AMinimum, AMaximum: Cardinal): Cardinal;
implementation
procedure NoteProgressiveReceiverFeedback(var S: TProgressiveVideoStartup;
  ANow, AReceivedTick: QWord; AHealthy: Boolean);
begin
  if not S.Enabled or S.Finished then Exit;
  { Only new received reports are evidence. Re-reading cached feedback on a
    flow/telemetry tick cannot advance either the recovery streak or counts. }
  if (AReceivedTick = 0) or (AReceivedTick <= S.ReceiverFeedbackTick) then Exit;
  if (ANow < AReceivedTick) or (ANow-AReceivedTick > 3000) then
  begin
    S.ReceiverHealthyReports := 0; S.HealthyWindows := 0;
    Exit;
  end;
  if (S.ReceiverFeedbackTick = 0) or
    (AReceivedTick-S.ReceiverFeedbackTick > 3000) then
  begin
    S.ReceiverHealthyReports := 0; S.HealthyWindows := 0;
  end;
  S.ReceiverFeedbackTick := AReceivedTick;
  Inc(S.ReceiverReports);
  if not AHealthy then
  begin
    S.ReceiverHealthyReports := 0;
    S.HealthyWindows := 0;
  end
  else if S.ReceiverHealthyReports < 2 then Inc(S.ReceiverHealthyReports);
end;

function ProgressiveReceiverReady(const S: TProgressiveVideoStartup;
  ANow: QWord): Boolean;
begin
  Result := (S.ReceiverHealthyReports >= 2) and (S.ReceiverFeedbackTick > 0) and
    (ANow >= S.ReceiverFeedbackTick) and (ANow-S.ReceiverFeedbackTick <= 3000);
end;

function ObserveProgressiveVideoStartup(var S: TProgressiveVideoStartup;
  ANow, AStart, ASubmitted, ACompleted, ACaptured, AEncoded, APending: QWord;
  AIdle, AHealthy, ABlocked: Boolean; ACurrent, AMinimum, AMaximum: Cardinal): Cardinal;
var
  Elapsed, Sent, DoneBytes, Frames, Inputs, Candidate: QWord;
  Good, Bad: Boolean;
begin
  Result := ACurrent;
  if not S.Enabled or S.Finished then Exit;
  if (ANow < AStart) or (ANow-AStart >= 30000) or
    (S.Initialized and (ANow < S.LastTick)) then
  begin
    S.Finished := True;
    Exit;
  end;
  if not S.Initialized then
  begin
    S.Initialized := True;
    S.LastTick := ANow;
    S.Submitted := ASubmitted; S.Completed := ACompleted;
    S.Captured := ACaptured; S.Encoded := AEncoded; S.Pending := APending;
    Exit;
  end;
  if ANow = S.LastTick then Exit;
  Elapsed := ANow-S.LastTick;
  if (Elapsed > 1500) or (ASubmitted < S.Submitted) or
    (ACompleted < S.Completed) or (ACaptured < S.Captured) or
    (AEncoded < S.Encoded) then
  begin
    { A gap/reset discards the window; no old fast sample survives it. }
    S.Initialized := False; S.HealthyWindows := 0; S.BadWindows := 0;
    S.CompletionBitsPerSecond := 0;
    Exit;
  end;
  if Elapsed < 750 then Exit;
  Sent := ASubmitted-S.Submitted; DoneBytes := ACompleted-S.Completed;
  Frames := AEncoded-S.Encoded; Inputs := ACaptured-S.Captured;
  S.CompletionBitsPerSecond := 0;
  if DoneBytes <= High(QWord) div 8000 then
    S.CompletionBitsPerSecond := DoneBytes*8000 div Elapsed;
  if not AIdle and (Inputs*1000 div Elapsed >= 8) then S.LastMotion := ANow;
  { A brief early interaction followed by idle must not consume exploration.
    Idle clears the healthy streak below, but the original 30s deadline and
    a rejected network probe still terminate this one bounded opportunity. }
  { Samples must carry useful moving video. Empty idle traffic is not proof
    of bandwidth. A queue drained between frames IS valid evidence here. }
  Good := not AIdle and AHealthy and not ABlocked and
    (Sent >= 16384) and (DoneBytes >= 16384) and
    (Inputs*1000 div Elapsed >= 8) and (Frames*1000 div Elapsed >= 8) and
    (DoneBytes >= Sent-Sent div 10) and
    (APending <= DoneBytes div Elapsed*150) and
    (APending <= S.Pending+16384);
  { ABlocked is transport-only. Receiver distress pauses Good observations;
    it must never become a second network failure by being read twice. }
  Bad := ABlocked or ((APending > 0) and
    ((DoneBytes = 0) or (APending > DoneBytes div Elapsed*350)));
  if Good then Inc(S.HealthyWindows) else S.HealthyWindows := 0;
  if Bad then Inc(S.BadWindows) else S.BadWindows := 0;
  S.LastTick := ANow; S.Submitted := ASubmitted; S.Completed := ACompleted;
  S.Captured := ACaptured; S.Encoded := AEncoded; S.Pending := APending;
  if S.Finished then Exit;
  if S.BadWindows >= 2 then
  begin
    { One rejected probe ends exploration. Never rebuild in a growth/cut loop. }
    S.Finished := True;
    if (S.PreviousBitrate > 0) and (S.PreviousBitrate < ACurrent) then
    begin
      Result := S.PreviousBitrate;
      if Result < AMinimum then Result := AMinimum;
      Inc(S.Rollbacks);
    end;
    Exit;
  end;
  if (S.HealthyWindows < 2) or
    ((S.LastChange > 0) and (ANow-S.LastChange < 3000)) then Exit;
  { Bounded +50% exploration prevents an application-limited measurement
    from locking a fast link forever at its starting rate. Each next step
    needs new completed traffic and a short, non-growing queue. }
  Candidate := QWord(ACurrent)+ACurrent div 2;
  if Candidate > AMaximum then Candidate := AMaximum;
  if Candidate <= ACurrent then begin S.Finished := True; Exit; end;
  S.PreviousBitrate := ACurrent;
  S.LastChange := ANow; S.HealthyWindows := 0;
  Inc(S.Increases);
  Result := Cardinal(Candidate);
  { Keep observing the final probe for rejection until the bounded phase ends. }
end;
end.
