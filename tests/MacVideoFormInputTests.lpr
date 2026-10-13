program MacVideoFormInputTests;
{$mode objfpc}{$H+}{$codepage utf8}{$modeswitch objectivec1}
uses cthreads,ComCtrls,Buttons,CocoaAll,CocoaGDIObjects,CocoaWSForms,GuiLayout,GuiViewerGeometry,GuiStatusLed,ExtCtrls,Graphics,LetsAssistStrings, Classes, Interfaces, Forms, Controls, LCLType, LMessages, SysUtils, Types,
  CocoaUtils, CocoaPrivate, CocoaCursor, MacGraphicControlHint, MacRemoteCursorPresentation, GuiRemoteCursor, MacVideoForm, LetsAssistVideoDecoderIntf, LetsAssistRemoteInputIntf, LetsAssistCursorProtocol;
type TSpeedButtonProbe=class(TSpeedButton)
  public procedure EnterForTest;procedure LeaveForTest;
end;

type TFrameCursorTest = objccategory external(NSCursor)
  class function supportsSelector(Selector: SEL): ObjCBOOL;
    message 'respondsToSelector:';
  class function frameResizeCursorFromPosition_inDirections(Position,
    Directions: NSUInteger): NSCursor;
    message 'frameResizeCursorFromPosition:inDirections:';
end;
type TToolButtonProbe=class(TToolButton);
type TCursorViewer=class(TMacRemoteVideoForm)
  public
  TestPointer:Boolean;
  PointerPosition:TPoint;
  Warps:Integer;
  protected
    function LocalPointerPosition:TPoint;override;
    function SetLocalPointerPosition(const P:TPoint):Boolean;override;
