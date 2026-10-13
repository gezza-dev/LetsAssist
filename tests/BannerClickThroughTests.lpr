program BannerClickThroughTests;
{$mode objfpc}{$H+}
uses Windows, Types, SysUtils, WindowsSessionIndicator, WindowsRemoteInputInjector,
  WindowsLocalBannerInput;
type TProbe=class
  Count:Integer;
  procedure Click(Sender:TObject);
end;
var UnderlyingClicks:Integer=0;
procedure TProbe.Click(Sender:TObject);
begin Inc(Count);end;
function FixtureProc(Window:HWND;Message:UINT;W:WPARAM;L:LPARAM):LRESULT;stdcall;
begin
  if Message=WM_MOUSEACTIVATE then Exit(MA_NOACTIVATE);
  if Message=WM_LBUTTONUP then begin Inc(UnderlyingClicks);Exit(0);end;
  Result:=DefWindowProcW(Window,Message,W,L);
end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure Pump;
var Message:TMsg;UntilTick:QWord;
begin
  UntilTick:=GetTickCount64+100;
  repeat
    while PeekMessage(Message,0,0,0,PM_REMOVE) do begin TranslateMessage(Message);DispatchMessage(Message);end;
    Sleep(1);
  until GetTickCount64>=UntilTick;
end;
procedure RemoteClick(const Sender:IWindowsInputSender);
var Command:TWindowsInputCommand;
begin
  Command:=Default(TWindowsInputCommand);Command.Kind:=wickMouse;
  Command.Flags:=WINDOWS_MOUSEEVENTF_LEFTDOWN;Sender.SendCommand(Command);
  Command.Flags:=WINDOWS_MOUSEEVENTF_LEFTUP;Sender.SendCommand(Command);Pump;
end;
var I:TWindowsSessionIndicator;Probe:TProbe;Sender:IWindowsInputSender;
  ClassInfo:TWndClassExW;Under:HWND;Bounds:TRect;Point,Original:TPoint;Cookie:WPARAM;
begin
  Check((GetAsyncKeyState(VK_LBUTTON) and $8000)=0,'Release the mouse button before this fixture');
  GetCursorPos(Original);Probe:=TProbe.Create;I:=TWindowsSessionIndicator.Create;Under:=0;
  ClassInfo:=Default(TWndClassExW);ClassInfo.cbSize:=SizeOf(ClassInfo);
  ClassInfo.hInstance:=HInstance;ClassInfo.lpfnWndProc:=@FixtureProc;
  ClassInfo.lpszClassName:='LetsAssistBannerClickFixture';
  Check(RegisterClassExW(ClassInfo)<>0,'Cannot register fixture');
  try
    I.OnControlToggleRequested:=@Probe.Click;I.Update(True,True,True);
    GetWindowRect(I.Handle,Bounds);
    Under:=CreateWindowExW(WS_EX_TOPMOST or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW,
      ClassInfo.lpszClassName,'Synthetic click target',WS_POPUP or WS_VISIBLE,
      Bounds.Left,Bounds.Top,Bounds.Right-Bounds.Left,Bounds.Bottom-Bounds.Top,0,0,HInstance,nil);
    Check(Under<>0,'Cannot create underlying fixture');
    SetWindowPos(Under,I.Handle,0,0,0,0,SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
    Point:=Types.Point((Bounds.Left+Bounds.Right) div 2,(Bounds.Top+Bounds.Bottom) div 2);
    SetCursorPos(Point.X,Point.Y);Sender:=TWindowsSendInputSender.Create;
    RemoteClick(Sender);
    Check((UnderlyingClicks=1) and (Probe.Count=0),'SendInput did not bypass the banner');
    Check(I.LocalInput.FilterMouse(WM_LBUTTONDOWN,Point,False),'Local press not consumed');
    RemoteClick(Sender); { Must not complete or clear the physical local gesture. }
    Check((UnderlyingClicks=2) and (Probe.Count=0),'Mixed remote input activated local banner');
    Check(I.LocalInput.FilterMouse(WM_LBUTTONUP,Point,False),'Local release not consumed');Pump;
    Check((Probe.Count=1) and (UnderlyingClicks=2),'Local click did not act exclusively on banner');
    I.Update(True,True,False,True);RemoteClick(Sender);
    Check((UnderlyingClicks=3) and (Probe.Count=1),'Remote input resumed suspended control');
    Check(I.LocalInput.FilterMouse(WM_LBUTTONDOWN,Point,False),'Local resume press');
    Check(I.LocalInput.FilterMouse(WM_LBUTTONUP,Point,False),'Local resume release');Pump;
    Check(Probe.Count=2,'Local resume failed');
    I.Update(True,True,True);
    Check(I.LocalInput.FilterMouse(WM_LBUTTONDOWN,Point,False),'Local old-session press');
    Check(I.LocalInput.FilterMouse(WM_LBUTTONUP,Point,False),'Local old-session release');
    I.Hide;I.Update(True,True,True);Pump;
    Check(Probe.Count=2,'Queued click from old session affected reconnect');
    I.Update(True,True,False);RemoteClick(Sender);
    Check((UnderlyingClicks=4) and (Probe.Count=2),'View-only banner consumed a remote click');
    Cookie:=0;SendMessage(I.Handle,WM_LOCAL_BANNER_CLICK,Cookie,0);
    Check(Probe.Count=2,'Passive banner accepted a toggle');
    WriteLn('PASS real SendInput: underlying clicks, remote bypass, local stop/resume, mixed gestures, reconnect, passive banner');
  finally
    Sender:=nil;I.Free;
    if Under<>0 then DestroyWindow(Under);
    UnregisterClassW(ClassInfo.lpszClassName,HInstance);
    SetCursorPos(Original.X,Original.Y);Probe.Free;
  end;
end.
