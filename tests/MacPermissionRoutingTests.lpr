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
      Check(Access.OpenPermissionSettings(mpAccessibility),'Direct Accessibility settings navigation failed');
      Check((Count(1)=0) and (Count(2)=0),'Direct navigation must not request native authorization');
      Check((Count(3)=1) and (Count(4)=0),'Accessibility must open its own pane even when not granted');
      for I:=1 to 3 do begin
        Snapshot:=Access.PermissionsSnapshot;
        Check(Snapshot[mpAccessibility]=mpsDisabled,'Pending request must not imply consent');
      end;
      Check((Count(1)=0) and (Count(2)=0) and (Count(3)=1),'Polling must not reopen Settings or request consent');
      Check(Access.OpenPermissionSettings(mpAccessibility),'Repeated disabled request failed');
      Check((Count(1)=0) and (Count(3)=2),'Accessibility must remain direct without repeat prompts');
      Reset(1,1,1,1);
      Snapshot:=Access.PermissionsSnapshot;
      Check(Snapshot[mpFullDisk]=mpsEnabled,'Native accessible disk probe must enable the LED');
      Reset(1,1,-1,1);
      Snapshot:=Access.PermissionsSnapshot;
      Check(Snapshot[mpFullDisk]=mpsUnknown,'An inconclusive probe must remain unknown');
      Reset(1,1,0,1);
      Snapshot:=Access.PermissionsSnapshot;
      Check(Snapshot[mpFullDisk]=mpsDisabled,'Disk denial after a grant must not remain enabled');
      Reset(1,1,1,1);
      Check(Access.OpenPermissionSettings(mpAccessibility),'Granted input must allow explicit navigation');
      Check((Count(1)=0) and (Count(3)=1) and (Count(4)=0),'Granted input route or redundant prompt');
      Reset(1,1,1,0);
      Check(not Access.OpenPermissionSettings(mpAccessibility),'Native URL error must remain visible');
      Reset(0,0,0,1);
      Check(Access.OpenPermissionSettings(mpFullDisk),'Full Disk settings navigation failed');
      Check((Count(1)=0) and (Count(2)=0) and (Count(3)=1) and (Count(4)=2),
        'Full Disk must route to its own pane without unsupported permission requests');
      Reset(0,0,0,1);
      Check(Access.OpenPermissionSettings(mpScreenRecording),'First Screen Recording settings action failed');
      Check((Count(1)=0) and (Count(2)=1) and (Count(3)=1) and (Count(4)=1),
        'Unapproved Screen Recording must request enrollment once and navigate to its pane');
      Snapshot:=Access.PermissionsSnapshot;
      Check(Snapshot[mpScreenRecording]=mpsDisabled,'A request must never imply a Screen Recording grant');
      Check(Access.OpenPermissionSettings(mpScreenRecording),'Repeated Screen Recording settings action failed');
      Check((Count(2)=1) and (Count(3)=2),'A repeated click must not repeat the native Screen Recording request');
      Reset(0,0,0,0);
      Check(not Access.OpenPermissionSettings(mpScreenRecording),'Screen Recording URL failure must remain visible');
      Check(Count(2)=0,'URL failure must not reset the request guard');
      Reset(1,1,1,1);
      Check(Access.OpenPermissionSettings(mpScreenRecording),'Existing Screen Recording route failed');
      Check((Count(1)=0) and (Count(2)=0) and (Count(3)=1) and (Count(4)=1),
        'Existing Screen Recording routing changed');
      with TMacCaptureAccess.Create(ParamStr(1)) do try
        Reset(1,1,1,1);
        Check(OpenPermissionSettings(mpScreenRecording),'Granted screen access must navigate directly in a fresh process context');
        Check((Count(2)=0) and (Count(3)=1),'Already granted screen access must not issue a native request');
      finally Free;end;
      WriteLn('PASS permission routing: direct Accessibility/Full Disk, passive polling, one Screen Recording request, no implied consent, repeated navigation and URL errors');
    finally Access.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
