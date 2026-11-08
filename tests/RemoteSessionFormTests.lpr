program RemoteSessionFormTests;

{$mode objfpc}{$H+}
{$R RemoteSessionFormTests.rc}

uses
  Classes,
  Interfaces,
  Controls,
  ExtCtrls,
  Forms,
  Graphics,
  LCLType,
  ComCtrls, LMessages,
  LetsAssistCursorProtocol, GuiRemoteCursor, WindowsRemoteCursorOverlay,
  LetsAssistStrings,
  LetsAssistSettingsStore, LetsAssistLogPaths,
  LetsAssistRemoteInputCoordinates,
  LetsAssistViewerCursorSync,
  LetsAssistDisplayModes,
  LetsAssistWindowGeometry,
  Math,
  Types,
  RemoteSessionForm,
  SysUtils,
  Windows;

type
  TCursorViewer=class(TRemoteSessionForm)
    public
    NativePointer:Boolean;
    PointerPosition:TPoint;
    Warps:Integer;
    protected
      function LocalPointerPosition:TPoint;override;
      function SetLocalPointerPosition(const P:TPoint):Boolean;override;
  end;
  TPointerProbe=class
    Moves,Hovers,Downs,Ups:Integer;
    procedure Down(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure Up(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure Move(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure Enter(Sender:TObject);
  end;
function TCursorViewer.LocalPointerPosition:TPoint;
begin if NativePointer then Result:=inherited LocalPointerPosition else Result:=PointerPosition;end;
function TCursorViewer.SetLocalPointerPosition(const P:TPoint):Boolean;
begin
  if NativePointer then Result:=inherited SetLocalPointerPosition(P) else begin PointerPosition:=P;Result:=True;end;
  if Result then Inc(Warps);
end;
procedure TPointerProbe.Down(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin Inc(Downs);end;
procedure TPointerProbe.Up(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin Inc(Ups);end;
procedure TPointerProbe.Move(Sender:TObject;Shift:TShiftState;X,Y:Integer);
begin Inc(Moves);end;
procedure TPointerProbe.Enter(Sender:TObject);
begin Inc(Hovers);end;

function GetLayeredWindowAttributes(Wnd:HWND; Key:Pointer; Alpha:Pointer; Flags:Pointer):BOOL;stdcall;
  external 'user32.dll';

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckMonitorClickForwarding;
var Viewer:TCursorViewer;Picture:Graphics.TBitmap;Probe:TPointerProbe;
begin
 Viewer:=TCursorViewer.Create(nil);Picture:=Graphics.TBitmap.Create;Probe:=TPointerProbe.Create;
 try
  Picture.SetSize(1280,720);Viewer.SetVideoPicture(Picture,'Monitor click fixture',True);
  Viewer.ShowRemoteWindow;Application.ProcessMessages;
  Viewer.SetControlState(True,False,True);
  Viewer.QualityMonitorPanel.Visible:=True;Viewer.QualityMonitorPanel.SetBounds(40,50,220,150);
  Viewer.OnRemoteMouseDown:=@Probe.Down;Viewer.OnRemoteMouseUp:=@Probe.Up;
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check(Probe.Downs=0,'Monitor sent click before release');
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check((Probe.Downs=1) and (Probe.Ups=1),'Single monitor click was lost');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssDouble],5,5);
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorNames,mbLeft,[],5,5);
  Check((Probe.Downs=2) and (Probe.Ups=2),'Double monitor click second pair was lost');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],30,30);
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],30,30);
  Check(Probe.Downs=2,'Local monitor drag leaked a remote click');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Viewer.FormDeactivate(nil);Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check(Probe.Downs=2,'Canceled monitor click was sent');
 finally Viewer.Free;Picture.Free;Probe.Free;end;
 WriteLn('PASS monitor click/double click forwarding, drag and cancellation');
end;
procedure CheckCursorSynchronization;
var Viewer:TCursorViewer;Picture:Graphics.TBitmap;Probe:TPointerProbe;
  State,Previous:TRemoteCursorState;P,Expected,SavedPointer:TPoint;L,T,W,H,Before,Mode:Integer;
  BeforeHover:Integer;
  MonitorBounds:TRect;
  procedure RemoteMoveTo(const Target:TPoint);
  begin
    State.NormalizedX:=Round(Int64(Target.X-L)*65535/(W-1));
    State.NormalizedY:=Round(Int64(Target.Y-T)*65535/(H-1));
    Viewer.SetRemoteCursorState(State);
  end;
