program MacPermissionRoutingTests;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, MacScreenCapture;
type
  TReset=procedure(Input,Screen,Disk,OpenOK:LongInt);cdecl;
  TCounter=function(Field:LongInt):LongInt;cdecl;
var Access:TMacCaptureAccess;Reset:TReset;Count:TCounter;
  Snapshot:TMacPermissionsSnapshot;I:Integer;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
begin
  try
    Access:=TMacCaptureAccess.Create(ParamStr(1));
    try
      Reset:=TReset(Access.Symbol('la_test_reset'));
      Count:=TCounter(Access.Symbol('la_test_counter'));
      Reset(0,0,0,1);
      Check(Access.OpenPermissionSettings(mpAccessibility),'Prompt dispatch must not be an open error');
      Check((Count(0)=1) and (Count(1)=1),'Untrusted input must request only after preflight');
      Check(Count(3)=0,'Pending native dialog must not open Settings independently');
      for I:=1 to 3 do begin
        Snapshot:=Access.PermissionsSnapshot;
        Check(Snapshot[mpAccessibility]=mpsDisabled,'Pending request must not imply consent');
      end;
      Check((Count(1)=1) and (Count(3)=0),'Polling must not reopen Settings or re-prompt');
      Check(Access.OpenPermissionSettings(mpAccessibility),'Repeated disabled request failed');
      Check((Count(1)=2) and (Count(3)=0),'Denied/unresolved input must not fall through to URL');
      Reset(1,1,1,1);
      Check(Access.OpenPermissionSettings(mpAccessibility),'Granted input must allow explicit navigation');
      Check((Count(1)=0) and (Count(3)=1) and (Count(4)=0),'Granted input route or redundant prompt');
      Reset(1,1,1,0);
      Check(not Access.OpenPermissionSettings(mpAccessibility),'Native URL error must remain visible');
      Reset(0,0,0,1);
      Check(Access.OpenPermissionSettings(mpFullDisk),'Full Disk settings navigation failed');
      Check((Count(1)=0) and (Count(2)=0) and (Count(3)=1) and (Count(4)=2),
        'Full Disk must route to its own pane without unsupported permission requests');
      Reset(1,1,1,1);
      Check(Access.OpenPermissionSettings(mpScreenRecording),'Existing Screen Recording route failed');
      Check((Count(1)=0) and (Count(2)=1) and (Count(3)=1) and (Count(4)=1),
        'Existing Screen Recording routing changed');
      WriteLn('PASS permission routing: pending/disabled accessibility, passive polling, granted URL/error, Full Disk and Screen Recording destinations');
    finally Access.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
