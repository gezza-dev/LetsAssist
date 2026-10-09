program EventTimingTests;
{$mode objfpc}{$H+}
uses SysUtils,LetsAssistEventTiming;
procedure Check(Value:Boolean;const Text:string);
begin if not Value then raise Exception.Create(Text);end;
var A:TEventTimingAccumulator;W:TEventTimingWindow;I:Integer;Tick:QWord;
const Gaps:array[0..7] of QWord=(0,8,16,25,50,100,250,500);
begin
  try
    A.Reset;A.Arrival(0,2);Tick:=0;
    for I:=0 to High(Gaps) do begin Inc(Tick,Gaps[I]);A.Arrival(Tick,2);end;
    A.CallElapsed(10,33);A.CallElapsed(40,40);
    W:=A.Take;
    Check((W.Events=9) and (W.Bytes=18) and (W.Gaps=8),'First arrival/zero tick/counts');
    for I:=0 to 7 do Check(W.GapBins[I]=1,'Boundary histogram');
    Check((W.SameTick=1) and (W.GapMaxMs=500),'Burst/max');
    Check((W.Calls=2) and (W.CallTotalMs=23) and (W.CallMaxMs=23),'Call duration');
    A.Arrival(Tick+17);W:=A.Take;
    Check((W.Events=1) and (W.Gaps=1) and (W.GapMaxMs=17),'Reporting must preserve cross-window gaps');
    A.Arrival(Tick+518);W:=A.Take;
    Check((W.Gaps=0) and (W.IdleGaps=1) and (W.IdleMaxMs=501),'Idle pause must not contaminate active gaps');
    A.Arrival(1);A.CallElapsed(33,10);W:=A.Take;
    Check((W.ClockRegressions=2) and (W.Gaps=0) and (W.Calls=0),'Clock regression must not underflow');
    A.Reset;A.Arrival(9999);W:=A.Take;
    Check((W.Gaps=0) and (W.Events=1),'Session reset must forget prior arrivals');
    Check(Pos('call-mean/max-ms=',EventTimingText('fixture',W))>0,'Duration must appear in aggregated log');
    Check(A.Take.Events=0,'Read must consume counters');
    WriteLn('PASS timing windows: exact histogram boundaries, bursts, idle separation, clock regressions, consume/reset, durations');
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