end;
function TCursorViewer.LocalPointerPosition:TPoint;
begin if TestPointer then Result:=PointerPosition else Result:=inherited LocalPointerPosition;end;
function TCursorViewer.SetLocalPointerPosition(const P:TPoint):Boolean;
begin
  { Never move the user's cursor in the synthetic GUI test. }
  if TestPointer then begin PointerPosition:=P;Inc(Warps);Result:=True;end
  else Result:=inherited SetLocalPointerPosition(P);
end;
procedure TSpeedButtonProbe.EnterForTest;
begin MouseEnter;end;
procedure TSpeedButtonProbe.LeaveForTest;
begin MouseLeave;end;
type TProbe=class
  Events: array of TRemoteInputEvent;
  Disconnected:Boolean;
  procedure Disconnect(Sender:TObject);
  procedure Receive(const E: TRemoteInputEvent);
  procedure ClosePreview(Sender:TObject);
  procedure EndSession(Sender:TObject);
end;
procedure TProbe.Disconnect(Sender:TObject);
begin Disconnected:=True;end;
procedure TProbe.EndSession(Sender:TObject);
begin
  Disconnected:=True;
  TMacRemoteVideoForm(Sender).Hide;TMacRemoteVideoForm(Sender).ClearVideo;
end;
procedure TProbe.ClosePreview(Sender:TObject);
begin Application.Terminate;end;
procedure TProbe.Receive(const E: TRemoteInputEvent);
begin SetLength(Events,Length(Events)+1); Events[High(Events)]:=E; end;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
procedure TestWorkAreas;
const Widths:array[0..4] of Integer=(800,2560,1080,2160,3840);
  Heights:array[0..4] of Integer=(560,1300,1840,3680,2080);
  DPIs:array[0..3] of Integer=(96,120,144,192);
var I,J,K,VW,VH,CY:Integer;Work,R:TRect;
begin
  for I:=0 to High(Widths) do for J:=0 to High(DPIs) do
    for K:=0 to 1 do begin
      Work:=Rect(-Widths[I],-200,0,Heights[I]-200);
      if K=0 then begin VW:=3840;VH:=2160;end
      else begin VW:=1080;VH:=1920;end;
      CY:=30*DPIs[J] div 96+28;
      R:=InitialViewerBounds(Work,0,CY,VW,VH);
      Check(R.Width<=Work.Width-2*(Work.Width div 20),'90 percent width cap');
      Check(R.Height<=Work.Height-2*(Work.Height div 10),'80 percent height cap');
      Check(Abs(R.Width*Double(VH)/VW-(R.Height-CY))<=1,'Portrait/landscape aspect');
      Check((Abs(R.Left+R.Right-Work.Left-Work.Right)<=1) and
        (Abs(R.Top+R.Bottom-Work.Top-Work.Bottom)<=1),'Monitor centering');
    end;
end;
procedure TestLeds;
var Box:TPaintBox;Painter:TSmoothStatusLed;
begin
  Box:=TPaintBox.Create(nil);Painter:=TSmoothStatusLed.CreateBound(nil,Box);
  try
    UpdateConnectionLed(Box,Painter,True,StrLanPeerReady,StrLanPeerUnavailable);
    Check((Painter.Color=TColor($63BD48)) and (Box.Hint=StrLanPeerReady),'Available LED');
    UpdateConnectionLed(Box,Painter,False,StrLanPeerReady,StrLanPeerUnavailable);
    Check((Painter.Color=TColor($4757D9)) and (Box.Hint=StrLanPeerUnavailable),'Lost peer LED');
  finally Painter.Free;Box.Free;end;
end;
procedure CheckToolbarHover(Viewer:TMacRemoteVideoForm);
var Shot:TBitmap;PNG:TPortableNetworkGraphic;X,Y,I,J:Integer;V,Hit:NSView;P:NSPoint;
    Area,Found:NSTrackingArea;B:TToolButton;
begin
  NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.activateIgnoringOtherApps(True);
  TCocoaWSCustomForm.GetWindowFromHandle(Viewer).makeKeyAndOrderFront(nil);
  NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
  V:=NSView(Viewer.ControlToolbar.Handle);
  Check(V.window.acceptsMouseMovedEvents,'Toolbar window must receive native mouse movement');
  P:=NSView(V.window.contentView).superview.convertPoint_fromView(NSMakePoint(10,10),V);
  Hit:=NSView(V.window.contentView).hitTest(P);
  while Assigned(Hit) and (Hit<>V) do Hit:=Hit.superview;
  Check(Hit=V,'Native toolbar hit test must still reach the toolbar after fullscreen');
  for I:=0 to Viewer.ControlToolbar.ButtonCount-1 do begin
    B:=Viewer.ControlToolbar.Buttons[I];Found:=nil;
    for J:=0 to Integer(V.trackingAreas.count)-1 do begin
      Area:=NSTrackingArea(V.trackingAreas.objectAtIndex(J));
      if NSObject(Area.owner).isKindOfClass(NSClassFromString(NSSTR('TMacToolbarTrackingOwner'))) and
        (Abs(Area.rect.origin.x-B.Left)<1) and (Abs(Area.rect.size.width-B.Width)<1) then Found:=Area;
    end;
    Check(Assigned(Found),'Missing native tracking for '+B.Name);
    NSObject(Found.owner).performSelector_withObject(NSSelectorFromString(NSSTR('mouseEntered:')),nil);
    if B.Enabled then
      Check(TToolButtonProbe(B).GetButtonDrawDetail.State=2,'Native hover state '+B.Name)
    else Check(TToolButtonProbe(B).GetButtonDrawDetail.State=4,'Disabled toolbar item hover');
    NSObject(Found.owner).performSelector_withObject(NSSelectorFromString(NSSTR('mouseExited:')),nil);
    if B.Enabled then
      Check(TToolButtonProbe(B).GetButtonDrawDetail.State=1,'Native mouse leave '+B.Name);
  end;
  X:=Viewer.PanelVideo.Left+Viewer.CollapseTabPanel.Left+3;
  Y:=Viewer.PanelVideo.Top+Viewer.CollapseTabPanel.Top+3;
  TSpeedButtonProbe(Viewer.CollapseButton).EnterForTest;
  Viewer.CollapseButton.Repaint;Application.ProcessMessages;
  NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.1));
  Shot:=Viewer.GetFormImage;
  try
    PNG:=TPortableNetworkGraphic.Create;try PNG.Assign(Shot);PNG.SaveToFile('artifacts/macos-arm64/toolbar-hover.png');finally PNG.Free;end;
    { Cocoa's color conversion can round an 8-bit channel by one. }
    Check((Abs(Red(Shot.Canvas.Pixels[X,Y])-$DA)<=1) and
      (Abs(Green(Shot.Canvas.Pixels[X,Y])-$E6)<=1) and
      (Abs(Blue(Shot.Canvas.Pixels[X,Y])-$F0)<=1),
    'Collapse tab must use the light toolbar hover color');
  finally Shot.Free;end;
  TSpeedButtonProbe(Viewer.CollapseButton).LeaveForTest;
  { Inspect before processing real AppKit events: the physical pointer may be
    over the test tab and legitimately enter its new native tracking area. }
  Check(not TSpeedButtonProbe(Viewer.CollapseButton).MouseInControl,
    'Collapse tab must clear its hover state on mouse leave');
end;
procedure CheckAssistantMinimize(const Frame:TDecodedVideoFrame);
var Home:TForm;Session:TMacRemoteVideoForm;Cycle,I:Integer;Probe:TProbe;
begin
  Home:=TForm.CreateNew(nil);Probe:=TProbe.Create;
  try
    Home.SetBounds(100,100,500,400);Home.Show;Application.ProcessMessages;
    Session:=TMacRemoteVideoForm.Create(Home);
    Session.OnDisconnect:=@Probe.EndSession;
    for Cycle:=1 to 3 do begin
      Session.DisplayFrame(Frame);Application.ProcessMessages;
      Check(not Session.ToolbarPanel.Visible,'Every session must open with a collapsed toolbar');
      Check((Session.CollapseTabPanel.Top=0) and (Session.CollapseButton.Hint=StrViewerShowBar),
        'New session must restore the collapsed tab position and hint');
      Check(Session.ActiveControl<>Session.ControlToolbar,'New session must not focus the toolbar');
      for I:=0 to Session.ControlToolbar.ButtonCount-1 do
        if Session.ControlToolbar.Buttons[I].Enabled then
          Check(TToolButtonProbe(Session.ControlToolbar.Buttons[I]).GetButtonDrawDetail.State=1,
            'New session must clear previous toolbar hover: '+Session.ControlToolbar.Buttons[I].Name);
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(1));
      Check(TCocoaWSCustomForm.GetWindowFromHandle(Home).isMiniaturized,
        'Assistant Home must minimize when the first remote frame opens the viewer');
      Check(Session.Visible and not TCocoaWSCustomForm.GetWindowFromHandle(Session).isMiniaturized,
        'Minimizing Home must leave the viewer visible');
      RestoreMinimizedForm(Home);Application.ProcessMessages;
      NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.5));
      Session.DisplayFrame(Frame);Application.ProcessMessages;
      Check(not TCocoaWSCustomForm.GetWindowFromHandle(Home).isMiniaturized,
        'Later frames must not minimize Home again after a manual restore');
      Session.CollapseButtonClick(nil);CheckToolbarHover(Session);
      Session.DisplayFrame(Frame);
      Check(Session.ToolbarPanel.Visible,'Later frames must preserve the toolbar opened by the user');
      Session.ButtonClose.Perform(CM_MOUSEENTER,0,0);
      Check(TToolButtonProbe(Session.ButtonClose).GetButtonDrawDetail.State=2,'Disconnect hover precondition');
      Probe.Disconnected:=False;
      if Cycle=2 then begin Session.ButtonFullScreenClick(nil);Session.Close;end
      else Session.ButtonClose.Click;
      Check(Probe.Disconnected and not Session.Visible,'Session closure must hide the reused viewer');
    end;
    WriteLn('PASS: three sessions reuse the viewer with collapsed toolbar and no stale hover after Disconnect/window close/fullscreen; later frames preserve toolbar choice and Home restore');
  finally Home.Free;Probe.Free;end;
end;
procedure CheckResizeCursorPresentation(Viewer:TMacRemoteVideoForm);
const Shapes:array[0..3] of TRemoteCursorShape=(rcsSizeWE,rcsSizeNS,rcsSizeNWSE,rcsSizeNESW);
  Positions:array[0..3] of NSUInteger=(2,1,3,9);
var Overlay:TMacRemoteCursorOverlay;State:TRemoteCursorState;I,J:Integer;
  Native:NSView;View:TMacCursorView;C:NSCursor;R:TRect;