begin
  Previous:=Default(TRemoteCursorState);State:=Previous;
  State.Visible:=True;State.NormalizedX:=2000;
  Check(not ShouldFollowRemoteCursor(State,Previous,False,0,1000,0,0),'First report must not move local cursor');
  Check(not ShouldFollowRemoteCursor(State,Previous,True,1000,1200,0,0),'Local echo grace missing');
  Check(not ShouldFollowRemoteCursor(State,Previous,True,1000,999,0,0),'Clock rollback bypassed echo grace');
  Check(not ShouldFollowRemoteCursor(State,Previous,True,1000,1400,2001,0),'Local position tolerance missing');
  Check(ShouldFollowRemoteCursor(State,Previous,True,1000,1400,1000,0),'Independent remote movement filtered out');
  GetCursorPos(SavedPointer);
  Viewer:=TCursorViewer.Create(nil);Picture:=Graphics.TBitmap.Create;Probe:=TPointerProbe.Create;
  try
    Picture.SetSize(1280,720);Viewer.SetVideoPicture(Picture,'Cursor synchronization',True);
    Viewer.ShowRemoteWindow;Viewer.BringToFront;Application.ProcessMessages;
    Viewer.OnRemoteMouseMove:=@Probe.Move;
    Viewer.ButtonActions.OnMouseEnter:=@Probe.Enter;
    for Mode:=0 to 1 do begin
      if Mode=1 then begin Viewer.ButtonFullScreen.Click;Application.ProcessMessages;end;
      if not Viewer.ToolbarPanel.Visible then Viewer.CollapseButton.Click;
      Viewer.SetControlState(False,False,True);Viewer.ActivateLocalCursorPresentation;
      CalculatePreviewDisplayRect(Viewer.PanelVideo.Width,Viewer.PanelVideo.Height,
        Viewer.VideoWidth,Viewer.VideoHeight,L,T,W,H);
      Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Types.Point(L+W div 3,T+H div 2));
      State:=Default(TRemoteCursorState);State.Visible:=True;State.Shape:=rcsHand;
      State.Width:=32;State.Height:=32;State.NormalizedX:=1000;State.NormalizedY:=1000;
      Viewer.SetRemoteCursorState(State);Before:=Viewer.Warps;
      Probe.Moves:=0;
      P:=Types.Point(L+W div 2,T+H div 2);RemoteMoveTo(P);
      Expected:=Viewer.PanelVideo.ClientToScreen(Types.Point(
        L+Round(Int64(State.NormalizedX)*(W-1)/65535),T+Round(Int64(State.NormalizedY)*(H-1)/65535)));
      Check((Viewer.Warps=Before+1) and (Viewer.PointerPosition=Expected),'Windows did not follow assisted motion');
      Viewer.SetRemoteCursorState(State);Check(Viewer.Warps=Before+1,'Duplicate cursor position warped');
      Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Types.Point(-5,-5));
      Inc(State.NormalizedX);Viewer.SetRemoteCursorState(State);
      Check(Viewer.Warps=Before+1,'Remote update stole pointer outside viewer');
      Viewer.PointerPosition:=Expected;
      { Leaving the viewer can clear native replicated-pointer state. Re-enter
        with a fresh remote report before testing suppression of its echo. }
      Inc(P.X,20);RemoteMoveTo(P);
      Check(Viewer.Warps=Before+2,'Remote cursor did not resume after re-entry');
      Inc(Before);
      SendMessage(Viewer.PanelVideo.Handle,WM_MOUSEMOVE,0,MAKELPARAM(P.X,P.Y));
      Check(Probe.Moves=0,'Replicated movement echoed to assisted peer');
      P:=Types.Point(Viewer.ToolbarPanel.Left+Viewer.ToolbarPanel.Width div 2,Max(T,Viewer.ToolbarPanel.Top)+5);
      BeforeHover:=Probe.Hovers;
      RemoteMoveTo(P);
      Check(Viewer.Warps=Before+2,'Remote cursor stopped at expanded toolbar');
      SendMessage(Viewer.ControlToolbar.Handle,WM_MOUSEMOVE,0,MAKELPARAM(10,5));
      Check(Probe.Hovers=BeforeHover,'Remote cursor activated toolbar hover');
      Check(Probe.Moves=0,'Remote toolbar movement echoed');
      Inc(P.X,20);RemoteMoveTo(P);Check(Viewer.Warps=Before+3,'Remote cursor could not traverse toolbar');
      { A local click at the replicated position still belongs to the toolbar. }
      Viewer.LocalToolbarMouseDown(Viewer.ControlToolbar,mbLeft,[],10,5);
      Inc(P.X,20);RemoteMoveTo(P);Check(Viewer.Warps=Before+3,'Remote cursor stole local toolbar input');
      Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Types.Point(L+W div 3,T+H div 2));
      Viewer.ImageRemoteVideoMouseMove(Viewer.PanelVideo,[],L+W div 3,T+H div 2);
      Check(Probe.Moves=1,'Local video movement did not resume immediately');
      P:=Types.Point(L+W div 2,T+H div 2);RemoteMoveTo(P);
      Check(Viewer.Warps=Before+3,'Recent local input echoed back as a warp');
      Sleep(310);Inc(P.X,30);RemoteMoveTo(P);Check(Viewer.Warps=Before+4,'Remote movement did not resume after local input');
      Viewer.CollapseButton.Click;Application.ProcessMessages;
      P:=Types.Point(Viewer.CollapseTabPanel.Left+Viewer.CollapseTabPanel.Width div 2,Max(T,Viewer.CollapseTabPanel.Top)+3);
      RemoteMoveTo(P);Check(Viewer.Warps=Before+5,'Remote cursor stopped at collapsed toolbar tab');
      Viewer.SetControlState(True,False,False);Inc(P.X,2);RemoteMoveTo(P);
      Check(Viewer.Warps=Before+5,'View-only state warped local cursor');
      Viewer.QualityMonitorItem.Checked:=True;Viewer.FormResize(nil);Application.ProcessMessages;
      Viewer.SetControlState(False,False,True);Viewer.ActivateLocalCursorPresentation;
      Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Types.Point(L+W div 3,T+H div 2));
      Before:=Viewer.Warps;Probe.Moves:=0;MonitorBounds:=Viewer.QualityMonitorPanel.BoundsRect;
      State.Shape:=rcsIBeam;
      P:=Types.Point(MonitorBounds.Left+MonitorBounds.Width div 2,MonitorBounds.Top+MonitorBounds.Height div 2);
      RemoteMoveTo(P);
      Check(Viewer.Warps=Before+1,'Remote cursor stopped at Session monitor');
      Check((Viewer.QualityMonitorPanel.Cursor=crIBeam) and
        (Viewer.QualityMonitorNames.Cursor=crIBeam) and (Viewer.QualityMonitorValues.Cursor=crIBeam),
        'Monitor drag cursor replaced replicated pointer');
      SendMessage(Viewer.QualityMonitorPanel.Handle,WM_MOUSEMOVE,MK_LBUTTON,MAKELPARAM(10,10));
      Check((Probe.Moves=0) and (GetCaptureControl<>Viewer.QualityMonitorPanel) and
        EqualRect(MonitorBounds,Viewer.QualityMonitorPanel.BoundsRect),'Replicated monitor event dragged or echoed');
      Inc(P.X,20);RemoteMoveTo(P);Check(Viewer.Warps=Before+2,'Remote cursor could not cross Session monitor');
      SendMessage(Viewer.QualityMonitorPanel.Handle,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(5,5));
      Check((GetCaptureControl=Viewer.QualityMonitorPanel) and (Viewer.QualityMonitorPanel.Cursor=crSizeAll),
        'Local monitor click failed to restore dragging');
      Inc(P.X,20);RemoteMoveTo(P);Check(Viewer.Warps=Before+2,'Remote cursor stole local monitor input');
      Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],5,5);
      Viewer.QualityMonitorItem.Checked:=False;Viewer.FormResize(nil);
      { Restore view-only before changing window mode. Otherwise the real
        resize mouse messages enter the synthetic fixture's echo grace. }
      Viewer.SetControlState(True,False,False);
      Probe.Moves:=0;
    end;
    Viewer.BeginSessionClose;Before:=Viewer.Warps;Inc(State.NormalizedX);Viewer.SetRemoteCursorState(State);
    Check(Viewer.Warps=Before,'Closing viewer accepted remote cursor movement');
    { Exercise actual SetCursorPos and queued Win32 messages, with no network
      peer and no injected click. Restore the user's pointer in finally. }
    Viewer.ShowRemoteWindow;Viewer.NativePointer:=True;
    if not Viewer.ToolbarPanel.Visible then Viewer.CollapseButton.Click;
    Viewer.SetControlState(False,False,True);Viewer.ActivateLocalCursorPresentation;
    CalculatePreviewDisplayRect(Viewer.PanelVideo.Width,Viewer.PanelVideo.Height,
      Viewer.VideoWidth,Viewer.VideoHeight,L,T,W,H);
    P:=Types.Point(L+W div 3,T+H div 2);Expected:=Viewer.PanelVideo.ClientToScreen(P);
    Windows.SetCursorPos(Expected.X,Expected.Y);Sleep(30);Application.ProcessMessages;Sleep(350);
    Probe.Moves:=0;Before:=Viewer.Warps;
    P:=Viewer.PanelVideo.ScreenToClient(Viewer.ButtonActions.ClientToScreen(Types.Point(Viewer.ButtonActions.Width div 2,5)));
    P.Y:=Max(T,P.Y)+5;
    Viewer.ButtonActions.Perform(CM_MOUSELEAVE,0,0);
    Probe.Hovers:=0;
    RemoteMoveTo(P);Sleep(30);Application.ProcessMessages;
    GetCursorPos(Expected);
    Check((Viewer.Warps=Before+1) and (Expected=Viewer.PanelVideo.ClientToScreen(P)),
      'Actual native cursor did not traverse toolbar');
    Check(Probe.Moves=0,'Actual native cursor warp echoed remote input');
    Check(Probe.Hovers=0,
      'Actual remote warp activated native toolbar hover');
    Inc(P.X,20);RemoteMoveTo(P);Sleep(30);Application.ProcessMessages;
    Check((Viewer.Warps=Before+2) and (Probe.Moves=0),'Actual native toolbar motion stalled or echoed');
    Viewer.QualityMonitorItem.Checked:=True;Viewer.FormResize(nil);Application.ProcessMessages;
    Viewer.QualityMonitorPanel.OnMouseEnter:=@Probe.Enter;BeforeHover:=Probe.Hovers;
    MonitorBounds:=Viewer.QualityMonitorPanel.BoundsRect;
    P:=Types.Point(MonitorBounds.Left+MonitorBounds.Width div 2,MonitorBounds.Top+MonitorBounds.Height div 2);
    RemoteMoveTo(P);Sleep(30);Application.ProcessMessages;
    Check((Viewer.Warps=Before+3) and (Probe.Moves=0) and (Probe.Hovers=BeforeHover),
      'Actual replicated monitor motion stalled, echoed or activated hover');
    Check(Windows.GetCursor=HCURSOR(Screen.Cursors[Viewer.PanelVideo.Cursor]),
      'Actual replicated monitor cursor became a drag cursor');
    SendMessage(Viewer.QualityMonitorPanel.Handle,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(5,5));
    Check(GetCaptureControl=Viewer.QualityMonitorPanel,'Actual local monitor click did not take over');
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],5,5);
    Viewer.QualityMonitorItem.Checked:=False;Viewer.FormResize(nil);
    { Return to a replicated toolbar position before the original local hover check. }
    P:=Viewer.PanelVideo.ScreenToClient(Viewer.ButtonActions.ClientToScreen(Types.Point(Viewer.ButtonActions.Width div 2,5)));
    P.Y:=Max(T,P.Y)+5;
    Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Types.Point(L+W div 3,T+H div 2));
    Windows.SetCursorPos(Viewer.PointerPosition.X,Viewer.PointerPosition.Y);
    Viewer.ActivateLocalCursorPresentation;RemoteMoveTo(P);Sleep(30);Application.ProcessMessages;
    Before:=Viewer.Warps-2;
    Inc(P.X,3);Expected:=Viewer.PanelVideo.ClientToScreen(P);
    Windows.SetCursorPos(Expected.X,Expected.Y);Sleep(30);Application.ProcessMessages;
    Check(Probe.Hovers>0,'Actual local toolbar hover did not resume');
    Inc(P.X,10);RemoteMoveTo(P);
    Check(Viewer.Warps=Before+2,'Actual remote update stole local toolbar input');
    WriteLn('PASS viewer cursor sync: Windows native and synthetic motion; toolbar/tab crossing, no hover/echo, local takeover, window/fullscreen, view-only/close guards');
  finally Viewer.Free;Windows.SetCursorPos(SavedPointer.X,SavedPointer.Y);Picture.Free;Probe.Free;end;
