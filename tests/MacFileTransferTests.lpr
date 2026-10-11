program MacFileTransferTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, SysUtils, StdCtrls, Controls,
  MacConnectButtonStyle, FileTransferChecks;
procedure CheckButtonHover;
var Form:TForm;Button:TButton;View:NSView;Area:NSTrackingArea;
begin
  Form:=TForm.CreateNew(nil);View:=nil;Area:=nil;
  try
    Button:=TButton.Create(Form);Button.Parent:=Form;Button.SetBounds(10,10,160,44);
    { RecreateWnd is deferred for a hidden control; exercise a live Cocoa view. }
    Form.Show;Application.ProcessMessages;
    Button.HandleNeeded;StyleMacConnectButton(Button);
    View:=NSView(NSView(Button.Handle).retain);
    Area:=NSTrackingArea(MacButtonHoverArea(Button).retain);
    StyleMacConnectButton(Button);StyleMacConnectButton(Button);
    if MacButtonHoverArea(Button)<>Area then raise Exception.Create('Hover tracking duplicated on restyle');
    NSObject(Area.owner).performSelector_withObject(NSSelectorFromString(NSSTR('mouseEntered:')),nil);
    if not MacButtonHovered(Button) then raise Exception.Create('AppKit hover did not reach button cell');
    NSObject(Area.owner).performSelector_withObject(NSSelectorFromString(NSSTR('mouseExited:')),nil);
    if MacButtonHovered(Button) then raise Exception.Create('Button retained hover after mouse exit');
    RecreateWnd(Button);StyleMacConnectButton(Button);
    if View.trackingAreas.containsObject(Area) then raise Exception.Create('Old handle retained hover tracking');
    View.release;View:=nil;Area.release;Area:=nil;
    View:=NSView(NSView(Button.Handle).retain);Area:=NSTrackingArea(MacButtonHoverArea(Button).retain);
    FreeAndNil(Form);
    if View.trackingAreas.containsObject(Area) then raise Exception.Create('Destroyed button retained tracking');
    WriteLn('PASS AppKit button hover, restyle, handle recreation and tracking teardown.');
  finally Form.Free;if Assigned(Area) then Area.release;if Assigned(View) then View.release;end;
end;
begin
  Application.Initialize;
  NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.finishLaunching;
  NSApp.activateIgnoringOtherApps(True);
  try CheckButtonHover;RunFileTransferChecks;
  except on E:Exception do begin WriteLn(StdErr,E.Message); Halt(1); end; end;
end.