begin
  Overlay:=TMacRemoteCursorOverlay.Create;
  try
    State:=Default(TRemoteCursorState);State.Visible:=True;
    State.NormalizedX:=32768;State.NormalizedY:=32768;State.Width:=32;State.Height:=32;
    Viewer.PanelVideo.HandleNeeded;Native:=NSView(Viewer.PanelVideo.Handle);
    R:=Viewer.ImageRemoteVideo.DestRect;
    for I:=0 to High(Shapes) do
    begin
      State.Shape:=Shapes[I];Overlay.Show(Viewer.PanelVideo,R,Viewer.ImageRemoteVideo.Picture.Width,State);
      View:=nil;
      for J:=0 to Native.subviews.count-1 do
        if NSView(Native.subviews.objectAtIndex(J)).isKindOfClass(TMacCursorView) then
          if not NSView(Native.subviews.objectAtIndex(J)).isHidden then
            View:=TMacCursorView(Native.subviews.objectAtIndex(J));
      Check(Assigned(View),'Resize cursor overlay is absent');
      Check(View.CursorImage<>NSCursor.arrowCursor.image,'Resize overlay fell back to arrow');
      C:=TCocoaCursor(Screen.Cursors[RemoteCursorToLCL(State.Shape)]).Cursor;
      if NSCursor.supportsSelector(ObjCSelector('frameResizeCursorFromPosition:inDirections:')) then
        Check(C.image.TIFFRepresentation.isEqualToData(
          NSCursor.frameResizeCursorFromPosition_inDirections(Positions[I],3).image.TIFFRepresentation),
          'Viewer resize cursor differs from the OS frame resize cursor');
      Check(View.CursorImage=C.image,'Local pointer and overlay use different cursor shapes');
      Check(View.hitTest(NSMakePoint(0,0))=nil,'Resize decoration intercepted input');
    end;
    State.Shape:=rcsArrow;Overlay.Show(Viewer.PanelVideo,R,Viewer.ImageRemoteVideo.Picture.Width,State);
    Check(View.CursorImage=NSCursor.arrowCursor.image,'Resize overlay failed to return to arrow');
    Overlay.Hide;Check(not Overlay.Visible,'Resize overlay did not hide');
  finally Overlay.Free;end;
end;
procedure CheckRemoteCursor(Viewer:TMacRemoteVideoForm;Probe:TProbe);
var State:TRemoteCursorState;R:TRect;Expanded,TabVisible:Boolean;Scale,Before,BeforeWarps:Integer;
  CursorViewer:TCursorViewer;Expected:TPoint;Shape:TRemoteCursorShape;
  MonitorVisible,MonitorChecked:Boolean;I:Integer;NativeMove:NSCursor;
  Artwork:TRemoteCursorState;NativeArtwork:NSCursor;ArtworkHandle:PtrUInt;ArtworkPixels:NSBitmapImageRep;