end;

procedure CheckQualityMonitor;
var Viewer, Reopened: TRemoteSessionForm; Picture, Shot: Graphics.TBitmap;
  SavedLocal, Fixture: string; ID: TGUID; Key: Word; Aspect: Integer;
  Alpha: Byte; Flags: DWORD; ColorKey: COLORREF; OldLeft:Integer;
  Layout:TDesktopLayout;DX,DY,DW,DH,OriginalTop:Integer;
  SavedPointer,MonitorPointer:TPoint;State:TRemoteCursorState;I:Integer;
  procedure CheckImageBounds;
  var X,Y,W,H: Integer; R: Types.TRect;
  begin
    Application.ProcessMessages;
    CalculatePreviewDisplayRect(Viewer.PanelVideo.ClientWidth,Viewer.PanelVideo.ClientHeight,
      Picture.Width,Picture.Height,X,Y,W,H);
    R := Viewer.QualityMonitorPanel.BoundsRect;
    Check((R.Left >= X) and (R.Top >= Y) and (R.Right <= X+W) and (R.Bottom <= Y+H),
      'Quality monitor extends beyond the displayed desktop');
  end;
begin
  SavedLocal := SysUtils.GetEnvironmentVariable('LOCALAPPDATA'); CreateGUID(ID);
  Fixture := GetTempDir + 'LetsAssist-quality-' + GUIDToString(ID);
  SetEnvironmentVariable('LOCALAPPDATA',PChar(Fixture));
  try
    EnableUnifiedSettings(LetsAssistDataDirectory);
    Viewer := TRemoteSessionForm.Create(nil); Picture := Graphics.TBitmap.Create;
    try
      Check(not Viewer.QualityMonitorItem.Checked, 'Quality monitor default is not off');
      Check(Viewer.QualityMonitorItem.Caption='Session monitor','Session monitor menu caption');
      Check(Pos('Proxy Assisted'+#10+'Proxy Technician',StringReplace(Viewer.QualityMonitorNames.Caption,#13,'',[rfReplaceAll]))>0,
        'Proxy roles must occupy separate rows');
      Check(Pos('Encoder'+#10+'Decoder',StringReplace(Viewer.QualityMonitorNames.Caption,#13,'',[rfReplaceAll]))>0,
        'Encoder and decoder must occupy separate rows');
      Picture.SetSize(1280,720); Picture.Canvas.Brush.Color := $706050;
      Picture.Canvas.FillRect(Types.Rect(0,0,1280,720));
      Viewer.SetVideoPicture(Picture,'Quality monitor fixture',True);
      Viewer.QualityMonitorItem.Click;
      Check(not Viewer.QualityMonitorPanel.Visible,'Startup monitor exposed provisional coordinates');
      Viewer.SetBounds(Viewer.Left,Viewer.Top,900,600);
      Application.ProcessMessages;
      Check(Viewer.QualityMonitorPanel.Visible, 'Quality monitor toggle did not show overlay');
      Check(Viewer.QualityMonitorPanel.Hint='Drag to move within the remote desktop','Monitor tooltip');
      GetCursorPos(SavedPointer);
      try
        Viewer.ShowRemoteWindow;Viewer.BringToFront;Application.ProcessMessages;
        Viewer.SetControlState(False,False,True);Viewer.ActivateLocalCursorPresentation;
        MonitorPointer:=Viewer.QualityMonitorPanel.ClientToScreen(Types.Point(8,8));
        Windows.SetCursorPos(MonitorPointer.X,MonitorPointer.Y);
        State:=Default(TRemoteCursorState);State.Width:=32;State.Height:=32;
        State.Visible:=True;State.Shape:=rcsArrow;
        for I:=1 to 12 do begin
          Inc(State.NormalizedX);Viewer.SetRemoteCursorState(State);
          Check(Windows.GetCursor=Windows.LoadCursor(0,IDC_SIZEALL),
            'Remote updates replaced monitor move cursor');
        end;
      finally Windows.SetCursorPos(SavedPointer.X,SavedPointer.Y);Viewer.SetControlState(True,False,False);end;
      CalculatePreviewDisplayRect(Viewer.PanelVideo.ClientWidth,Viewer.PanelVideo.ClientHeight,
        Picture.Width,Picture.Height,DX,DY,DW,DH);
      Layout:=Default(TDesktopLayout);Layout.Height:=720;Viewer.SetRemoteDesktopLayout(Layout);
      OriginalTop:=Viewer.QualityMonitorPanel.Top;
      Check(OriginalTop=DY+Max(4,MulDiv(12,Viewer.PixelsPerInch,96)),
        'Windows desktop with no top taskbar retained a menu-height gap');
      Layout.TopInset:=40;Viewer.SetRemoteDesktopLayout(Layout);
      Check(Viewer.QualityMonitorPanel.Top=OriginalTop+Ceil(DH*40/720),
        'Top taskbar inset was not scaled from the assisted desktop');
      Layout.TopInset:=0;Viewer.SetRemoteDesktopLayout(Layout);
      Check(Viewer.QualityMonitorPanel.Top=OriginalTop,'Bottom/side taskbar did not restore top-edge position');
      Check(FileExists(LetsAssistDataDirectory+'settings.json') and
        not FileExists(LetsAssistDataDirectory+'quality-monitor-v1.txt'), 'Quality monitor did not use JSON');
      Viewer.UpdateQualityMonitor(1000,100000,10,'H.265/HEVC','Relayed');
      Check(Pos('-- Mbps',Viewer.QualityMonitorValues.Caption) > 0, 'First monitor sample fabricated a rate');
      Viewer.UpdateQualityMonitor(2000,120000,34,'H.265/HEVC','Direct','Nostr','NO/YES','H.265 sw');
      Check(Viewer.QualityMonitorValues.Caption = '24.0'+LineEnding+'0.16 Mbps'+LineEnding+'H.265/HEVC'+LineEnding+'H.265 sw'+LineEnding+'Direct'+LineEnding+'Nostr'+LineEnding+'NO'+LineEnding+'YES', 'Quality monitor rate calculation or decoder row is wrong');
      Check(not Viewer.QualityMonitorSampleDue(2500) and Viewer.QualityMonitorSampleDue(3000),
        'Quality monitor sampling is not throttled');
      Viewer.UpdateQualityMonitor(2500,120000,34,'H.265/HEVC','Not used','LAN','NO/NO');
      Check(Pos('LAN'+LineEnding+'NO'+LineEnding+'NO',Viewer.QualityMonitorValues.Caption)>0,
        'LAN rendezvous status was not displayed');
      Application.ProcessMessages;
      Shot := Viewer.GetFormImage;
      try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../quality-monitor.bmp'); finally Shot.Free; end;
      Viewer.OverlayCollapseButton.Click;
      Check(Viewer.QualityMonitorPanel.Top >= Viewer.OverlayToolbar.Height,
        'Expanded toolbar overlaps the quality monitor');
      Check(GetLayeredWindowAttributes(Viewer.QualityMonitorPanel.Handle,@ColorKey,@Alpha,@Flags),
        'Quality monitor transparency is not active');
      Check((Alpha=195) and ((Flags and 2)<>0),'Unexpected overlay opacity');
      OldLeft:=Viewer.QualityMonitorPanel.Left;
      Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssLeft],5,5);
      Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],-10000,10000);
      Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],0,0);
      CheckImageBounds;
      Check(Viewer.QualityMonitorPanel.Left<OldLeft,'Dragging the text did not move the monitor');
      Check(GetCaptureControl<>Viewer.QualityMonitorPanel,'Dragging retained mouse capture');
      OldLeft:=Viewer.QualityMonitorPanel.Left;
      Viewer.FormResize(nil);
      Check(Viewer.QualityMonitorPanel.Left=OldLeft,'Resize reset the chosen overlay position');
      SendMessage(Viewer.QualityMonitorPanel.Handle,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(5,5));
      Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],10000,-10000);
      Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],0,0);
      CheckImageBounds;
      SendMessage(Viewer.QualityMonitorPanel.Handle,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(5,5));
      Viewer.FormDeactivate(Viewer);
      Check(GetCaptureControl<>Viewer.QualityMonitorPanel,'Deactivate retained drag capture');
      Key := VK_F11; Viewer.FormKeyDown(Viewer,Key,[]);
      Check(Viewer.QualityMonitorPanel.Left+Viewer.QualityMonitorPanel.Width <= Viewer.PanelVideo.ClientWidth,
        'Fullscreen quality monitor exceeds viewport');
      for Aspect := 0 to 3 do begin
        case Aspect of
          0: Picture.SetSize(1440,1080);
          1: Picture.SetSize(720,1280);
          2: Picture.SetSize(3440,1440);
          3: Picture.SetSize(1280,720);
        end;
        Viewer.SetVideoPicture(Picture,'Quality monitor aspect fixture',True);
        CheckImageBounds;
        Viewer.OverlayCollapseButton.Click;
        CheckImageBounds;
        Viewer.OverlayCollapseButton.Click;
        CheckImageBounds;
      end;
      Shot := Viewer.GetFormImage;
      try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../quality-monitor-fullscreen.bmp');
      finally Shot.Free; end;
      Key := VK_F11; Viewer.FormKeyDown(Viewer,Key,[]);
      CheckImageBounds;
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,Viewer.PixelsPerInch,288,0,0);
      Viewer.FormResize(nil);
      CheckImageBounds;
      Check(Viewer.QualityMonitorPanel.Top+Viewer.QualityMonitorPanel.Height <= Viewer.PanelVideo.ClientHeight,
        'Scaled monitor exceeds viewport');
      Viewer.UpdateQualityMonitor(3000,120000,34,'H.265/HEVC','Direct','Nostr','NO/YES');
      Check(Pos('0.0'+LineEnding+'0.00 Mbps',Viewer.QualityMonitorValues.Caption)=1,
        'Idle quality monitor retained stale activity');
      Viewer.UpdateQualityMonitor(4000,0,0,'H.264','Unknown');
      Check(Pos('--'+LineEnding+'-- Mbps',Viewer.QualityMonitorValues.Caption)=1, 'Reset counters caused underflow');
      Viewer.ClearVideo(True);
      Check(not Viewer.QualityMonitorPanel.Visible and not Viewer.QualityMonitorSampleDue(5000),
        'Closed session left monitor active');
      Reopened := TRemoteSessionForm.Create(nil);
      try
        Check(Reopened.QualityMonitorItem.Checked, 'Quality monitor setting was not restored');
        Check(Pos('--'+LineEnding+'-- Mbps',Reopened.QualityMonitorValues.Caption)=1,'New viewer retained session metrics');
        Reopened.QualityMonitorItem.Click;
        Check(not Reopened.QualityMonitorItem.Checked,'Monitor disable failed');
      finally Reopened.Free; end;
      Reopened := TRemoteSessionForm.Create(nil);
      try Check(not Reopened.QualityMonitorItem.Checked,'Disabled preference was not restored');
      finally Reopened.Free; end;
    finally Picture.Free; Viewer.Free; end;
  finally SetEnvironmentVariable('LOCALAPPDATA',PChar(SavedLocal)); end;
  WriteLn('PASS quality monitor: measured rates, idle/reset, JSON preference, close/reopen, fullscreen and scaling.');
