unit LetsAssistEventTiming;
{$mode objfpc}{$H+}{$modeswitch advancedrecords}
interface
uses SysUtils;
type
  { Fixed-size, payload-free diagnostics. Caller supplies a local monotonic
    millisecond clock and serializes access. Idle gaps (>500 ms) are separate;
    taking a window preserves the last arrival across reporting boundaries. }
  TEventTimingWindow = record
    Events, Bytes, Gaps, GapTotalMs, GapMaxMs, SameTick, IdleGaps,
      IdleMaxMs, ClockRegressions, Calls, CallTotalMs, CallMaxMs: QWord;
    GapBins: array[0..7] of QWord;
  end;
  TEventTimingAccumulator = record
  private
    FWindow: TEventTimingWindow;
    FLastTick: QWord;
    FHasLast: Boolean;
  public
    procedure Reset;
    procedure Arrival(Tick: QWord; Bytes: QWord = 0);
    procedure CallElapsed(StartTick, EndTick: QWord);
    function Take: TEventTimingWindow;
  end;
function EventTimingText(const Stage: string; const W: TEventTimingWindow): string;
implementation
procedure TEventTimingAccumulator.Reset;
begin
  FWindow:=Default(TEventTimingWindow); FLastTick:=0; FHasLast:=False;
end;
procedure TEventTimingAccumulator.Arrival(Tick: QWord; Bytes: QWord);
var Gap:QWord;Bucket:Integer;
begin
  Inc(FWindow.Events);Inc(FWindow.Bytes,Bytes);
  if FHasLast then
    if Tick<FLastTick then Inc(FWindow.ClockRegressions)
    else begin
      Gap:=Tick-FLastTick;
      if Gap>500 then begin
        Inc(FWindow.IdleGaps);
        if Gap>FWindow.IdleMaxMs then FWindow.IdleMaxMs:=Gap;
      end else begin
        Inc(FWindow.Gaps);Inc(FWindow.GapTotalMs,Gap);
        if Gap>FWindow.GapMaxMs then FWindow.GapMaxMs:=Gap;
        if Gap=0 then begin Bucket:=0;Inc(FWindow.SameTick);end
        else if Gap<=8 then Bucket:=1
        else if Gap<=16 then Bucket:=2
        else if Gap<=25 then Bucket:=3
        else if Gap<=50 then Bucket:=4
        else if Gap<=100 then Bucket:=5
        else if Gap<=250 then Bucket:=6
        else Bucket:=7;
        Inc(FWindow.GapBins[Bucket]);
      end;
    end;
  FLastTick:=Tick;FHasLast:=True;
end;
procedure TEventTimingAccumulator.CallElapsed(StartTick, EndTick: QWord);
var Elapsed:QWord;
begin
  if EndTick<StartTick then begin Inc(FWindow.ClockRegressions);Exit;end;
  Elapsed:=EndTick-StartTick;Inc(FWindow.Calls);Inc(FWindow.CallTotalMs,Elapsed);
  if Elapsed>FWindow.CallMaxMs then FWindow.CallMaxMs:=Elapsed;
end;
function TEventTimingAccumulator.Take:TEventTimingWindow;
begin Result:=FWindow;FWindow:=Default(TEventTimingWindow);end;
function EventTimingText(const Stage:string;const W:TEventTimingWindow):string;
var GapMean,CallMean:Double;
begin
  GapMean:=0;CallMean:=0;
  if W.Gaps<>0 then GapMean:=W.GapTotalMs/W.Gaps;
  if W.Calls<>0 then CallMean:=W.CallTotalMs/W.Calls;
  Result:=Format('%s: events=%d bytes=%d active-gaps=%d gap-mean/max-ms=%.3f/%d same-ms=%d idle-gaps/max-ms=%d/%d clock-regressions=%d calls=%d call-mean/max-ms=%.3f/%d; gap bins 0/1-8/9-16/17-25/26-50/51-100/101-250/251-500ms %d/%d/%d/%d/%d/%d/%d/%d',
    [Stage,W.Events,W.Bytes,W.Gaps,GapMean,W.GapMaxMs,W.SameTick,
     W.IdleGaps,W.IdleMaxMs,W.ClockRegressions,W.Calls,CallMean,W.CallMaxMs,
     W.GapBins[0],W.GapBins[1],W.GapBins[2],W.GapBins[3],W.GapBins[4],
     W.GapBins[5],W.GapBins[6],W.GapBins[7]]);
end;
end.
