unit MacProcessMetrics;
{$mode objfpc}{$H+}
interface
uses LetsAssistProcessMetrics, MacScreenCapture;
function CaptureMacProcessResourceSnapshot(Access:TMacCaptureAccess;
 out Snapshot:TProcessResourceSnapshot):Boolean;
implementation
uses SysUtils;
type TReadResources=function(out Cpu:QWord;out Processors:Cardinal;
 out Resident,Footprint:QWord):LongInt;cdecl;
function CaptureMacProcessResourceSnapshot(Access:TMacCaptureAccess;
 out Snapshot:TProcessResourceSnapshot):Boolean;
var ReadResources:TReadResources;
begin
 Snapshot:=Default(TProcessResourceSnapshot);
 ReadResources:=TReadResources(Access.Symbol('la_process_resources'));
 Result:=ReadResources(Snapshot.ProcessorTime100Nanoseconds,Snapshot.ProcessorCount,
  Snapshot.WorkingSetBytes,Snapshot.PrivateBytes)=0;
 if Result then Snapshot.TimestampMilliseconds:=GetTickCount64;
end;
end.