end;

procedure CheckReceivedCursorImages;
var State:TRemoteCursorState;C,C2:HCURSOR;Info:TIconInfo;
  DC:HDC;Bitmap,OldBitmap:HGDIOBJ;Bounds:TRect;Color:COLORREF;
  Overlay:TWindowsRemoteCursorOverlay;
begin
  State:=Default(TRemoteCursorState);State.Width:=8;State.Height:=8;
  State.ImageWidth:=8;State.ImageHeight:=8;State.HotspotX:=1;State.HotspotY:=2;
  State.ImageHotspotX:=1;State.ImageHotspotY:=2;
  SetLength(State.ImagePixels,8*8*4);
  State.ImagePixels[6]:=255;State.ImagePixels[7]:=255; { Red at 1,0. }
  State.ImagePixels[8]:=128;State.ImagePixels[11]:=128; { Half-alpha blue at 2,0. }
  State.ImageID:=CursorImageFingerprint(State);
  C:=HCURSOR(Screen.Cursors[RemoteCursorStateToLCL(State)]);
  Check((C<>0) and (C<>Windows.LoadCursor(0,IDC_ARROW)), 'Received artwork used local arrow');
  Info:=Default(TIconInfo);Check(GetIconInfo(C,Info),'Received cursor unavailable');
  try Check((Info.xHotspot=1) and (Info.yHotspot=2),'Original hotspot lost');
  finally DeleteObject(Info.hbmColor);DeleteObject(Info.hbmMask);end;
  Inc(State.NormalizedX);
  C2:=HCURSOR(Screen.Cursors[RemoteCursorStateToLCL(State)]);
  Check(C=C2,'Position-only update rebuilt native cursor');
  DC:=CreateCompatibleDC(0);Bitmap:=CreateBitmap(8,8,1,32,nil);
  OldBitmap:=SelectObject(DC,Bitmap);
  try
    Bounds:=Types.Rect(0,0,8,8);FillRect(DC,Bounds,HBRUSH(GetStockObject(BLACK_BRUSH)));
    Check(DrawIconEx(DC,0,0,C,8,8,0,0,DI_NORMAL),'Received cursor rendering failed');
    Check(GetPixel(DC,1,0)=RGB(255,0,0),'Cursor artwork color/orientation changed');
    Color:=GetPixel(DC,2,0);
    Check((GetBValue(Color)>=62) and (GetBValue(Color)<=66),'Cursor alpha was not composited correctly');
    Overlay:=TWindowsRemoteCursorOverlay.Create;
    try
      State.Visible:=True;State.Shape:=rcsIBeam;Overlay.Show(State,C);
      SendMessage(Overlay.Handle,WM_PRINTCLIENT,WPARAM(DC),0);
      Check(GetPixel(DC,1,0)=RGB(255,0,0),'Overlay recolored original assisted cursor artwork');
    finally Overlay.Free;end;
  finally SelectObject(DC,OldBitmap);DeleteObject(Bitmap);DeleteDC(DC);end;
  WriteLn('Received cursor artwork, color, alpha, hotspot and position cache: OK');
