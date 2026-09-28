program MacFileTransferTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, SysUtils, FileTransferChecks;
begin
  Application.Initialize;
  NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.finishLaunching;
  NSApp.activateIgnoringOtherApps(True);
  try RunFileTransferChecks;
  except on E:Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
