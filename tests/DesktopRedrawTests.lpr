program DesktopRedrawTests;
{$mode objfpc}{$H+}
uses Windows, SysUtils, LetsAssistCaptureIntf, WindowsDesktopRedraw;
var Paints,ItemCount,ItemRedraws:Integer;FirstItem,LastItem:PtrInt;RejectRedraw:Boolean;
function WindowProc(Wnd:HWND; Msg:UINT; W:WPARAM; L:LPARAM):LRESULT;stdcall;
var P:TPaintStruct;
begin
  if Msg=$1004 then Exit(ItemCount);
  if Msg=$1015 then begin
    Inc(ItemRedraws);FirstItem:=W;LastItem:=L;
    if RejectRedraw then Exit(0) else Exit(1);
  end;
  if Msg=WM_PAINT then begin
    BeginPaint(Wnd,P);Inc(Paints);EndPaint(Wnd,P);Exit(0);
  end;
  Result:=DefWindowProcW(Wnd,Msg,W,L);
end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
var C:TWndClassW; Top,Child:HWND; M:TMsg; Gate:ICaptureStartupGate;
  Before:Integer; Deadline:QWord;
  Count:Cardinal;Details:ICaptureStartupDiagnostics;
begin
  C:=Default(TWndClassW);C.lpfnWndProc:=@WindowProc;
  C.hInstance:=HInstance;C.lpszClassName:='LetsAssistRedrawFixture';
  Check(RegisterClassW(C)<>0,'RegisterClass failed');
  Top:=CreateWindowExW(WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE,C.lpszClassName,
    'LetsAssist redraw test',WS_POPUP or WS_CLIPCHILDREN,10,10,80,40,0,0,HInstance,nil);
  Check(Top<>0,'Top-level window failed');
  try
    Child:=CreateWindowExW(0,C.lpszClassName,'',WS_CHILD or WS_VISIBLE,
      0,0,60,30,Top,0,HInstance,nil);
    Check(Child<>0,'Child window failed');
    ItemCount:=3;
    Check(RedrawListViewItems(Child,GetTickCount64+200,Count) and
      (Count=3) and (ItemRedraws=1) and (FirstItem=0) and (LastItem=2),
      'List-view redraw did not cover the entire item range');
    ItemCount:=0;
    Check(RedrawListViewItems(Child,GetTickCount64+200,Count) and
      (Count=0) and (ItemRedraws=1),'Empty icon list caused an invalid redraw');
    ItemCount:=3;RejectRedraw:=True;
    Check(not RedrawListViewItems(Child,GetTickCount64+200,Count),'Refused redraw was reported as accepted');
    Before:=ItemRedraws;
    Check(not RedrawListViewItems(Child,GetTickCount64,Count) and
      (ItemRedraws=Before),'Expired deadline still sent icon messages');
    ItemCount:=-1;
    Check(not RedrawListViewItems(Child,GetTickCount64+200,Count),'Invalid icon count was accepted');
    RejectRedraw:=False;
    WriteLn('PASS icon refresh: full range, empty list, refusal, expired budget, invalid count.');
    ShowWindow(Top,SW_SHOWNOACTIVATE);
    RedrawWindow(Top,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    Before:=Paints;
    Gate:=RequestWindowsDesktopRedraw;
    Check(Supports(Gate,ICaptureStartupDiagnostics,Details),'Missing redraw diagnostics');
    WriteLn(Details.Description);
    Check(not Gate.Ready,'Startup gate skipped initial settling');
    Check(GetUpdateRect(Child,nil,False),'Child was not invalidated');
    Deadline:=GetTickCount64+1000;
    repeat
      while PeekMessageW(M,0,0,0,PM_REMOVE) do begin
        TranslateMessage(M);DispatchMessageW(M);
      end;
      if (Paints>Before) and not GetUpdateRect(Child,nil,False) then Break;
      Sleep(5);
    until GetTickCount64>=Deadline;
    Check((Paints>Before) and not GetUpdateRect(Child,nil,False),
      'Native child was not repainted without mouse interaction');
    DestroyWindow(Top);Top:=0;
    { A destroyed target must never leave the startup gate waiting forever. }
    repeat
      if Gate.Ready then Break;
      Sleep(10);
    until GetTickCount64>=Deadline;
    WriteLn('PASS native redraw: visible child invalidated and painted without mouse input; desktop ready=',Gate.Ready);
  finally if Top<>0 then DestroyWindow(Top);UnregisterClassW(C.lpszClassName,HInstance);end;
end.