end;

type
  { Records that closing the viewer asked for the session to end. }
  TDisconnectWatcher = class
  public
    Requests: Integer;
    procedure Handle(ASender: TObject);
  end;

procedure TDisconnectWatcher.Handle(ASender: TObject);
begin
  Inc(Requests);
end;

{ The main window steps aside while a session is on. Two things must hold.

  The viewer must not go with it: on Windows a minimised window takes its
  owned windows down too, and now that the main window owns the taskbar
  button the viewer is one of the windows it owns. What keeps it up is
  ShowInTaskBar on its own form file - which was not true a release ago, when
  turning that off changed nothing, and is why this is worth a test rather
  than a remark.

  And it must go to the taskbar button. A window with no button of its own
  minimises instead into the old-style caption stub Windows parks at the
  bottom left of the desktop, which is where both of these windows went for
  one release: a strip of title bar left sitting above the taskbar for the
  length of the session. A window minimised properly reports an off-screen
  rectangle; the stub reports real desktop coordinates, which is what makes
  the difference measurable here rather than only visible to somebody looking
  at the screen.

  MainFormOnTaskBar is set the way the application sets it. That mirrors the
  program file rather than reading it, so this pins what the LCL does with the
  setting and not the fact that the setting is made - removing that line from
  LetsAssist.lpr would bring the stub back with every test still passing. }
procedure CheckViewerSurvivesMinimisedMain;
var
  Bounds: TRect;
  Main: TForm;
  Viewer: TRemoteSessionForm;