begin
  Artwork:=Default(TRemoteCursorState);Artwork.Width:=8;Artwork.Height:=8;
  Artwork.HotspotX:=1;Artwork.HotspotY:=2;Artwork.ImageWidth:=8;Artwork.ImageHeight:=8;
  Artwork.ImageHotspotX:=1;Artwork.ImageHotspotY:=2;
  SetLength(Artwork.ImagePixels,8*8*4);Artwork.ImagePixels[6]:=255;Artwork.ImagePixels[7]:=255;
  Artwork.ImageID:=CursorImageFingerprint(Artwork);
  ArtworkHandle:=Screen.Cursors[RemoteCursorStateToLCL(Artwork)];
  Check(ArtworkHandle<>0,'Assisted cursor artwork unavailable');
  NativeArtwork:=TCocoaCursor(ArtworkHandle).Cursor;
  Check((NativeArtwork<>NSCursor.arrowCursor) and (NativeArtwork.image.size.width=8) and
    (NativeArtwork.hotSpot.x=1) and (NativeArtwork.hotSpot.y=2),'Assisted cursor image size/anchor lost');
  Inc(Artwork.NormalizedX);
  Check(Screen.Cursors[RemoteCursorStateToLCL(Artwork)]=ArtworkHandle,'Position update rebuilt cursor image');
  { An Explorer header divider is an application cursor; its semantic fallback
    can be an arrow. Round-trip its artwork instead of relying on IDC_SIZEWE. }
  Artwork.Shape:=rcsArrow;Artwork.Width:=32;Artwork.Height:=32;
  Artwork.ImageWidth:=32;Artwork.ImageHeight:=32;Artwork.HotspotX:=16;Artwork.HotspotY:=16;
  Artwork.ImageHotspotX:=16;Artwork.ImageHotspotY:=16;
  SetLength(Artwork.ImagePixels,32*32*4);FillChar(Artwork.ImagePixels[0],Length(Artwork.ImagePixels),0);
  for I:=6 to 25 do Artwork.ImagePixels[(16*32+I)*4+3]:=255;
  Artwork.ImageID:=CursorImageFingerprint(Artwork);
  Artwork:=DecodeRemoteCursorState(EncodeRemoteCursorImageState(Artwork,True));
  NativeArtwork:=TCocoaCursor(Screen.Cursors[RemoteCursorStateToLCL(Artwork,0.5)]).Cursor;
  Check((NativeArtwork<>NSCursor.arrowCursor) and (NativeArtwork.image.size.width=16) and
    (NativeArtwork.hotSpot.x=8),'Windows divider artwork must survive wire decoding and viewer scaling');
  ArtworkPixels:=NSBitmapImageRep(NSBitmapImageRep.imageRepWithData(NativeArtwork.image.TIFFRepresentation));
  Check((ArtworkPixels.colorAtX_y(8,8).alphaComponent>0.99) and
    (ArtworkPixels.colorAtX_y(0,0).alphaComponent<0.01),
    'Monochrome Windows divider must retain opaque artwork and transparent background');
  State:=DecodeRemoteCursorState(EncodeRemoteCursorImageState(Artwork,False));
  ResolveRemoteCursorImage(State,Artwork);
  Check(Screen.Cursors[RemoteCursorStateToLCL(State,0.5)]=Screen.Cursors[RemoteCursorStateToLCL(Artwork,0.5)],
    'Cached divider cursor image must survive position-only updates');
  { Exercise LCL activation deterministically without moving the system pointer. }
  Viewer.Perform(LM_ACTIVATE,WA_ACTIVE,0);
  State:=Default(TRemoteCursorState);State.Visible:=True;
  State.Width:=32;State.Height:=32;State.NormalizedX:=32768;State.NormalizedY:=32768;
  State.Shape:=rcsIBeam;Viewer.SetRemoteCursorState(State);
  R:=Viewer.ImageRemoteVideo.DestRect;
  Viewer.SetControlState(True);
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+100,R.Top+100);
  Check(Viewer.ImageRemoteVideo.Cursor=crIBeam,'Remote I-beam must replace local arrow');
  Check(not Viewer.RemoteCursorOverlayVisible,'Local input must suppress duplicate cursor overlay');
  for Shape in [rcsSizeWE,rcsSizeNS,rcsSizeNWSE,rcsSizeNESW] do begin
    State.Shape:=Shape;Viewer.SetRemoteCursorState(State);
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+100,R.Top+100);
    Check(Viewer.ImageRemoteVideo.Cursor=RemoteCursorToLCL(Shape),'Resize shape lost under local control');
    Check(not Viewer.RemoteCursorOverlayVisible,'Resize added a second cursor under local control');
  end;
  CursorViewer:=TCursorViewer(Viewer);CursorViewer.TestPointer:=True;
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+100,R.Top+100));
  Artwork.Visible:=True;Viewer.SetRemoteCursorState(Artwork);
  Check((Viewer.ImageRemoteVideo.Cursor<>crArrow) and
    (NSCursor.currentCursor=TCocoaCursor(Screen.Cursors[Viewer.ImageRemoteVideo.Cursor]).Cursor),
    'Viewer must activate received divider artwork instead of its arrow fallback');
  CursorViewer.TestPointer:=False;
  State.Shape:=rcsIBeam;Viewer.SetRemoteCursorState(State);
  CheckResizeCursorPresentation(Viewer);
  CursorViewer:=TCursorViewer(Viewer);MonitorVisible:=Viewer.QualityMonitorPanel.Visible;
  MonitorChecked:=Viewer.QualityMonitorItem.Checked;
  try
    Viewer.QualityMonitorItem.Checked:=True;Viewer.FormResize(nil);
    Viewer.QualityMonitorPanel.Visible:=True;
    CursorViewer.TestPointer:=True;
    CursorViewer.PointerPosition:=Viewer.QualityMonitorPanel.ClientToScreen(Point(8,8));
    NativeMove:=TCocoaCursor(Screen.Cursors[Viewer.QualityMonitorPanel.Cursor]).Cursor;
    Check(Viewer.QualityMonitorPanel.Hint='Drag to move within the remote desktop','Monitor tooltip');
    Viewer.RefreshGpuVideo;Viewer.FormResize(nil);
    Check(Viewer.QualityMonitorHint.NativeView=NSView(Viewer.QualityMonitorPanel.Handle),
      'Monitor hint must cover its native panel, including both labels');
    Check(NSStringToString(Viewer.QualityMonitorHint.NativeOwner.view_stringForToolTip_point_userData(
      Viewer.QualityMonitorHint.NativeView,Viewer.QualityMonitorHint.NativeTag,NSMakePoint(20,20),nil))=
      Viewer.QualityMonitorPanel.Hint,'AppKit must receive the shared monitor tooltip');
    Check(Round(Viewer.QualityMonitorHint.NativeRect.size.width)=Viewer.QualityMonitorPanel.Width,
      'Tooltip must span the monitor after layout');
    for I:=1 to 10 do begin
      Inc(State.NormalizedX);Viewer.SetRemoteCursorState(State);
      Check(NSCursor.currentCursor=NativeMove,'Remote updates replace monitor move cursor');
    end;
  finally
    Viewer.QualityMonitorItem.Checked:=MonitorChecked;
    CursorViewer.TestPointer:=False;Viewer.QualityMonitorPanel.Visible:=MonitorVisible;
    Viewer.QualityMonitorHint.Refresh;
  end;
  { Remote motion must reposition the single local cursor without input echo. }
  CursorViewer:=TCursorViewer(Viewer);CursorViewer.TestPointer:=True;
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+100,R.Top+100));
  Expanded:=Viewer.ToolbarPanel.Visible;TabVisible:=Viewer.CollapseTabPanel.Visible;
  { The test does not move the user's physical pointer: hide toolbar hit areas
    during this assertion so its position cannot suppress the decoration. }
  Viewer.ToolbarPanel.Visible:=False;Viewer.CollapseTabPanel.Visible:=False;
  Sleep(350);State.NormalizedX:=60000;State.NormalizedY:=55000;
  Before:=Length(Probe.Events);
  Viewer.SetRemoteCursorState(State);
  Expected:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+Round(Int64(60000)*(R.Width-1)/65535),
    R.Top+Round(Int64(55000)*(R.Height-1)/65535)));
  Check((CursorViewer.Warps=1) and (CursorViewer.PointerPosition=Expected),
    'Physical remote motion must synchronize the native pointer in logical video coordinates');
  Check(not Viewer.RemoteCursorOverlayVisible,'Remote motion must not add a second cursor');
  Check(Length(Probe.Events)=Before,'Remote cursor synchronization must not echo input');
  Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=1,'Repeated cursor position must not warp');
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(-5,-5));
  State.NormalizedX:=50000;Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=1,'Remote motion must not steal the cursor outside video');
  CursorViewer.PointerPosition:=Expected;
  { Monitor hover releases capture. Reacquire before testing input echoes. }
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+100,R.Top+100);
  Check(not Viewer.RemoteCursorOverlayVisible,'Local motion takes cursor presentation back immediately');
  State.NormalizedX:=45000;Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=1,'Recent local input echoes must not reposition the pointer');
  Viewer.ToolbarPanel.Visible:=Expanded;Viewer.CollapseTabPanel.Visible:=TabVisible;
  State.Shape:=rcsHand;Viewer.SetRemoteCursorState(State);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+100,R.Top+100);
  Check(Viewer.ImageRemoteVideo.Cursor=crHandPoint,'Remote hand shape');
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],-5,-5);
  Check(Viewer.ImageRemoteVideo.Cursor=crDefault,'Outside video restores local cursor');
  Check(not Viewer.RemoteCursorOverlayVisible,'Leaving video during input capture must not duplicate cursor');
  Expanded:=Viewer.ToolbarPanel.Visible;
  for Scale:=1 to 2 do begin
    if Scale=2 then Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,Viewer.Width,Viewer.Width*2);
    Viewer.ToolbarPanel.Visible:=True;Viewer.FormResize(nil);
    R:=Viewer.ToolbarPanel.BoundsRect;
    CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+R.Width div 2,R.Top+2));
    Sleep(350);State.NormalizedX:=40000-Scale;Viewer.SetRemoteCursorState(State);
    Check(CursorViewer.Warps=1,'Remote movement must not steal the pointer from the toolbar');
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+R.Width div 2,R.Top+2);
    Check((Viewer.ImageRemoteVideo.Cursor=crDefault) and not Viewer.RemoteCursorOverlayVisible,
      'Expanded toolbar must keep only the local default cursor');
    Viewer.ToolbarPanel.Visible:=False;Viewer.FormResize(nil);
    R:=Viewer.CollapseTabPanel.BoundsRect;
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+R.Width div 2,R.Top+2);
    Check(not Viewer.RemoteCursorOverlayVisible,'Collapsed toolbar tab must not duplicate cursor');
    Viewer.FormDeactivate(Viewer);
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+R.Width div 2,R.Top+2);
    Check(not Viewer.RemoteCursorOverlayVisible,'Toolbar tab after releasing input must not duplicate cursor');
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],-5,-5);
    Check(Viewer.RemoteCursorOverlayVisible,'Input released: retain remote cursor for observation');
    R:=Viewer.ImageRemoteVideo.DestRect;
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+100,R.Top+100);
    Check(not Viewer.Input.Captured,'Hover must not acquire remote input');
    Check(not Viewer.RemoteCursorOverlayVisible,
      'Returning from toolbar without clicking must suppress the stationary remote cursor');
    Check(Viewer.ImageRemoteVideo.Cursor=crHandPoint,'Hover must restore the remote cursor shape');
    { The peer remains at its last position near the top while the local pointer
      works on the toolbar. Neither a cursor update nor the timer may show it. }
    State.NormalizedY:=0;
    Viewer.CollapseButtonClick(Viewer.CollapseButton);
    Viewer.SetRemoteCursorState(State);
    Viewer.RefreshPointerCursor;
    Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],-5,-5);
    Check(not Viewer.RemoteCursorOverlayVisible,
      'Toolbar click and subsequent updates must not revive the fixed top cursor');
    Check(not Viewer.Input.Captured,'Toolbar action must keep remote input released');
    Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
    Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
  end;
  Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,Viewer.Width,Viewer.Width div 2);
  Viewer.ToolbarPanel.Visible:=Expanded;Viewer.FormResize(nil);
  { Replicated motion may traverse the toolbar; real local toolbar input
    still takes precedence. Keep the pointer synthetic on this GUI bench. }
  Viewer.ClientWidth:=960;Viewer.ClientHeight:=570;Application.ProcessMessages;
  if not Viewer.ToolbarPanel.Visible then Viewer.CollapseButtonClick(nil);
  R:=Viewer.ImageRemoteVideo.DestRect;
  Viewer.SetControlState(True);
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+R.Width div 2,R.Top+R.Height div 2));
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+R.Width div 2,R.Top+R.Height div 2);
  Sleep(350);BeforeWarps:=CursorViewer.Warps;Before:=Length(Probe.Events);
  State.NormalizedX:=Round(Int64(Viewer.ToolbarPanel.Left+Viewer.ToolbarPanel.Width div 2-R.Left)*65535/(R.Width-1));
  State.NormalizedY:=Round(Int64(Viewer.ToolbarPanel.Top+5-R.Top)*65535/(R.Height-1));
  Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+1,'Assisted movement stopped at expanded toolbar');
  Inc(State.NormalizedX,500);Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+2,'Assisted movement could not cross toolbar');
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],Viewer.ToolbarPanel.Left+10,Viewer.ToolbarPanel.Top+5);
  Check(Length(Probe.Events)=Before,'Replicated toolbar motion echoed input');
  Viewer.LocalToolbarMouseDown(Viewer.ControlToolbar,mbLeft,[],10,5);
  Inc(State.NormalizedX,500);Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+2,'Assisted movement stole local toolbar input');
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(R.Left+R.Width div 2,R.Top+R.Height div 2));
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],R.Left+R.Width div 2,R.Top+R.Height div 2);
  Check(Length(Probe.Events)>Before,'Local pointer movement did not resume after replication');
  Sleep(350);Viewer.CollapseButtonClick(nil);
  State.NormalizedX:=Round(Int64(Viewer.CollapseTabPanel.Left+Viewer.CollapseTabPanel.Width div 2-R.Left)*65535/(R.Width-1));
  State.NormalizedY:=Round(Int64(Viewer.CollapseTabPanel.Top+3-R.Top)*65535/(R.Height-1));
  Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+3,'Assisted movement stopped at collapsed toolbar');
  MonitorChecked:=Viewer.QualityMonitorItem.Checked;
  Viewer.QualityMonitorItem.Checked:=True;Viewer.FormResize(nil);Application.ProcessMessages;
  Check(Viewer.QualityMonitorPanel.Visible,'Monitor crossing fixture must be visible');
  R:=Viewer.ImageRemoteVideo.DestRect;
  BeforeWarps:=CursorViewer.Warps;Before:=Length(Probe.Events);
  Expected:=Point(Viewer.QualityMonitorPanel.Left+Viewer.QualityMonitorPanel.Width div 2,
    Viewer.QualityMonitorPanel.Top+Viewer.QualityMonitorPanel.Height div 2);
  State.Shape:=rcsIBeam;
  State.NormalizedX:=Round(Int64(Expected.X-R.Left)*65535/(R.Width-1));
  State.NormalizedY:=Round(Int64(Expected.Y-R.Top)*65535/(R.Height-1));
  Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+1,'Assisted cursor stopped at Session monitor');
  Check((Viewer.QualityMonitorPanel.Cursor=crIBeam) and
    (Viewer.QualityMonitorNames.Cursor=crIBeam) and (Viewer.QualityMonitorValues.Cursor=crIBeam),
    'Session monitor replaced replicated cursor with its drag cursor');
  Check(Viewer.QualityMonitorHint.NativeView=nil,'Replicated monitor hover registered a local tooltip');
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorNames,[ssLeft],5,5);
  Check((GetCaptureControl<>Viewer.QualityMonitorPanel) and (Length(Probe.Events)=Before),
    'Replicated monitor event captured drag or echoed input');
  Inc(State.NormalizedX,500);Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+2,'Assisted cursor could not cross Session monitor');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorValues,mbLeft,[ssLeft],5,5);
  Check((GetCaptureControl=Viewer.QualityMonitorPanel) and
    (Viewer.QualityMonitorPanel.Cursor=crSizeAll),'Real local monitor click did not resume dragging');
  Check(Viewer.QualityMonitorHint.NativeView<>nil,'Local monitor input did not restore tooltip');
  Inc(State.NormalizedX,500);Viewer.SetRemoteCursorState(State);
  Check(CursorViewer.Warps=BeforeWarps+2,'Assisted cursor stole local monitor drag');
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],5,5);
  Viewer.SetControlState(False);
  { A physical mouse move updates the cursor position before its notification.
    Move the synthetic pointer away from the preceding replicated position. }
  CursorViewer.PointerPosition:=Viewer.PanelVideo.ClientToScreen(Point(-5,-5));
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],-5,-5);
  Check(Viewer.RemoteCursorOverlayVisible,'Observation without control must retain the remote cursor');
  Check(NSView(Viewer.PanelVideo.Handle).subviews.lastObject.isKindOfClass(TMacCursorView),
    'View-only cursor must remain above the Session monitor');
  Viewer.QualityMonitorItem.Checked:=MonitorChecked;Viewer.FormResize(nil);
  WriteLn('PASS replicated Session monitor crossing: original cursor, no tooltip/drag/echo, local drag takeover and view-only z-order');
  Viewer.FormDeactivate(Viewer);
  Check(not Viewer.RemoteCursorOverlayVisible,'Actual deactivation must hide the remote decoration');
  State.Visible:=False;Viewer.SetRemoteCursorState(State);
  Viewer.ImageRemoteVideoMouseMove(Viewer.ImageRemoteVideo,[],-5,-5);
  Check(not Viewer.RemoteCursorOverlayVisible,'Invisible remote cursor hides overlay');
  Viewer.FormDeactivate(Viewer);
  Check(Viewer.ImageRemoteVideo.Cursor=crDefault,'Focus loss resets cursor');
  Viewer.ClearVideo;
  CursorViewer.TestPointer:=False;
  Check(not Viewer.RemoteCursorOverlayVisible,'Session end clears cursor state');
  WriteLn('PASS: one synchronized native cursor for remote motion, no input echo; local takeover and toolbar/outside-video guards; hover, DPI 96/192, observation, focus loss and session reset');
