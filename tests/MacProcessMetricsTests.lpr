program MacProcessMetricsTests;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, MacProcessMetrics, MacScreenCapture,LetsAssistProcessMetrics;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S);end;
var Access:TMacCaptureAccess;A,B:TProcessResourceSnapshot;Stats:TProcessResourceStatistics;
 UntilTick,N:QWord;Activity,Original:Pointer;I:Integer;
begin
 try
  Access:=TMacCaptureAccess.Create(ParamStr(1));
  Activity:=nil;
  EndMacSessionActivity(Access,Activity);
  for I:=1 to 20 do begin
   BeginMacSessionActivity(Access,Activity);Check(Activity<>nil,'Session activity token');
   Original:=Activity;BeginMacSessionActivity(Access,Activity);
   Check(Activity=Original,'Repeated Ready must not leak a second activity');
   EndMacSessionActivity(Access,Activity);Check(Activity=nil,'Disconnect releases activity');
  end;
  WriteLn('PASS macOS session activity: repeated Ready, idle cleanup and twenty reconnects');
  Check(CaptureMacProcessResourceSnapshot(Access,A),'Initial native snapshot');
  UntilTick:=GetTickCount64+150;N:=0;
  repeat Inc(N);until GetTickCount64>=UntilTick;
  Check(CaptureMacProcessResourceSnapshot(Access,B),'Final native snapshot');
  Check(CalculateProcessResourceStatistics(A,B,Stats),'Native clock/CPU units incompatible');
  Check((Stats.CpuPercentTenths>0) and (Stats.CpuPercentTenths<=1000),'CPU not normalized to whole machine');
  Check((B.ProcessorCount>0) and (Stats.WorkingSetBytes>0) and (Stats.PrivateBytes>0),'Missing native memory/CPU counters');
  WriteLn('PASS native resources: monotonic CPU, normalized percentage, resident/physical footprint; processors=',B.ProcessorCount,' CPU tenths=',Stats.CpuPercentTenths);
  Access.Free;
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