begin
  Application.MainFormOnTaskBar := True;
  { Created the way the application creates its own, so that this form is the
    main one as far as the LCL is concerned - which is the whole point of the
    question being asked. It belongs to the Application and is not freed
    here. }
  Main := nil;
  Application.CreateForm(TForm, Main);
  Main.Show;
  Application.ProcessMessages;
  Viewer := TRemoteSessionForm.Create(Main);
  try
    if Viewer.VideoWidth = 0 then Viewer.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    Viewer.ShowRemoteWindow;
    Application.ProcessMessages;
    Main.WindowState := wsMinimized;
    Application.ProcessMessages;
    Check(IsIconic(Main.Handle), 'The main window did not minimise');
    GetWindowRect(Main.Handle, Bounds);
    Check((Bounds.Left <= -30000) and (Bounds.Top <= -30000),
      Format('The main window minimised to a stub on the desktop at %d,%d ' +
        'instead of to its taskbar button', [Bounds.Left, Bounds.Top]));
    Check(Viewer.Visible and IsWindowVisible(Viewer.Handle) and
      not IsIconic(Viewer.Handle),
      'Minimising the main window took the remote session window with it');
    Main.WindowState := wsNormal;
    Application.ProcessMessages;
    Check(not IsIconic(Main.Handle) and IsWindowVisible(Main.Handle),
      'The main window did not come back');
  finally
    Viewer.Free;
  end;
  Main.Hide;
end;

procedure CheckWindowAspect;
const Widths: array[0..3] of Integer = (1920, 1920, 1080, 3440);
  Heights: array[0..3] of Integer = (1080, 1200, 1920, 1440);
var Viewer: TRemoteSessionForm; I, Edge, CX, CY: Integer; R, Work, Before, NativeClient: TRect; Stage: string;
  procedure Aspect;
  begin
    Check(Abs(Int64(Viewer.PanelVideo.Width) * Heights[I] -
      Int64(Viewer.PanelVideo.Height) * Widths[I]) <= Max(Widths[I], Heights[I]),
      Format('Viewer has letterbox space at %s: %dx%d for %dx%d outer=%dx%d client=%dx%d status=%d',
        [Stage, Viewer.PanelVideo.Width, Viewer.PanelVideo.Height, Widths[I], Heights[I], Viewer.Width, Viewer.Height, Viewer.ClientWidth, Viewer.ClientHeight, Viewer.StatusBar.Height]));
  end;
begin
  Viewer := TRemoteSessionForm.Create(nil);
  try
    if Viewer.VideoWidth = 0 then Viewer.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    Viewer.ShowRemoteWindow;
    for I := 0 to High(Widths) do
    begin
      Stage := 'new dimensions';
      Viewer.ObserveDirectVideoFrame(Widths[I], Heights[I], 'Geometry test', False);
      Application.ProcessMessages; Aspect;
      Before := Viewer.BoundsRect;
      Viewer.ObserveDirectVideoFrame(Widths[I], Heights[I], 'Next frame', False);
      Check(EqualRect(Before, Viewer.BoundsRect), 'An unchanged frame resized the window');
      for Edge := 1 to 8 do
      begin
        Stage := 'edge ' + IntToStr(Edge);
        Windows.GetWindowRect(Viewer.Handle, R);
        Windows.GetClientRect(Viewer.Handle, NativeClient);
        CX := R.Right - R.Left - NativeClient.Right;
        CY := R.Bottom - R.Top - NativeClient.Bottom + Viewer.StatusBar.Height;
        R.Right := R.Left + 600; R.Bottom := R.Top + 430;
        SendMessage(Viewer.Handle, WM_SIZING, Edge, LPARAM(@R));
        Check(Abs(Int64(R.Right - R.Left - CX) * Heights[I] -
          Int64(R.Bottom - R.Top - CY) * Widths[I]) <=
          Max(Widths[I], Heights[I]), 'Native sizing proposal lost the video aspect ratio');
        Windows.MoveWindow(Viewer.Handle, R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top, True);
        Application.ProcessMessages; Aspect;
      end;
      Stage := 'fullscreen';
      Viewer.ButtonFullScreen.Click; Application.ProcessMessages;
      Viewer.ButtonFullScreen.Click; Application.ProcessMessages; Aspect;
      Stage := 'maximize';
      Viewer.WindowState := wsMaximized; Application.ProcessMessages; Aspect;
      Work := Viewer.Monitor.WorkareaRect;
      Check((Viewer.Width <= Work.Right - Work.Left) and
        (Viewer.Height <= Work.Bottom - Work.Top), 'Viewer exceeds monitor work area');
      Windows.GetWindowRect(Viewer.Handle, R);
      Check((R.Left >= Work.Left) and (R.Top >= Work.Top) and
        (R.Right <= Work.Right) and (R.Bottom <= Work.Bottom),
        'Native viewer frame exceeds monitor work area');
    end;
    { Nonprimary origins, restricted work areas and large scaled chrome. }
    Work := Types.Rect(-1280, 100, 0, 780);
    R := FitWindowBounds(Types.Rect(-1500, 0, 1000, 2000), Work, 48, 186, 1920, 1080);
    Check((R.Left >= Work.Left) and (R.Top >= Work.Top) and
      (R.Right <= Work.Right) and (R.Bottom <= Work.Bottom), 'Scaled fit escapes secondary work area');
  finally Viewer.Free; end;
  WriteLn('Viewer aspect ratios, eight resize edges, fullscreen return and work-area fit: OK');
end;

procedure Run;
var
  Bitmap: Graphics.TBitmap;
  CursorState: TRemoteCursorState;
  RemoteForm: TRemoteSessionForm;
  Watcher: TDisconnectWatcher;
  FramePixels: TBytes;
  ToggleKey: Word;
  BeforePointer, AfterPointer: TPoint;