end;
procedure CheckFullscreenMotion(Viewer:TMacRemoteVideoForm;Probe:TProbe);
var V,Hit:NSView;R:TRect;P:NSPoint;Event:NSEvent;Before,I,J:Integer;Key:Word;
  Expanded,KeyReleased,ButtonReleased:Boolean;
  procedure MoveWithoutClick;
  begin
    R:=Viewer.ImageRemoteVideo.DestRect;
    V:=NSObject(Viewer.PanelVideo.Handle).lclContentView;
    P:=NSMakePoint(R.Left+R.Width div 2,R.Top+R.Height div 2);
    if not V.isFlipped then P.y:=V.bounds.size.height-P.y;
    P:=V.convertPoint_toView(P,nil);
    Event:=NSEvent.mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(
      NSMouseMoved,P,0,0,V.window.windowNumber,nil,0,0,0);
    NSRunLoop.currentRunLoop.runUntilDate(NSDate.dateWithTimeIntervalSinceNow(0.02));
    Check(V.window.firstResponder=V,
      'Video content must retain the native first responder after window style changes');
    Hit:=NSView(V.window.contentView).hitTest(
      NSView(V.window.contentView).superview.convertPoint_fromView(P,nil));
    Check(Hit=V,'Native hit test must reach video content');
    { Dispatch through NSApplication/NSWindow, as for physical mouse events;
      calling V.mouseMoved directly bypasses the first-responder regression. }
    Before:=Length(Probe.Events);NSApp.sendEvent(Event);
    Check((Length(Probe.Events)=Before+1) and
      (Probe.Events[High(Probe.Events)].Kind=riekPointerMove),
      'Native mouse movement must reach remote input without clicking');
  end;
