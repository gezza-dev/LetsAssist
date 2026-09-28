program MacSessionIndicatorTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Interfaces, CocoaAll, Forms, StdCtrls, SysUtils, GuiLayout,
  MacScreenCapture, MacSessionIndicator, LetsAssistStrings;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var F:TForm;E:TEdit;Native:TMacCaptureAccess;Indicator:TMacSessionIndicator;
  Focus,Badge:NSWindow;WindowId:Cardinal;
begin
  try
  Application.Initialize;NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.finishLaunching;
  F:=TForm.CreateNew(nil);Native:=nil;Indicator:=nil;
  try
    E:=TEdit.Create(F);E.Parent:=F;F.Show;E.SetFocus;
    Application.ProcessMessages;
    Focus:=NSTextField(E.Handle).window;Focus.makeKeyAndOrderFront(nil);
    Application.ProcessMessages;
    Native:=TMacCaptureAccess.Create(ParamStr(1));Indicator:=TMacSessionIndicator.Create(Native);
    WindowId:=Indicator.WindowId;
    Check(not Indicator.Visible,'Indicator appeared without session');
    Indicator.Update(True,True,False);
    Badge:=NSApp.windowWithWindowNumber(WindowId);
    Check(Assigned(Badge) and Indicator.Visible,'Native indicator bridge');
    Check(string(Badge.title.UTF8String)=StrSessionActive,'Original view-only text');
    Check(NSApp.keyWindow=Focus,'Indicator stole editor focus');
    Indicator.Update(True,True,True);
    Check(string(Badge.title.UTF8String)=StrRemoteControlActive,'Original control text');
    Check(Indicator.WindowId=WindowId,'Caption changed capture exclusion ID');
    MinimizeForm(F);Application.ProcessMessages;
    NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(1.0));
    Check(Focus.isMiniaturized,'Fixture did not finish minimizing');
    Indicator.Update(True,True,True);
    Check(Focus.isMiniaturized and Indicator.Visible,'Indicator restored minimized main window');
    Indicator.Update(True,False,False);Check(not Indicator.Visible,'Disconnect left badge visible');
    Indicator.Update(False,True,True);Check(not Indicator.Visible,'Assistant badge visible');
    Indicator.Update(True,True,False);Check(Indicator.Visible,'Reconnect did not restore badge');
    FreeAndNil(Indicator);Application.ProcessMessages;
    { AppKit may retain the closed NSWindow until its outer autorelease pool
      drains; it must be off screen immediately, regardless of that lifetime. }
    Badge:=NSApp.windowWithWindowNumber(WindowId);
    Check(not Assigned(Badge) or not Badge.isVisible,'Indicator remained visible after destruction');
    WriteLn('PASS Pascal/native indicator bridge: original text, stable capture ID, focus, minimized main window, disconnect/reconnect and destruction');
  finally Indicator.Free;Native.Free;F.Free;end;
  except on E:Exception do begin WriteLn(StdErr,E.ClassName,': ',E.Message);Halt(1);end;end;
end.
