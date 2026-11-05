program LinuxInputDesktopProbe;
{$mode objfpc}{$H+}{$codepage utf8}
uses cthreads,cwstring,Interfaces,Forms,Classes,SysUtils,StdCtrls,ExtCtrls,
 Controls,LinuxScreenCapture,LinuxSessionIndicator,LetsAssistRemoteInputIntf,LetsAssistCursorProtocol;
type TProbe=class
 Access:TLinuxDesktopAccess;Banner:TLinuxSessionIndicator;Window:TForm;Edit:TEdit;Info:TLabel;Timer:TTimer;
 Stage,Sent:Integer;Started,Deadline:QWord;UserFocused,Stress,AltGr:Boolean;Expected:UTF8String;
 procedure Tick(Sender:TObject);
 procedure FocusClicked(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
 procedure Failed(Sender:TObject;E:Exception);
end;
procedure TProbe.FocusClicked(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin if (Stage=1) and (Button=mbLeft) then UserFocused:=True;end;
procedure TProbe.Failed(Sender:TObject;E:Exception);
begin WriteLn(StdErr,'FAIL input desktop probe stage=',Stage,': ',E.Message);ExitCode:=1;Application.Terminate;end;
procedure TProbe.Tick(Sender:TObject);
const Points:array[0..11]of Cardinal=(97,65,$e8,$e9,$1f600,64,35,91,93,123,125,122);
var Detail:string;State_:Integer;Event:TRemoteInputEvent;Text:UTF8String;Cursor:TRemoteCursorState;U:UnicodeString;C:Cardinal;
  procedure Send;
  begin
    if not Window.Active or not Edit.Focused then raise Exception.Create('Test input focus was lost');
    Access.InjectInput(Event);
  end;
begin
 State_:=Access.State(Detail);
 if State_<0 then raise Exception.Create('Portal session ended: '+Detail);
 if (Stage=0) and (State_=1) then begin
  if Access.InputCapabilities<>31 then raise Exception.Create('The system did not grant all input capabilities');
  Banner.Show(True);Stage:=1;
  if Stress then Info.Caption:='Click the empty field. The test writes 120 predetermined letters/accents/emoji/symbols and waits to detect unwanted repeat. Keep focus briefly.'
  else Info.Caption:='Click the empty field. The test inserts only a, è and 😀 here; keep this window focused briefly.';
  WriteLn('INPUT_GRANTED; waiting for physical focus in the test field');Flush(Output);
 end;
 if (Stage=1) and UserFocused and Window.Active and Edit.Focused then begin
  if Edit.Text<>'' then raise Exception.Create('The test field must be empty');
  Access.SetInputEnabled(True);Stage:=2;Deadline:=GetTickCount64+3000;
  if Stress then begin Stage:=4;Sent:=0;Expected:='';Exit;end;
  Event:=Default(TRemoteInputEvent);Event.Kind:=riekKey;Event.HidUsagePage:=7;Event.HidUsageId:=4;Event.Action:=riaPress;Send;
  Event.Action:=riaRelease;Send;
  Event:=Default(TRemoteInputEvent);Event.Kind:=riekText;Event.CodePoint:=$e8;Send;
  Event.CodePoint:=$1f600;Send;
 end;
 if Stage=4 then begin
  if not Window.Active or not Edit.Focused then raise Exception.Create('Test input focus was lost');
  if Sent<120 then begin
   C:=Points[Sent mod Length(Points)];U:='';
   if C>$ffff then U:=WideChar($d800+((C-$10000) shr 10))+WideChar($dc00+((C-$10000) and $3ff)) else U:=WideChar(C);
   Expected:=Expected+UTF8Encode(U);Event:=Default(TRemoteInputEvent);Event.Kind:=riekText;Event.CodePoint:=C;Send;Inc(Sent);
  end else begin Stage:=5;Deadline:=GetTickCount64+2500;end;
 end;
 if Stage=5 then begin
  if not Window.Active or not Edit.Focused then raise Exception.Create('Test input focus was lost');
  if GetTickCount64>=Deadline then begin
   Text:=UTF8String(Edit.Text);Access.SetInputEnabled(False);
   if Text<>Expected then raise Exception.CreateFmt('Stress text differs after idle: expected bytes=%d received bytes=%d',[Length(Expected),Length(Text)]);
   WriteLn('PASS LIVE text burst: 120 mixed ASCII/upper/accent/emoji/symbol code points and 2.5 seconds idle, no extra repeats');Flush(Output);
   if AltGr then begin
    Access.SetInputEnabled(True);
    Event:=Default(TRemoteInputEvent);Event.Kind:=riekKey;Event.HidUsagePage:=7;Event.HidUsageId:=224;Event.Action:=riaPress;Send;
    Event.HidUsageId:=230;Send;
    Event:=Default(TRemoteInputEvent);Event.Kind:=riekText;Event.CodePoint:=64;Send;Event.CodePoint:=35;Send;
    Event:=Default(TRemoteInputEvent);Event.Kind:=riekKey;Event.HidUsagePage:=7;Event.HidUsageId:=230;Event.Action:=riaRelease;Send;
    Event.HidUsageId:=224;Send;
    Expected:=Expected+'@#';Stage:=7;Deadline:=GetTickCount64+2500;
   end else Application.Terminate;
  end;
 end;
 if Stage=7 then begin
  if not Window.Active or not Edit.Focused then raise Exception.Create('Test input focus was lost');
  if GetTickCount64>=Deadline then begin
   Text:=UTF8String(Edit.Text);Access.SetInputEnabled(False);
   if Text<>Expected then raise Exception.CreateFmt('AltGr text differs: expected bytes=%d received bytes=%d',[Length(Expected),Length(Text)]);
   WriteLn('PASS LIVE Windows AltGr sequence: Control+RightAlt, composed @/#, key releases and idle without repeat');Flush(Output);Application.Terminate;
  end;
 end;
 if Stage=2 then begin
  if not Window.Active or not Edit.Focused then raise Exception.Create('Test input focus was lost');
  Text:=UTF8String(Edit.Text);
  if (Text='aè😀') or (Text='Aè😀') then begin
   Access.SetInputEnabled(False);
   if Access.ReadCursor(Cursor) then WriteLn('LIVE cursor metadata: visible=',Ord(Cursor.Visible),
     ' image=',Cursor.ImageWidth,'x',Cursor.ImageHeight);
   WriteLn('PASS LIVE input: OS grant, real protected banner, HID key down/up, Latin-1 and non-BMP Unicode in the owned focused test field, releases and cleanup');Flush(Output);
   Stage:=3;Application.Terminate;
  end else if GetTickCount64>Deadline then begin
   Access.SetInputEnabled(False);
   raise Exception.CreateFmt('Expected test characters were not received (UTF-8 bytes=%d)',[Length(Text)]);
  end;
 end;
 if GetTickCount64-Started>180000 then raise Exception.Create('Input desktop probe deadline exceeded');
end;
var Probe:TProbe;
begin
 Application.Initialize;Application.ShowMainForm:=False;Probe:=TProbe.Create;
 try
  Application.OnException:=@Probe.Failed;Probe.Started:=GetTickCount64;Probe.Stress:=ParamStr(1)='--stress';Probe.AltGr:=ParamStr(2)='--altgr';
  Probe.Access:=TLinuxDesktopAccess.Create(ExpandFileName('artifacts/linux-x86_64/bin/libletsassist_capture.so'));
  Probe.Banner:=TLinuxSessionIndicator.Create(Probe.Access,'scripts/configure-linux-banner-rule.py');
  Probe.Window:=TForm.CreateNew(nil);Probe.Window.Caption:='LetsAssist controlled keyboard verification';
  Probe.Window.SetBounds(100,100,620,180);
  Probe.Info:=TLabel.Create(Probe.Window);Probe.Info.Parent:=Probe.Window;
  Probe.Info.SetBounds(16,12,588,70);Probe.Info.AutoSize:=False;Probe.Info.WordWrap:=True;
  Probe.Info.Caption:='Waiting for KDE authorization. No events are sent until you click the empty test field.';
  Probe.Edit:=TEdit.Create(Probe.Window);Probe.Edit.Parent:=Probe.Window;
  Probe.Edit.SetBounds(16,100,588,40);Probe.Edit.OnMouseDown:=@Probe.FocusClicked;Probe.Window.ActiveControl:=nil;Probe.Window.Show;
  Probe.Timer:=TTimer.Create(nil);Probe.Timer.Interval:=10;Probe.Timer.OnTimer:=@Probe.Tick;
  Probe.Access.BeginSession('',15,False,True);Application.Run;
 finally
  Application.OnException:=nil;Probe.Timer.Free;Probe.Banner.Free;Probe.Access.Free;Probe.Window.Free;Probe.Free;
 end;
end.
