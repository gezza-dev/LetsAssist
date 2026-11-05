program LinuxBannerDesktopProbe;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,ExtCtrls,Classes,SysUtils,LinuxScreenCapture,LinuxSessionIndicator,
  LetsAssistRemoteInputIntf,LetsAssistCaptureIntf;
type TProbe=class
  Access:TLinuxDesktopAccess;Banner:TLinuxSessionIndicator;Timer:TTimer;
  Started:QWord;Shown:Boolean;Clicks,Frames:Integer;
  procedure Tick(Sender:TObject);
  procedure Toggle(Sender:TObject);
  procedure Failed(Sender:TObject;E:Exception);
end;
procedure TProbe.Failed(Sender:TObject;E:Exception);
begin
  WriteLn(StdErr,'FAIL desktop probe: ',E.Message);ExitCode:=1;
  Application.Terminate;
end;
procedure TProbe.Toggle(Sender:TObject);
begin
  Inc(Clicks);Banner.Update(True,True,Clicks mod 2=0,Clicks mod 2<>0);
  WriteLn('LOCAL_BANNER_TOGGLE ',Clicks);Flush(Output);
end;
procedure TProbe.Tick(Sender:TObject);
var Detail:string;State,L,T:Integer;W,H:Cardinal;Event:TRemoteInputEvent;Frame:TCaptureFrame;
begin
  State:=Access.State(Detail);
  if State<0 then begin WriteLn('FAIL portal: ',Detail);ExitCode:=1;Application.Terminate;Exit;end;
  if (State=1) and not Shown then begin
    Banner.Update(True,True,True);Shown:=True;
    WriteLn('BANNER_VISIBLE');Flush(Output);
    if (ParamStr(1)='--filter') then begin
      Access.GetLogicalGeometry(L,T,W,H);
      Access.SetInputEnabled(True);
      Event:=Default(TRemoteInputEvent);Event.Kind:=riekPointerMove;
      Event.NormalizedX:=32767;
      Event.NormalizedY:=Round((8+Banner.Window.Height/2)*65535/(H-1));
      if not Access.InjectInput(Event) then raise Exception.Create('Pointer move unexpectedly filtered');
      Event.Kind:=riekPointerButton;Event.Button:=rpbLeft;Event.Action:=riaPress;
      if Access.InjectInput(Event) then raise Exception.Create('Banner press was not filtered');
      Event.Action:=riaRelease;
      if Access.InjectInput(Event) then raise Exception.Create('Banner release was not filtered');
      Event.Kind:=riekPointerWheel;Event.WheelDelta:=120;
      if Access.InjectInput(Event) then raise Exception.Create('Banner wheel was not filtered');
      Access.SetInputEnabled(False);
      WriteLn('PASS LIVE portal grant and actual banner bounds: remote press/release/wheel suppressed');Flush(Output);
    end;
  end;
  if Shown and Access.ReadFrame(Frame) then begin
    Inc(Frames);
    if Frames=3 then begin
      WriteLn('PASS LIVE capture: frames=',Frames,' dimensions=',Frame.Width,'x',Frame.Height);
      Flush(Output);
      if (ParamStr(1)='--filter') then Application.Terminate;
    end;
  end;
  if GetTickCount64-Started>180000 then begin
    if not Shown or (Frames<3) then ExitCode:=1;
    WriteLn('END local toggles=',Clicks);Application.Terminate;
  end;
end;
var Probe:TProbe;
begin
  Application.Initialize;Application.ShowMainForm:=False;
  Probe:=TProbe.Create;
  try
    Application.OnException:=@Probe.Failed;
    Probe.Access:=TLinuxDesktopAccess.Create(ExpandFileName('artifacts/linux-x86_64/bin/libletsassist_capture.so'));
    Probe.Banner:=TLinuxSessionIndicator.Create(Probe.Access,'scripts/configure-linux-banner-rule.py');
    Probe.Banner.OnControlToggleRequested:=@Probe.Toggle;
    Probe.Started:=GetTickCount64;
    Probe.Timer:=TTimer.Create(nil);Probe.Timer.Interval:=100;Probe.Timer.OnTimer:=@Probe.Tick;
    Probe.Access.BeginSession('',15);
    Application.Run;
  finally
    Application.OnException:=nil;
    Probe.Timer.Free;Probe.Banner.Free;Probe.Access.Free;Probe.Free;
  end;
end.
