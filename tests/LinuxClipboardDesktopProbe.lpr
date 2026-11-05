program LinuxClipboardDesktopProbe;
{$mode objfpc}{$H+}{$codepage utf8}
uses cthreads,cwstring,Interfaces,Forms,Classes,SysUtils,StdCtrls,ExtCtrls,Clipbrd,
 LinuxScreenCapture,LinuxClipboard,LetsAssistClipboardIntf;
const LocalText:UTF8String='LetsAssist clipboard test è 😀';
      PortalText:UTF8String='LetsAssist portal reply à 🔒';
type TProbe=class
 Access:TLinuxDesktopAccess;Board,LocalBoard:ITextClipboard;Window:TForm;Button:TButton;Status:TLabel;Timer:TTimer;
 Stage:Integer;Started,Deadline,WrittenRevision,LocalRevision:QWord;
 procedure Tick(Sender:TObject);
 procedure CopyTest(Sender:TObject);
 procedure Failed(Sender:TObject;E:Exception);
end;
procedure TProbe.Failed(Sender:TObject;E:Exception);
begin WriteLn(StdErr,'FAIL clipboard desktop probe stage=',Stage,': ',E.Message);ExitCode:=1;Application.Terminate;end;
procedure TProbe.CopyTest(Sender:TObject);
begin
 if Stage<>1 then Exit;
 { A physical button click gives Qt the Wayland input serial required for a
   real user-initiated selection. No keyboard or pointer events are injected. }
 LocalRevision:=LocalBoard.WriteText(LocalText);Stage:=2;Deadline:=GetTickCount64+5000;
 Status.Caption:='Checking Qt → portal clipboard transfer…';Button.Enabled:=False;
end;
procedure TProbe.Tick(Sender:TObject);
var Detail:string;State:Integer;Text:UTF8String;Revision:QWord;
begin
 State:=Access.State(Detail);
 if State<0 then raise Exception.Create('Portal session ended: '+Detail);
 if (Stage=0) and (State=1) then begin
  if Access.ClipboardSequence=0 then raise Exception.Create('KDE did not grant clipboard access');
  Stage:=1;Button.Enabled:=True;Status.Caption:='Click to replace the current clipboard with the stated test text.';
  Window.Show;Window.BringToFront;
  WriteLn('CLIPBOARD_GRANTED; waiting for physical copy button');Flush(Output);
 end;
 if Stage=2 then begin
  if Board.ReadText(Text,Revision) and (Text=LocalText) then begin
   WriteLn('PASS Qt to portal Unicode read');Flush(Output);
   WrittenRevision:=Board.WriteText(PortalText);Stage:=3;
   Status.Caption:='Checking portal → Qt clipboard transfer…';Deadline:=GetTickCount64+5000;
  end;
 end else if Stage=3 then begin
  { Read only after our own portal write. Never read an unrelated initial selection. }
  Text:=UTF8String(Clipboard.AsText);
  if Text=PortalText then begin
   Board.ClearIfUnchanged(PortalText,WrittenRevision);Stage:=4;
   WriteLn('PASS LIVE clipboard: explicit grant, physical Qt copy, Unicode UnixFD read, portal write, Qt paste and conditional cleanup');Flush(Output);
   Application.Terminate;
  end;
 end;
 if (Stage in [2,3]) and (GetTickCount64>Deadline) then raise Exception.Create('Clipboard data transfer timed out');
 if GetTickCount64-Started>180000 then raise Exception.Create('Clipboard desktop probe deadline exceeded');
end;
var Probe:TProbe;
begin
 Application.Initialize;Application.ShowMainForm:=False;Probe:=TProbe.Create;
 try
  Application.OnException:=@Probe.Failed;Probe.Started:=GetTickCount64;
  Probe.Window:=TForm.CreateNew(nil);Probe.Window.Caption:='LetsAssist clipboard verification';
  Probe.Window.SetBounds(100,100,560,170);
  Probe.Status:=TLabel.Create(Probe.Window);Probe.Status.Parent:=Probe.Window;
  Probe.Status.SetBounds(16,12,528,60);Probe.Status.AutoSize:=False;Probe.Status.WordWrap:=True;
  Probe.Status.Caption:='Waiting for KDE authorization. This test replaces the clipboard with: '+string(LocalText);
  Probe.Button:=TButton.Create(Probe.Window);Probe.Button.Parent:=Probe.Window;
  Probe.Button.Caption:='Copy test text and verify clipboard';Probe.Button.SetBounds(16,90,528,42);
  Probe.Button.Enabled:=False;Probe.Button.OnClick:=@Probe.CopyTest;
  Probe.Window.Show;
  Probe.Access:=TLinuxDesktopAccess.Create(ExpandFileName('artifacts/linux-x86_64/bin/libletsassist_capture.so'));
  Probe.Board:=TLinuxTextClipboard.Create(Probe.Access);Probe.LocalBoard:=TLinuxTextClipboard.Create;
  Probe.Timer:=TTimer.Create(nil);Probe.Timer.Interval:=100;Probe.Timer.OnTimer:=@Probe.Tick;
  Probe.Access.BeginSession('',15,True);
  Application.Run;
 finally
  Application.OnException:=nil;
  Probe.Timer.Free;
  if (Probe.Stage=2) and Assigned(Probe.LocalBoard) then
   try Probe.LocalBoard.ClearIfUnchanged(LocalText,Probe.LocalRevision);except end;
  if (Probe.Stage=3) and Assigned(Probe.Board) then
   try Probe.Board.ClearIfUnchanged(PortalText,Probe.WrittenRevision);except end;
  Probe.Board:=nil;Probe.LocalBoard:=nil;Probe.Access.Free;Probe.Window.Free;Probe.Free;
 end;
end.
