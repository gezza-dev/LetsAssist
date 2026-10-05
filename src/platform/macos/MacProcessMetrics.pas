unit MacProcessMetrics;
{$mode objfpc}{$H+}
interface
uses LetsAssistProcessMetrics, MacScreenCapture;
function CaptureMacProcessResourceSnapshot(Access:TMacCaptureAccess;
 out Snapshot:TProcessResourceSnapshot):Boolean;
procedure BeginMacSessionActivity(Access:TMacCaptureAccess;var Activity:Pointer);
procedure EndMacSessionActivity(Access:TMacCaptureAccess;var Activity:Pointer);
implementation
uses SysUtils;
type TReadResources=function(out Cpu:QWord;out Processors:Cardinal;
 out Resident,Footprint:QWord):LongInt;cdecl;
procedure BeginMacSessionActivity(Access:TMacCaptureAccess;var Activity:Pointer);
type TBegin=function:Pointer;cdecl;
begin
 if Activity<>nil then Exit;
 Activity:=TBegin(Access.Symbol('la_session_activity_begin'))();
 if Activity=nil then raise Exception.Create('Cannot begin macOS session activity');
end;
procedure EndMacSessionActivity(Access:TMacCaptureAccess;var Activity:Pointer);
type TEnd=procedure(Handle:Pointer);cdecl;
var Handle:Pointer;
begin
 if Activity=nil then Exit;
 Handle:=Activity;Activity:=nil;
 TEnd(Access.Symbol('la_session_activity_end'))(Handle);
end;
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