begin
  Expanded:=Viewer.ToolbarPanel.Visible;
  NSApp.activateIgnoringOtherApps(True);
  TCocoaWSCustomForm.GetWindowFromHandle(Viewer).makeKeyAndOrderFront(nil);
  Application.ProcessMessages;
  Viewer.Perform(LM_ACTIVATE,WA_ACTIVE,0);Viewer.SetControlState(True);
  MoveWithoutClick;
  for I:=1 to 2 do begin
    if I=2 then begin
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,Viewer.Width,Viewer.Width*2);
      Viewer.FormResize(nil);
    end;
    { Opening the toolbar releases input before the Full screen action. }
    if not Viewer.ToolbarPanel.Visible then Viewer.CollapseButtonClick(nil);
    Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
    Check(Viewer.Input.Captured,'Fullscreen must resume authenticated remote input');
    MoveWithoutClick;
    Viewer.Input.KeyDown(VK_C,True,False,False,False);
    Viewer.Input.PointerButton(rpbLeft,True,True,False,False);
    Before:=Length(Probe.Events);
    Key:=VK_F11;Viewer.FormKeyDown(nil,Key,[]);Application.ProcessMessages;
    Check((Key=0) and Viewer.Input.Captured,'F11 restore must resume remote input');
    KeyReleased:=False;ButtonReleased:=False;
    for J:=Before to High(Probe.Events) do begin
      if (Probe.Events[J].Kind=riekKey) and
        (Probe.Events[J].Action=riaRelease) then KeyReleased:=True;
      if (Probe.Events[J].Kind=riekPointerButton) and
        (Probe.Events[J].Action=riaRelease) then ButtonReleased:=True;
    end;
    Check(KeyReleased and ButtonReleased,'Mode change must release held keys and buttons');
    MoveWithoutClick;
    Key:=VK_F11;Viewer.FormKeyDown(nil,Key,[]);Application.ProcessMessages;
    MoveWithoutClick;
    Key:=VK_ESCAPE;Viewer.FormKeyDown(nil,Key,[]);Application.ProcessMessages;
    MoveWithoutClick;
    Viewer.FormKeyUp(nil,Key,[]);
  end;
  Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,Viewer.Width,Viewer.Width div 2);
  Viewer.ToolbarPanel.Visible:=Expanded;Viewer.FormResize(nil);
  Viewer.FormDeactivate(nil);Before:=Length(Probe.Events);
  R:=Viewer.ImageRemoteVideo.DestRect;
  Viewer.ImageRemoteVideoMouseMove(nil,[],R.Left+R.Width div 2,R.Top+R.Height div 2);
  Check((not Viewer.Input.Captured) and (Length(Probe.Events)=Before),
    'Real focus loss must continue to release remote input');
  Viewer.SetControlState(False);
  Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
  Check(not Viewer.Input.Captured,'Fullscreen must not bypass the control grant');
  Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
  WriteLn('PASS: AppKit-dispatched mouse motion without click after toolbar/F11 fullscreen and Escape restore at 96/192 DPI; native first responder, focus-loss and permission gates');