begin
  Application.Initialize;
  Bitmap := Graphics.TBitmap.Create;
  RemoteForm := TRemoteSessionForm.Create(nil);
  try
    Check(not RemoteForm.Visible,
      'Remote session window was visible before receiving video');
    Bitmap.SetSize(1280, 720);
    RemoteForm.SetVideoPicture(Bitmap, 'Remote session test', False);
    Check((RemoteForm.ImageRemoteVideo.Picture.Width = 1280) and
      (RemoteForm.ImageRemoteVideo.Picture.Height = 720),
      'Remote session window did not retain the video dimensions');
    Check((RemoteForm.ImageRemoteVideo.AntialiasingMode = amOn) and
      RemoteForm.ImageRemoteVideo.Center and
      RemoteForm.ImageRemoteVideo.Proportional and
      RemoteForm.ImageRemoteVideo.Stretch,
      'Remote session window did not preserve high-quality proportional presentation');
    Check(RemoteForm.LabelSessionState.Caption = 'Remote session test',
      'Remote session window did not apply its status');
    CursorState := Default(TRemoteCursorState);
    CursorState.Visible := True;
    CursorState.Shape := rcsArrow;
    CursorState.Width := 32;
    CursorState.Height := 32;
    RemoteForm.SetRemoteCursorState(CursorState);
    RemoteForm.SetControlState(True, False, False);
    RemoteForm.SetControlState(False, True, False);
    RemoteForm.SetControlState(False, False, True);
    GetCursorPos(BeforePointer);
    RemoteForm.ImageRemoteVideoMouseMove(RemoteForm.PanelVideo, [],
      RemoteForm.PanelVideo.Width div 2, RemoteForm.PanelVideo.Height div 2);
    GetCursorPos(AfterPointer);
    Check((BeforePointer.X = AfterPointer.X) and (BeforePointer.Y = AfterPointer.Y),
      'Entering the remote image moved the local pointer');
    Check(RemoteForm.ImageRemoteVideo.Cursor = crArrow,
      'Local pointer was hidden before the first click');
    CursorState.NormalizedX := 1024;
    CursorState.NormalizedY := 2048;
    CursorState.Shape := rcsHand;
    RemoteForm.SetRemoteCursorState(CursorState);
    RemoteForm.ActivateLocalCursorPresentation;
    Check(RemoteForm.ImageRemoteVideo.Cursor = crHandPoint,
      'Native local cursor presentation did not follow the remote shape');
    Check(RemoteForm.Cursor = crDefault,
      'Remote cursor leaked onto the viewer chrome');
    RemoteForm.ClearLocalCursorPresentation;
    RemoteForm.BeginSessionClose;
    RemoteForm.Hide;
    Windows.SetCursor(Windows.LoadCursor(0, IDC_HAND));
    RemoteForm.ClearLocalCursorPresentation;
    Check(Windows.GetCursor = Windows.LoadCursor(0, IDC_HAND),
      'Hidden viewer overwrote the cursor of another control');
    RemoteForm.SetRemoteCursorState(CursorState);
    Check(not RemoteForm.RemoteCursorOverlayVisible,
      'A late cursor report exposed the remote cursor during teardown');
    if RemoteForm.VideoWidth = 0 then RemoteForm.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    RemoteForm.ShowRemoteWindow;
    RemoteForm.ButtonFullScreen.Click;
    Check((RemoteForm.BorderStyle = bsNone) and
      (RemoteForm.ButtonFullScreen.Caption = StrViewerWindow),
      'Remote session window did not enter full screen');
    RemoteForm.ButtonFullScreen.Click;
    Check((RemoteForm.BorderStyle = bsSizeable) and
      (RemoteForm.ButtonFullScreen.Caption = StrViewerFullScreen),
      'Remote session window did not restore its windowed state');
    { A Remote Desktop session sends every present through GDI, so the D3D11
      presenter is switched off there and the picture travels the GUI path
      instead. Once disabled, neither the surface handoff nor the pixel one
      may quietly rebuild it: both create the presenter lazily, and either
      would put the emulated swap chain straight back in the way. Both must
      decline so the caller falls through to SetVideoImage. }
    SetLength(FramePixels, 64 * 64 * 4);
    FillChar(FramePixels[0], Length(FramePixels), $40);
    Check(RemoteForm.SetVideoPixels(FramePixels, 64, 64, 64 * 4, 'test',
      False),
      'The D3D11 presenter refused a valid frame before being disabled, so ' +
      'the check below would pass for the wrong reason');
    RemoteForm.DisableDirectPresentation;
    Check(not RemoteForm.SetVideoPixels(FramePixels, 64, 64, 64 * 4, 'test',
      False),
      'Pixel presentation rebuilt the D3D11 presenter after being disabled');
    Check(not RemoteForm.SetVideoSurface(nil, 2304, 1440, 'test', False),
      'Direct surface presentation was accepted after being disabled');

    { F11 toggles locally and must not reach the assisted machine.
      The integration-specific suite also verifies that F13 no longer toggles. }
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsNone,
      'F11 did not enter full screen');
    Check(ToggleKey = 0,
      'F11 was forwarded to the assisted machine instead of being consumed');
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsSizeable,
      'F11 did not leave full screen');
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsNone,
      'F11 failed to enter full screen a second time');
    ToggleKey := VK_F11;
    RemoteForm.FormKeyDown(nil, ToggleKey, []);
    Check(RemoteForm.BorderStyle = bsSizeable,
      'F11 did not leave full screen');
    { The remote desktop owns the window: nothing is docked permanently above
      the picture, the status line sits at the bottom, and the actions float
      over the video behind a tab that hides them. }
    Check(not Assigned(RemoteForm.FindComponent('PanelToolbar')),
      'The designed toolbar strip still takes a band off the top of the video');
    Check(RemoteForm.PanelVideo.Align = alClient,
      'The video panel no longer fills the window');
    Check(Assigned(RemoteForm.StatusBar) and
      (RemoteForm.StatusBar.Align = alBottom) and
      (RemoteForm.LabelSessionState.Parent = RemoteForm.StatusBar),
      'The session status is not shown in a status bar at the bottom');
    Check(Assigned(RemoteForm.OverlayToolbar) and
      (RemoteForm.ButtonFullScreen.Parent = RemoteForm.ControlToolbar) and
      (RemoteForm.ButtonClose.Parent = RemoteForm.ControlToolbar),
      'The session actions were not moved onto the floating toolbar');
    Check(RemoteForm.OverlayToolbar.Parent = RemoteForm.PanelVideo,
      'The floating toolbar does not sit over the video');
    Check(not Assigned(RemoteForm.FindComponent('ButtonRequestKeyFrame')),
      'The bench key-frame command is still on the operator toolbar');
    { Control is asked for by the session the moment the viewer opens. An
      action that repeats what has already happened is one more thing over the
      picture for the operator to read and decide about. }
    Check(not Assigned(RemoteForm.FindComponent('ButtonStopControl')),
      'The control action is still on the operator toolbar');
    Check(RemoteForm.ButtonClose.Left < RemoteForm.OverlayToolbar.Width,
      'The toolbar is wider than the actions left on it');
    Check((RemoteForm.ButtonFullScreen.Index < RemoteForm.ButtonFiles.Index) and
      (RemoteForm.ButtonFiles.Index < RemoteForm.ButtonActions.Index) and
      (RemoteForm.ButtonActions.Index < RemoteForm.ButtonDisplay.Index) and
      (RemoteForm.ButtonDisplay.Index + 1 = RemoteForm.ButtonClose.Index),
      'Toolbar actions have the wrong order');
    { A pair, not two buttons that happen to be next to each other. Sized to
      their own captions they came out different lengths, which reads as an
      accident. }
    Check((RemoteForm.ButtonFiles.Width = RemoteForm.ButtonFullScreen.Width) and
      (RemoteForm.ButtonFiles.Height = RemoteForm.ButtonFullScreen.Height), 'File button dimensions differ');
    Check(RemoteForm.ButtonFullScreen.Width = RemoteForm.ButtonClose.Width,
      'The two toolbar actions are not the same width');
    Check(RemoteForm.ButtonFullScreen.Height = RemoteForm.ButtonClose.Height,
      'The two toolbar actions are not the same height');
    Check(RemoteForm.ControlToolbar.Flat and RemoteForm.ControlToolbar.List and
      RemoteForm.ControlToolbar.ShowCaptions and (RemoteForm.ToolbarImages.Count = 5),
      'Flat toolbar captions or icons are missing');
    Check((RemoteForm.ButtonDisplay.DropdownMenu = RemoteForm.DisplayMenu) and
      (RemoteForm.VideoQualityMenu.Count = 3), 'Video quality submenu is missing');
    Check(RemoteForm.QualityItem.Checked, 'Quality must be selected initially');
    RemoteForm.SetVideoQualitySelection(2);
    Check(RemoteForm.DataSaverItem.Checked and not RemoteForm.QualityItem.Checked and
      not RemoteForm.BalancedItem.Checked, 'Video quality selection is not exclusive');
    RemoteForm.SetVideoQualitySelection(0);
    Check(not RemoteForm.HideWallpaperItem.Checked and not RemoteForm.HideWallpaperItem.AutoCheck,
      'Wallpaper must start off and wait for remote confirmation');
    Check((RemoteForm.ActionsMenu.Items.Count = 3) and
      (RemoteForm.ActionsMenu.Items[1] = RemoteForm.QualityMonitorItem) and
      (RemoteForm.ActionsMenu.Items[2] = RemoteForm.CodecMenu) and
      (RemoteForm.FindComponent('SendSasItem') = nil),
      'Control actions must contain wallpaper, session monitor and codec only');

    Check(not RemoteForm.OverlayVisible and not RemoteForm.OverlayToolbar.Visible and
      (RemoteForm.CollapseTabPanel.Top = 0), 'The toolbar must start collapsed');
    RemoteForm.OverlayCollapseButton.Click;
    Check(RemoteForm.OverlayVisible, 'The initial tab did not expand the toolbar');
    Application.ProcessMessages;
    Check((RemoteForm.ButtonClose.Top + RemoteForm.ButtonClose.Height <= RemoteForm.ControlToolbar.Height) and
      (RemoteForm.OverlayToolbar.Left >= 0) and
      (RemoteForm.OverlayToolbar.Left + RemoteForm.OverlayToolbar.Width <= RemoteForm.PanelVideo.Width),
      'A toolbar action is clipped after resizing');
    RemoteForm.AutoAdjustLayout(lapAutoAdjustForDPI, 96, 288, 0, 0);
    Application.ProcessMessages;
    Check((RemoteForm.ButtonDisplay.Top < RemoteForm.ButtonClose.Top) or
      ((RemoteForm.ButtonDisplay.Top = RemoteForm.ButtonClose.Top) and
       (RemoteForm.ButtonDisplay.Left < RemoteForm.ButtonClose.Left)),
      '300% scaling moved Display settings after Disconnect');
    RemoteForm.AutoAdjustLayout(lapAutoAdjustForDPI, 288, 96, 0, 0);
    Application.ProcessMessages;
    RemoteForm.OverlayCollapseButton.Click;
    Check(not RemoteForm.OverlayVisible and
      not RemoteForm.OverlayToolbar.Visible and
      (RemoteForm.CollapseTabPanel.Top = 0),
      'The toolbar did not collapse out of the way');
    RemoteForm.OverlayCollapseButton.Click;
    Check(RemoteForm.OverlayVisible and RemoteForm.OverlayToolbar.Visible and
      (RemoteForm.CollapseTabPanel.Top = RemoteForm.OverlayToolbar.Height),
      'The toolbar did not come back from its tab');
    { Closing the viewer ends the session. It was renamed to Disconnect in
      0.3.110 without changing what it did, so the operator disconnected, the
      window went away, and both peers stayed connected - the assisted machine
      correctly reporting itself ready and refusing new connections - until
      the assistant's process was killed. }
    Watcher := TDisconnectWatcher.Create;
    try
      RemoteForm.OnDisconnectRequested := @Watcher.Handle;
      RemoteForm.ButtonClose.Click;
      Check(Watcher.Requests = 1,
        'The viewer''s disconnect action did not ask for the session to end');
      { And from full screen, which is where it failed: leaving full screen
        inside the close changed BorderStyle, the LCL recreated the window
        handle mid-close, and the window came back windowed and blank while
        the session stayed up. }
      if RemoteForm.VideoWidth = 0 then RemoteForm.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    RemoteForm.ShowRemoteWindow;
      Check(not RemoteForm.OverlayVisible, 'Reopening the viewer must collapse the toolbar');
      ToggleKey := VK_F11;
      RemoteForm.FormKeyDown(nil, ToggleKey, []);
      Check(RemoteForm.BorderStyle = bsNone,
        'The viewer did not enter full screen before the close was tested');
      RemoteForm.ButtonClose.Click;
      Check(Watcher.Requests = 2,
        'Disconnecting from full screen did not ask for the session to end');
      { The rule the fix rests on, stated directly: closing must not change
        BorderStyle. The LCL recreates the window handle when it changes, and
        doing that in the middle of a close put the window back on screen -
        windowed and blank - with the session still up. This assertion is what
        catches a return to that order; the visible outcome of the handle
        recreation does not reproduce outside a real desktop. }
      Check(RemoteForm.BorderStyle = bsNone,
        'Closing the viewer changed its border style while it was on screen');
      Check(not RemoteForm.Visible,
        'The viewer came back on screen instead of closing from full screen');
      { The session teardown takes it out of full screen, once it is hidden. }
      RemoteForm.ClearVideo(True);
      Check(RemoteForm.BorderStyle = bsSizeable,
        'The viewer stayed borderless after the session ended');
      if RemoteForm.VideoWidth = 0 then RemoteForm.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    RemoteForm.ShowRemoteWindow;
      RemoteForm.Close;
      Check(Watcher.Requests = 3,
        'Closing the viewer window from its title bar did not ask for the ' +
        'session to end');
      { The session teardown hides the window rather than closing it, so
        ending a session must not itself look like another request. }
      if RemoteForm.VideoWidth = 0 then RemoteForm.ObserveDirectVideoFrame(1920, 1080, 'Fixture video dimensions', False);
    RemoteForm.ShowRemoteWindow;
      RemoteForm.ClearVideo(True);
      Check(Watcher.Requests = 3,
        'Tearing the session down was mistaken for a disconnect request');
      RemoteForm.OnDisconnectRequested := nil;
    finally
      Watcher.Free;
    end;
    RemoteForm.ClearVideo(True);
    Check((RemoteForm.ImageRemoteVideo.Picture.Width = 0) and
      not RemoteForm.RemoteCursorOverlayVisible and not RemoteForm.Visible,
      'Remote session window did not clear and hide safely');
  finally
    RemoteForm.Free;
    Bitmap.Free;
  end;
  CheckViewerSurvivesMinimisedMain;
  CheckWindowAspect;
  CheckQualityMonitor;
  CheckMonitorClickForwarding;
  CheckReceivedCursorImages;
  CheckCursorSynchronization;
  WriteLn('LetsAssist dedicated remote session window tests: OK');
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
