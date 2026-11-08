program LinuxRemoteViewerTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,SysUtils,Classes,Controls,Graphics,Types,Menus,ExtCtrls,qt5,qtwidgets,
 LinuxRemoteCursorPresentation,RemoteSessionForm,LetsAssistVideoDecoderIntf,LetsAssistCursorProtocol,LetsAssistRemoteInputIntf;
type TProbe=class
 Count,ButtonDown,ButtonUp:Integer;LastMove:TRemoteInputEvent;
 procedure Input(const Event:TRemoteInputEvent);
end;
type TCursorViewer=class(TRemoteSessionForm)
 public
 PointerPosition:TPoint;
 protected function LocalPointerPosition:TPoint;override;
end;
function TCursorViewer.LocalPointerPosition:TPoint;
begin Result:=PointerPosition;end;
procedure TProbe.Input(const Event:TRemoteInputEvent);
begin
 Inc(Count);if Event.Kind=riekPointerMove then LastMove:=Event;
 if Event.Kind=riekPointerButton then begin
  if Event.Action=riaPress then Inc(ButtonDown);
  if Event.Action=riaRelease then Inc(ButtonUp);
 end;
end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
procedure CheckCursorTransparency;
var Host:TForm;Cursor:TLinuxCursorControl;Pixels:array[0..63]of Byte;Shot:TBitmap;I:Integer;Region:QRegionH;Point_:TPoint;
begin
 Host:=TForm.CreateNew(nil);
 try
  Host.Color:=$654321;Host.ClientWidth:=100;Host.ClientHeight:=100;
  Cursor:=TLinuxCursorControl.Create(Host);Cursor.Parent:=Host;Cursor.SetBounds(20,20,40,40);
  FillChar(Pixels,SizeOf(Pixels),0);
  for I:=0 to 15 do if (I mod 4 in [1,2]) and (I div 4 in [1,2]) then begin Pixels[I*4+2]:=255;Pixels[I*4+3]:=255;end;
  Cursor.SetPixels(@Pixels[0],4,4);Host.Show;Application.ProcessMessages;
  Region:=QRegion_Create();
  try
   QWidget_mask(TQtWidget(Cursor.Handle).Widget,Region);Point_:=Point(0,0);
   Check(not QRegion_contains(Region,PQtPoint(@Point_)),'Native cursor mask includes transparent rectangle');
   Point_:=Point(20,20);Check(QRegion_contains(Region,PQtPoint(@Point_)),'Native cursor mask erased the opaque glyph');
  finally QRegion_Destroy(Region);end;
  Shot:=Host.GetFormImage;
  try
   Check(ColorToRGB(Shot.Canvas.Pixels[21,21])=ColorToRGB(Host.Color),'Transparent cursor pixels painted a rectangle');
   Check(ColorToRGB(Shot.Canvas.Pixels[40,40])=clRed,'Opaque cursor pixels disappeared');
  finally Shot.Free;end;
 finally Host.Free;end;