end;
var Viewer: TMacRemoteVideoForm; Probe: TProbe; Frame: TDecodedVideoFrame;
    Normal,Work:TRect;Outer:NSRect; BaseHeight,X,Y,P:Integer;Native:TCocoaBitmap;
    R: TRect; WheelMessage: TLMMouseEvent; Key: Word; TextKey: TUTF8Char; Count: Integer;
begin
  try
    Application.Initialize;TestWorkAreas;TestLeds;
    Probe:=TProbe.Create; Viewer:=TCursorViewer.Create(nil);
    try
      Viewer.Input.OnInput:=@Probe.Receive;
      Viewer.Show; Application.ProcessMessages;
      Check((Viewer.ClientWidth=960) and (Viewer.ClientHeight=570),'Windows viewer client dimensions');
      Check(Viewer.ViewerStatusPanel.Height=30,'Windows status bar height');
      Check(Viewer.ControlToolbar.ButtonHeight=42,'Windows toolbar button height');
      Check(not Viewer.ToolbarPanel.Visible,'ToolbarPanel should initially be collapsed as on Windows');
      Viewer.CollapseButtonClick(nil);
      Check(Viewer.ToolbarPanel.Visible and (Viewer.CollapseTabPanel.Top=Viewer.ToolbarPanel.Height),'ToolbarPanel expansion');
      Check(Viewer.CollapseButton.Hint=StrViewerHideBar,'Expanded toolbar uses the shared Windows hint');
      CheckToolbarHover(Viewer);
      Normal:=Viewer.BoundsRect;
      Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
      Check(TCocoaWSCustomForm.GetWindowFromHandle(Viewer).isKeyWindow,
        'Fullscreen must retain the Cocoa key window for toolbar mouse movement');
      Check(Viewer.BorderStyle=bsNone,'Full screen border');
      Check(EqualRect(Viewer.BoundsRect,Viewer.Monitor.WorkareaRect),'Full screen must fit menu/Dock work area');
      CheckToolbarHover(Viewer);
      Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
      Check(TCocoaWSCustomForm.GetWindowFromHandle(Viewer).isKeyWindow,
        'Leaving fullscreen must restore the Cocoa key window');
      Check((Viewer.BorderStyle=bsSizeable) and EqualRect(Viewer.BoundsRect,Normal),'Full screen restore');
      CheckToolbarHover(Viewer);
      BaseHeight:=Viewer.ControlToolbar.ButtonHeight;
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,Viewer.Width,Viewer.Width*2);
      Viewer.FormResize(nil);Application.ProcessMessages;
      Check(Viewer.ControlToolbar.ButtonHeight=BaseHeight*2,'Logical DPI scaling');
      CheckToolbarHover(Viewer);
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,Viewer.Width,Viewer.Width div 2);
      Viewer.FormResize(nil);Application.ProcessMessages;
      Check(Viewer.ControlToolbar.ButtonHeight=BaseHeight,'Logical DPI round trip');
      CheckToolbarHover(Viewer);
      Viewer.CollapseButtonClick(nil);
      Check(Viewer.CollapseButton.Hint=StrViewerShowBar,'Collapsed toolbar uses the shared Windows hint');
      Frame:=Default(TDecodedVideoFrame); Frame.Width:=640; Frame.Height:=360; Frame.Stride:=2560;
      Frame.PixelFormat:=vpfBgra32; SetLength(Frame.Pixels,640*360*4);
      for Y:=0 to 359 do for X:=0 to 639 do begin
        P:=(Y*640+X)*4;
        Frame.Pixels[P]:=X mod 256;Frame.Pixels[P+1]:=Y mod 256;
        Frame.Pixels[P+2]:=(X+Y) mod 256;Frame.Pixels[P+3]:=255;
      end;
      Viewer.DisplayFrame(Frame);
      Application.ProcessMessages;
      Work:=Viewer.Monitor.WorkareaRect;
      Outer:=TCocoaWSCustomForm.GetWindowFromHandle(Viewer).frame;
      Check(Abs(2*Outer.origin.x+Outer.size.width-Work.Left-Work.Right)<=1,'Native horizontal center');
      Check(Abs(2*(NSScreen(NSScreen.screens.objectAtIndex(0)).frame.size.height-Outer.origin.y-Outer.size.height)+Outer.size.height-Work.Top-Work.Bottom)<=1,'Native vertical center');
      Check(Outer.size.width<=Work.Width*0.9+1,'Native window width cap');
      Check(Outer.size.height<=Work.Height*0.8+1,'Native title/status included in height cap');
      Check(Abs(Viewer.PanelVideo.Width*Double(Frame.Height)/Frame.Width-Viewer.PanelVideo.Height)<=1,'Actual video panel aspect');
      Check(Viewer.LabelSessionState.Caption=StrViewerActive,'Video status still waiting');
      WriteLn('Native initial size: ',Outer.size.width:0:0,'x',Outer.size.height:0:0,
        ' work area ',Work.Width,'x',Work.Height);
      Normal:=Viewer.BoundsRect;
      Viewer.DisplayFrame(Frame);
      Check(EqualRect(Normal,Viewer.BoundsRect),'Second frame resized viewer');
      Viewer.SetBounds(Viewer.Left+17,Viewer.Top+9,800,650);Normal:=Viewer.BoundsRect;
      Viewer.DisplayFrame(Frame);
      Check(EqualRect(Normal,Viewer.BoundsRect),'Frame undid manual resize');
      Key:=VK_F11;Viewer.FormKeyDown(nil,Key,[]);Application.ProcessMessages;
      Check((Key=0) and EqualRect(Viewer.BoundsRect,Viewer.Monitor.WorkareaRect),'F11 full screen');
      Viewer.DisplayFrame(Frame);
      Key:=VK_ESCAPE;Viewer.FormKeyDown(nil,Key,[]);Application.ProcessMessages;
      Check((Key=0) and EqualRect(Viewer.BoundsRect,Normal),'Escape restores manual bounds');
      Key:=VK_ESCAPE;Viewer.FormKeyUp(nil,Key,[]);Check(Key=0,'Consumed Escape keyup');
      Viewer.ClearVideo;Check(Viewer.LabelSessionState.Caption=StrViewerNoVideo,'New session waiting status');
      Viewer.DisplayFrame(Frame);Check(not EqualRect(Viewer.BoundsRect,Normal),'New session initial fit not reset');
      Native:=TCocoaBitmap(Viewer.ImageRemoteVideo.Picture.Bitmap.Handle);
      Check(Native.BitsPerSample=8,'Native bitmap must preserve 8-bit channels');
      Check(Native.ImageRep.colorSpace.isEqual(NSColorSpace.sRGBColorSpace),'Desktop bitmap must be tagged sRGB');
      { Cocoa stores the submitted BGRA data as RGBA. Test every level, not
        only a few saturated colors which conceal quantization. }
      for Y:=0 to 359 do for X:=0 to 639 do begin
        P:=Y*Native.BytesPerRow+X*4;
        Check((PByte(Native.Data)[P]=(X+Y) mod 256) and
          (PByte(Native.Data)[P+1]=Y mod 256) and
          (PByte(Native.Data)[P+2]=X mod 256) and
          (PByte(Native.Data)[P+3]=255),'Native RGB color precision');
      end;
      R:=Viewer.ImageRemoteVideo.DestRect;
      CheckFullscreenMotion(Viewer,Probe);
      SetLength(Probe.Events,0);
      R:=Viewer.ImageRemoteVideo.DestRect;
      Viewer.SetControlState(False);
      Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
      Check(Length(Probe.Events)=0,'GUI capture before grant');
      Viewer.SetControlState(True);
      if Viewer.Active then Check(Viewer.Input.Captured,'Initial remote input did not activate automatically');
      Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+100,R.Top+100);
      Check(Viewer.Input.Captured,'GUI click failed to focus/capture');
      Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],-10,-10);
      Check((Probe.Events[High(Probe.Events)].Kind=riekPointerButton) and
        (Probe.Events[High(Probe.Events)].Action=riaRelease),'GUI release outside image missing');
      Key:=VK_A; Viewer.FormKeyDown(Viewer,Key,[]);
      TextKey:='à'; Viewer.FormUTF8KeyPress(Viewer,TextKey);
      Check((TextKey='') and (Probe.Events[High(Probe.Events)].CodePoint=$E0),'GUI Unicode');
      Key:=VK_C; Viewer.FormKeyDown(Viewer,Key,[ssCtrl]);
      Check(Key=0,'GUI shortcut not consumed');
      Count:=Length(Probe.Events); Viewer.FormDeactivate(Viewer);
      Check(not Viewer.Input.Captured and (Length(Probe.Events)=Count+2),'GUI focus releases');
      Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+10,R.Top+10);
      Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],R.Left+10,R.Top+10);
      Count:=Length(Probe.Events);
      WheelMessage:=Default(TLMMouseEvent); WheelMessage.Msg:=LM_MOUSEWHEEL;
      WheelMessage.X:=R.Left+10; WheelMessage.Y:=R.Top+10; WheelMessage.WheelDelta:=-120;
      Viewer.ImageRemoteVideo.Dispatch(WheelMessage);
      Check((WheelMessage.Result<>0) and (Length(Probe.Events)=Count+2) and
        (Probe.Events[High(Probe.Events)].WheelDelta=-120),'GUI wheel coordinates');
      Viewer.SetControlState(False); Count:=Length(Probe.Events);
      Viewer.FormDeactivate(Viewer); Check(Length(Probe.Events)=Count,'GUI release after revoke');
      Viewer.Width:=700; Viewer.Height:=700; Application.ProcessMessages;
      R:=Viewer.ImageRemoteVideo.DestRect; Check(R.Top>0,'No letterbox after resize');
      Viewer.SetControlState(True);
      Viewer.FormDeactivate(Viewer);
      Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],5,0);
      Check(not Viewer.Input.Captured,'GUI letterbox captured input');
      Viewer.CollapseButtonClick(nil);Viewer.FormResize(nil);
      Check(Viewer.ToolbarPanel.Width<=Viewer.PanelVideo.ClientWidth,'ToolbarPanel exceeds narrow viewer');
      Check(Viewer.ToolbarPanel.Height>44,'ToolbarPanel should wrap on a narrow viewer');
      if ParamStr(1)='--preview' then begin
        Viewer.SetControlState(False);
        Viewer.ClientWidth:=960;Viewer.ClientHeight:=570;
        Viewer.OnDisconnect:=@Probe.ClosePreview;
        Application.Run;
      end;
      CheckRemoteCursor(Viewer,Probe);
      Viewer.ClearVideo;
      Viewer.ButtonFullScreenClick(nil);Viewer.DisplayFrame(Frame);Application.ProcessMessages;
      Check(EqualRect(Viewer.BoundsRect,Viewer.Monitor.WorkareaRect),'First frame must not exit full screen');
      Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
      Check(Viewer.Width<=Viewer.Monitor.WorkareaRect.Width*0.9+1,'First frame full screen normal restore');
      Viewer.ClearVideo;
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,96,192,Viewer.Width,Viewer.Width*2);
      Frame.Width:=360;Frame.Height:=640;Frame.Stride:=1440;
      Viewer.DisplayFrame(Frame);Application.ProcessMessages;
      Outer:=TCocoaWSCustomForm.GetWindowFromHandle(Viewer).frame;
      Check(Outer.size.height<=Viewer.Monitor.WorkareaRect.Height*0.8+1,'High DPI native height cap');
      Check(Abs(Viewer.PanelVideo.Width*Double(Frame.Height)/Frame.Width-Viewer.PanelVideo.Height)<=1,'High DPI portrait video aspect');
      Normal:=Viewer.BoundsRect;
      Frame.Width:=640;Frame.Height:=360;Frame.Stride:=2560;
      Viewer.DisplayFrame(Frame);
      Check(EqualRect(Viewer.BoundsRect,Normal),'Stream reconfiguration undid chosen bounds');
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,192,96,Viewer.Width,Viewer.Width div 2);
      Viewer.OnDisconnect:=@Probe.Disconnect;
      Key:=VK_F12;Viewer.FormKeyDown(nil,Key,[ssCtrl,ssAlt,ssShift]);
      Check((Key=0) and Probe.Disconnected,'Emergency stop shortcut');
      Viewer.Hide;
      CheckAssistantMinimize(Frame);
      WriteLn('PASS: 90/80 bounds, portrait monitors/video, DPI 96/120/144/192, first frame, manual resize, session reset, status and LED transitions');
      WriteLn('PASS: Cocoa work-area fullscreen/restore, sRGB profile and full 8-bit channel precision, control gate, image capture, outside release, Unicode, shortcut, focus loss, wheel and resized letterbox');
    finally Viewer.Free; Probe.Free; end;
  except on E: Exception do begin WriteLn(StdErr,E.Message); DumpExceptionBackTrace(StdErr); Halt(1); end; end;
end.