end;
var Viewer:TCursorViewer;Frame:TDecodedVideoFrame;I:Integer;Probe:TProbe;State:TRemoteCursorState;Start,DownBefore,UpBefore:Integer;NativeCursor:QCursorH;Viewport:TWinControl;R:TRect;P:TPoint;
begin
 try
 Application.Initialize;CheckCursorTransparency;Probe:=TProbe.Create;Viewer:=TCursorViewer.Create(nil);
 try
  Viewer.Input.OnInput:=@Probe.Input;
  Frame:=Default(TDecodedVideoFrame);Frame.Width:=320;Frame.Height:=200;Frame.Stride:=1280;
  SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
  for I:=0 to Length(Frame.Pixels) div 4-1 do begin
   Frame.Pixels[I*4]:=$20;Frame.Pixels[I*4+1]:=$60;Frame.Pixels[I*4+2]:=$c0;Frame.Pixels[I*4+3]:=255;
  end;
  Viewer.DisplayFrame(Frame);
  for I:=1 to 10 do begin Application.ProcessMessages;Sleep(10);end;
  Check(Viewer.Visible,'Viewer failed to show a real frame');
  Check((Viewer.ImageRemoteVideo.Picture.Width=320) and (Viewer.ImageRemoteVideo.Picture.Height=200),'Viewer frame geometry');
  Check(ColorToRGB(Viewer.ImageRemoteVideo.Picture.Bitmap.Canvas.Pixels[20,20])=$2060c0,'BGRA channel order changed');
  Check(Probe.Count=0,'Input escaped before authenticated permission');
  State:=Default(TRemoteCursorState);State.Visible:=True;State.Width:=24;State.Height:=24;
  State.NormalizedX:=32767;State.NormalizedY:=32767;State.Shape:=rcsArrow;
  Viewer.SetRemoteCursorState(State);Application.ProcessMessages;
  Check(Viewer.PanelVideo.CanFocus,'Qt video panel refuses keyboard focus before control grant');
  State.NormalizedX:=10000;State.NormalizedY:=50000;Viewer.SetRemoteCursorState(State);
  Check(Viewer.RemoteCursorOverlayVisible,'Received cursor requires an assistant click before tracking');
  Viewer.SetControlState(True);Application.ProcessMessages;
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],
    Viewer.ImageRemoteVideo.DestRect.Left+20,Viewer.ImageRemoteVideo.DestRect.Top+20);
  Check(Viewer.Input.Captured,'Clicking the granted video did not capture input');
  Check(Probe.Count=2,'A granted video click did not emit pointer movement and button press');
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],
    Viewer.ImageRemoteVideo.DestRect.Left+20,Viewer.ImageRemoteVideo.DestRect.Top+20);
  Viewer.Input.PointerMove(123,456);Check(Probe.Count=5,'Granted pointer did not reach the shared sender');
  Viewer.QualityMonitorPanel.Visible:=True;
  Viewer.QualityMonitorPanel.SetBounds(40,50,200,100);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],60-Viewer.ImageRemoteVideo.Left,70-Viewer.ImageRemoteVideo.Top);
  Check(Viewer.PanelVideo.Cursor=crSizeAll,'Monitor hover did not use the move cursor');
  Sleep(20);Start:=Probe.Count;
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorNames,[],10,10);
  Check(Probe.Count=Start+1,'Session monitor intercepted pointer movement');
  NativeCursor:=QCursor_Create();
  try
   QWindow_cursor(QWidget_windowHandle(TQtWidget(Viewer.Handle).Widget),NativeCursor);
   Check(QCursor_shape(NativeCursor)=QtBitmapCursor,'Native Wayland window did not use the monitor move cursor');
  finally QCursor_Destroy(NativeCursor);end;
  Check(QGuiApplication_overrideCursor<>nil,'Monitor hover did not override the Wayland cursor');
  Check(QCursor_shape(QGuiApplication_overrideCursor)=QtBitmapCursor,'Monitor uses a theme cursor instead of its explicit four-arrow glyph');
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorNames,[],10,10);
  Viewer.QualityMonitorPanel.OnMouseLeave(Viewer.QualityMonitorPanel);
  Check(QGuiApplication_overrideCursor=nil,'Monitor leave leaked the cursor override');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Start:=Probe.Count;
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],30,30);
  Check(Probe.Count=Start,'Dragging the local monitor injected remote input');
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],30,30);
  DownBefore:=Probe.ButtonDown;UpBefore:=Probe.ButtonUp;
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check(Probe.ButtonDown=DownBefore,'Monitor click was sent before release/drag classification');
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check((Probe.ButtonDown=DownBefore+1) and (Probe.ButtonUp=UpBefore+1),
    'Monitor single click did not reach the remote object');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssDouble],10,10);
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorNames,mbLeft,[],10,10);
  Check((Probe.ButtonDown=DownBefore+2) and (Probe.ButtonUp=UpBefore+2),
    'Monitor double-click second press/release was lost');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Viewer.FormDeactivate(nil);
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Check(Probe.ButtonDown=DownBefore+2,'Canceled monitor gesture sent a remote click');
  Check(Viewer.WindowState=wsNormal,'Viewer unexpectedly maximized at session start');
  for I:=0 to Viewer.DisplayMenu.Items.Count-1 do begin
    Check(Pos('100%',Viewer.DisplayMenu.Items[I].Caption)<>1,'Actual-size menu remains');
    Check(Pos('Fit to window',Viewer.DisplayMenu.Items[I].Caption)<>1,'Fit menu remains');
  end;
  Viewport:=Viewer.ImageRemoteVideo.Parent;
  Check(Viewport=Viewer.PanelVideo,'Remote video uses an extra scrolling viewport');
  Check((Viewer.ControlToolbar.ButtonWidth=150) and (Viewer.ControlToolbar.ButtonHeight=42),'Original toolbar metrics changed');
  Check(Viewer.ImageRemoteVideo.Align=alClient,'Remote video does not follow viewer size');
  Viewer.QualityMonitorPanel.Visible:=False;R:=Viewer.ImageRemoteVideo.DestRect;
  P:=Point(R.Left+R.Width div 2,R.Top+R.Height div 2);
  Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(P);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],P.X,P.Y);Sleep(350);
  { Wayland may refresh the global position only when focus changes. }
  Inc(Viewer.PointerPosition.X);
  Start:=Probe.Count;State.NormalizedX:=12000;State.NormalizedY:=48000;
  Viewer.SetRemoteCursorState(State);
  Check(Viewer.RemoteCursorOverlayVisible,'Wayland discarded the assisted-side cursor replica');
  Check(Viewer.PanelVideo.Cursor=crNone,'Wayland replica left the stationary local cursor visible');
  Check(Probe.Count=Start,'Remote cursor replication echoed pointer input');
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],P.X,P.Y);
  Check((Probe.LastMove.NormalizedX=12000) and (Probe.LastMove.NormalizedY=48000),
    'Click targeted the hidden native pointer instead of the visible replica');
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],P.X,P.Y);
  Inc(P.X,10);Viewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(P);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],P.X,P.Y);
  Check(not Viewer.RemoteCursorOverlayVisible,'Real local movement did not take over from the replica');
  Check(Probe.LastMove.NormalizedX<>12000,'Local pointer movement remained stuck at the replica');
  Viewer.FormDeactivate(Viewer);Check(not Viewer.Input.Captured,'Focus loss retained remote input');
  Viewer.SetControlState(False);Viewer.ClearVideo;
  Check(Viewer.ImageRemoteVideo.Picture.Width=0,'Viewer reset retained a frame');
  Check(not Viewer.RemoteCursorOverlayVisible,'Viewer reset retained a cursor');
  WriteLn('PASS original remote-session form: BGRA presentation, geometry, authenticated input gate, focus release, monitor pointer forwarding/local dragging, windowed sizing, platform-aligned display menu, cursor and cleanup');
 finally ClearDecodedVideoFrame(Frame);Viewer.Free;Probe.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL viewer: ',E.Message);Halt(1);end;end;
end.
