{$IFDEF DARWIN}{$modeswitch objectivec1}{$ENDIF}
interface
uses {$IFDEF DARWIN}MacGpuVideoPresenter,{$ELSE}LinuxGpuVideoPresenter,{$ENDIF} LetsAssistVideoReceiverControl, GuiSessionQualityMonitor, LetsAssistDisplayModes, Types,LetsAssistStrings,Classes, SysUtils, LCLType, Forms, Controls, ExtCtrls, StdCtrls, Graphics, ComCtrls, Buttons, Menus, ImgList,
  LetsAssistVideoDecoderIntf, LetsAssistLclRemoteInput, LetsAssistRemoteInputIntf,
  LetsAssistCursorProtocol, LetsAssistViewerCursorSync, GuiRemoteCursor
  {$IFDEF DARWIN},MacRemoteCursorPresentation,MacToolbarTracking,MacGraphicControlHint,CocoaCursor
  {$ELSE},LinuxRemoteCursorPresentation{$ENDIF};
type
  TRemoteSessionForm = class(TForm)
    ViewerStatusPanel: TPanel;
    LabelSessionState: TLabel;
    PanelVideo: TPanel;
    ImageRemoteVideo: TImage;
    QualityMonitorPanel: TPanel;
    QualityMonitorNames: TLabel;
    QualityMonitorValues: TLabel;
    ToolbarPanel: TPanel;
    ControlToolbar: TToolBar;
    ButtonFullScreen: TToolButton;
    ButtonFiles: TToolButton;
    ButtonActions: TToolButton;
    ButtonDisplay: TToolButton;
    ButtonClose: TToolButton;
    CollapseTabPanel: TPanel;
    CollapseButton: TSpeedButton;
    DisplayMenu: TPopupMenu;
    ScreenResolutionMenu: TMenuItem;
    QualityMonitorItem: TMenuItem;
    VideoQualityMenu: TMenuItem;
    QualityItem: TMenuItem;
    BalancedItem: TMenuItem;
    DataSaverItem: TMenuItem;
    CodecMenu, CodecH264HardwareItem, CodecH264SoftwareItem,
      CodecHevcHardwareItem, CodecHevcSoftwareItem: TMenuItem;
    ActionsMenu: TPopupMenu;
    HideWallpaperItem: TMenuItem;
    ToolbarImages: TImageList;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure ImageRemoteVideoMouseLeave(Sender:TObject);
    procedure QualityMonitorClicked(Sender:TObject);
    procedure QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure PaintToolbarButton(Sender:TToolButton;State:Integer);
    {$IFDEF DARWIN}procedure PaintToolbarSurface(Sender:TObject);{$ENDIF}
    procedure PaintCollapseButton(Sender:TObject);
    procedure FormResize(Sender:TObject);
    procedure ButtonFullScreenClick(Sender:TObject);
    procedure CollapseButtonClick(Sender:TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormDeactivate(Sender: TObject);
    procedure ImageRemoteVideoMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
    procedure ImageRemoteVideoMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
    procedure ImageRemoteVideoMouseMove(Sender: TObject; Shift: TShiftState; X,Y: Integer);
    procedure ImageRemoteVideoMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure ButtonCloseClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure LocalToolbarMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure LocalToolbarMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
  private

    {$IFDEF DARWIN}
    FGpuPresenter:TMacGpuVideoPresenter;
    FGpuRef:IDecodedVideoFrameSink;
    {$ELSE}
    FGpuPresenter:TLinuxGpuVideoPresenter;
    {$ENDIF}

    FQualityMonitor:TSessionQualityMonitor;
    {$IFDEF DARWIN}FQualityMonitorHint:TMacGraphicControlHint;{$ENDIF}
    FFullScreen,FInitialWindowSized,FConsumedEscapeKey:Boolean;
    FNormalBounds:TRect;
    FNormalState:TWindowState;
    FOnDisconnect: TNotifyEvent;
    FInput: TLclRemoteInput;
    FGranted, FAutoCapturePending: Boolean;
    FRemoteCursorAvailable:Boolean;
    FLocalCursorPresentationActive:Boolean;
    FLocalPointerX,FLocalPointerY:Word;
    FLocalCursorTick:QWord;
    FReplicatedPointer:Boolean;
    FReplicatedPointerPosition:TPoint;
    {$IFDEF LINUX}FLinuxReplica,FLinuxLocalKnown:Boolean;FLinuxReplicaAnchor,FLinuxLastLocal:TPoint;{$ENDIF}
    FRemoteCursorState:TRemoteCursorState;
    FCursorOverlay:{$IFDEF DARWIN}TMacRemoteCursorOverlay{$ELSE}TLinuxRemoteCursorOverlay{$ENDIF};
    {$IFDEF DARWIN}FToolbarTracking:TMacToolbarTracking;{$ENDIF}
    FLastPointerTick: QWord;
    FMonitorPress,FMonitorMoved:Boolean;
    FMonitorDownPoint:TPoint;
    FMonitorDownShift:TShiftState;
    {$IFDEF LINUX}
    FOverlaysStyled,FMonitorHovered:Boolean;
    procedure MonitorMouseEnter(Sender:TObject);
    procedure MonitorMouseLeave(Sender:TObject);
    procedure StyleViewerOverlays;
    procedure LayoutVideoScale;
    function VideoDisplayRect:TRect;
    procedure VideoEventPoint(Sender:TObject;var X,Y:Integer);
    {$ENDIF}
    procedure LayoutGpuVideo;
    procedure PositionQualityMonitor;
    procedure FitInitialWindow(VideoWidth,VideoHeight:Integer);
    procedure ExitFullScreen(ResumeInput:Boolean=False);
    function CaptureVideoInput:Boolean;
    procedure ActivateInitialInput;
    procedure ReleaseRemoteInput;
    procedure UpdateStatus;
    procedure ApplyPointerCursor(X,Y:Integer);
    function PointerOverVideo(const P:TPoint;IncludeLocalOverlays:Boolean=False):Boolean;
    function LocalToolbarInputAllowed:Boolean;
    function MovePointer(X,Y: Integer): Boolean;
  protected
    function LocalPointerPosition:TPoint;virtual;
    function SetLocalPointerPosition(const P:TPoint):Boolean;virtual;
  public

    procedure RefreshGpuVideo;
    procedure InitializeGpuVideo(const LibraryPath:string;const Mailbox:IDecodedVideoFrameSink);
    function GpuFeedback:TVideoPresentationFeedback;
    {$IFDEF DARWIN}property GpuPresenter:TMacGpuVideoPresenter read FGpuPresenter;{$ENDIF}

    function QualityMonitorSampleDue(ANow:QWord):Boolean;
    procedure SetRemoteDesktopLayout(const Value:TDesktopLayout);
    procedure UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string;const ADecoder:string='--');
    procedure SetVideoQualitySelection(Index:Integer);
    procedure SetControlState(Granted: Boolean);
    procedure SetRemoteCursorState(const State:TRemoteCursorState);
    procedure RefreshPointerCursor;
    function RemoteCursorOverlayVisible:Boolean;
    {$IF defined(LETSASSIST_TEST_ACCESS) and defined(DARWIN)}
    property QualityMonitorHint:TMacGraphicControlHint read FQualityMonitorHint;
    {$endif}
    property Input: TLclRemoteInput read FInput;
    procedure DisplayFrame(const Frame: TDecodedVideoFrame);
    procedure ClearVideo;
    property OnDisconnect: TNotifyEvent read FOnDisconnect write FOnDisconnect;
  end;
implementation
uses {$IFDEF DARWIN}MacVideoPresentation,MacVideoDecoder,{$ELSE}LinuxVideoPresentation,LetsAssistNativeFFmpegDecoder,qt5,qtwidgets,{$ENDIF}
 GraphType,IntfGraphics,Math,{$IFDEF LINUX}Dynlibs,{$ENDIF}{$IFDEF DARWIN}CocoaAll,CocoaPrivate,CocoaGDIObjects,{$ENDIF}LCLIntf,GuiViewerGeometry,GuiLayout,GuiRemoteToolbar;

{$IFDEF LINUX}
{ Keep callback code loaded for the lifetime of Qt menu objects. }
type TMonitorPresentation=procedure(Panel:Pointer;Gpu:LongInt);cdecl;
var ViewerStyleLibrary:TLibHandle=NilHandle;
    SetMonitorPresentation:TMonitorPresentation=nil;
    SetToolbarPresentation:TMonitorPresentation=nil;
    SetMonitorMoveCursor:TMonitorPresentation=nil;
function TRemoteSessionForm.VideoDisplayRect:TRect;
var P:TPoint;
begin
  Result:=ImageRemoteVideo.DestRect;
  P:=ImageRemoteVideo.ClientToParent(Point(0,0),PanelVideo);
  OffsetRect(Result,P.X,P.Y);
end;
procedure TRemoteSessionForm.VideoEventPoint(Sender:TObject;var X,Y:Integer);
var P:TPoint;
begin
  if (Sender is TControl) and (Sender<>PanelVideo) then begin
    P:=TControl(Sender).ClientToParent(Point(X,Y),PanelVideo);X:=P.X;Y:=P.Y;
  end;
end;
procedure TRemoteSessionForm.LayoutVideoScale;
begin
  ImageRemoteVideo.Align:=alClient;
end;
{$ENDIF}

procedure TRemoteSessionForm.RefreshGpuVideo;
{$IFDEF LINUX}var Frame:TDecodedVideoFrame;{$ENDIF}
begin
 {$IFDEF LINUX}
 if Assigned(FGpuPresenter) and FGpuPresenter.TakeFallback(Frame) then
   try DisplayFrame(Frame);finally ClearDecodedVideoFrame(Frame);end;
 {$ENDIF}
 LayoutGpuVideo;
end;
procedure TRemoteSessionForm.InitializeGpuVideo(const LibraryPath:string;const Mailbox:IDecodedVideoFrameSink);
begin
 {$IFDEF DARWIN}
 FGpuPresenter:=nil;FGpuRef:=nil;
 PanelVideo.HandleNeeded;
 QualityMonitorPanel.HandleNeeded;
 { The monitor must have its own backing layer; otherwise Cocoa can draw its
   labels into the parent bitmap underneath the new Metal child view. }
 NSView(QualityMonitorPanel.Handle).setWantsLayer(True);
 try
  FGpuPresenter:=TMacGpuVideoPresenter.Create(LibraryPath,
    Pointer(NSObject(PanelVideo.Handle).lclContentView),Mailbox);
  FGpuRef:=FGpuPresenter;
 except on E:Exception do begin FGpuPresenter:=nil;WriteLn(StdErr,'GPU viewer fallback: '+E.Message);end;end;
 {$ELSE}
 FreeAndNil(FGpuPresenter);PanelVideo.HandleNeeded;
 try FGpuPresenter:=TLinuxGpuVideoPresenter.Create(LibraryPath,Pointer(TQtWidget(PanelVideo.Handle).Widget));
 except on E:Exception do WriteLn(StdErr,'GPU viewer fallback: '+E.Message);end;
 {$ENDIF}
end;
procedure TRemoteSessionForm.LayoutGpuVideo;
{$IFDEF LINUX}var Areas:array of TRect;R:TRect;
 procedure Add(Control:TControl);
 begin if Control.Visible then begin SetLength(Areas,Length(Areas)+1);Areas[High(Areas)]:=Control.BoundsRect;end;end;
{$ENDIF}
begin
 {$IFDEF LINUX}
 if FOverlaysStyled and Assigned(SetMonitorPresentation) and (ImageRemoteVideo.Picture.Width>0) then
  SetMonitorPresentation(TQtWidget(QualityMonitorPanel.Handle).Widget,Ord(ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic));
 if FOverlaysStyled and Assigned(SetToolbarPresentation) then begin
  SetToolbarPresentation(TQtWidget(ToolbarPanel.Handle).Widget,Ord(ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic));
  SetToolbarPresentation(TQtWidget(CollapseTabPanel.Handle).Widget,Ord(ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic));
 end;
 if Assigned(FGpuPresenter) then begin
  R:=VideoDisplayRect;Areas:=nil;Add(ToolbarPanel);Add(CollapseTabPanel);
  FGpuPresenter.SetOverlays(R,Areas);
  FGpuPresenter.SetTranslucentOverlay(R,QualityMonitorPanel.BoundsRect,QualityMonitorPanel.Visible);
 end;
 {$ENDIF}
 if Assigned(FGpuPresenter) then FGpuPresenter.Layout({$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF},
   Visible and (WindowState<>wsMinimized) and (ImageRemoteVideo.Picture.Width>0)
   {$IFDEF LINUX}and (ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic){$ENDIF});
end;
function TRemoteSessionForm.GpuFeedback:TVideoPresentationFeedback;
begin
 Result:=Default(TVideoPresentationFeedback);
 if Assigned(FGpuPresenter) then Result:=FGpuPresenter.Feedback;
end;

constructor TRemoteSessionForm.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);FormCreate(Self);
  {$IFDEF LINUX}
  { Qt's panel wrapper selects NoFocus for non-tab-stop panels. The video
    surface must receive real keyboard focus before the sender captures input. }
  PanelVideo.TabStop:=True;
  ImageRemoteVideo.AntialiasingMode:=amOn;
  ToolbarPanel.BringToFront;CollapseTabPanel.BringToFront;QualityMonitorPanel.BringToFront;
  {$ENDIF}
  OnUTF8KeyPress:=@FormUTF8KeyPress;
  CollapseButton.OnClick:=@CollapseButtonClick;
  { Keep the original controls; unsupported platform integrations stay disabled. }
  ButtonFiles.Enabled:=False;VideoQualityMenu.Enabled:=False;
  FQualityMonitor:=TSessionQualityMonitor.Create(Self,PanelVideo,QualityMonitorPanel,
    QualityMonitorNames,QualityMonitorValues,QualityMonitorItem,ToolbarPanel,CollapseTabPanel,@ReleaseRemoteInput);
{$IFDEF DARWIN}  FQualityMonitorHint:=TMacGraphicControlHint.CreateBound(Self,QualityMonitorPanel);{$ENDIF}
{$IFDEF DARWIN}  FQualityMonitorHint.InputAllowed:=@LocalToolbarInputAllowed;{$ENDIF}
  HideWallpaperItem.Enabled:=False;
  ControlToolbar.OnPaintButton:=@PaintToolbarButton;
  CollapseButton.OnPaint:=@PaintCollapseButton;
  {$IFDEF DARWIN}
  ToolbarPanel.OnPaint:=@PaintToolbarSurface;
  CollapseTabPanel.OnPaint:=@PaintToolbarSurface;
  ControlToolbar.OnPaint:=@PaintToolbarSurface;
  NSView(ToolbarPanel.Handle).setWantsLayer(True);
  NSView(CollapseTabPanel.Handle).setWantsLayer(True);
  NSView(ControlToolbar.Handle).setWantsLayer(True);
  NSView(ToolbarPanel.Handle).layer.setOpaque(False);
  NSView(CollapseTabPanel.Handle).layer.setOpaque(False);
  NSView(ControlToolbar.Handle).layer.setOpaque(False);
  {$ENDIF}
end;
destructor TRemoteSessionForm.Destroy;
begin FormDestroy(Self);inherited Destroy;end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseLeave(Sender:TObject);
begin ImageRemoteVideo.Cursor:=crDefault;PanelVideo.Cursor:=crDefault;end;
procedure TRemoteSessionForm.SetRemoteDesktopLayout(const Value:TDesktopLayout);
begin if Assigned(FQualityMonitor) then FQualityMonitor.SetRemoteDesktopLayout(Value);end;
procedure TRemoteSessionForm.PositionQualityMonitor;
var R:TRect;
begin
  R:={$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF};
  if Assigned(FQualityMonitor) then FQualityMonitor.Layout(ImageRemoteVideo.Picture.Width,
    ImageRemoteVideo.Picture.Height,ToolbarPanel.Visible,False,@R,
    ToolbarPanel.Height);
{$IFDEF DARWIN}  if Assigned(FQualityMonitorHint) then FQualityMonitorHint.Refresh;{$ENDIF}
  { Older assisted peers do not send desktop layout: retain their conservative
    toolbar-height inset. Updated peers supply the actual remote menu ratio. }
end;
procedure TRemoteSessionForm.SetVideoQualitySelection(Index:Integer);
begin QualityItem.Checked:=Index=0;BalancedItem.Checked:=Index=1;DataSaverItem.Checked:=Index=2;end;
procedure TRemoteSessionForm.QualityMonitorClicked(Sender:TObject);
begin FQualityMonitor.QualityMonitorClicked(Sender);PositionQualityMonitor;end;
{$IFDEF LINUX}
procedure TRemoteSessionForm.MonitorMouseEnter(Sender:TObject);
begin FMonitorHovered:=True;RefreshPointerCursor;end;
procedure TRemoteSessionForm.MonitorMouseLeave(Sender:TObject);
begin
 FMonitorHovered:=False;RefreshPointerCursor;
 if Assigned(SetMonitorMoveCursor) then SetMonitorMoveCursor(TQtWidget(QualityMonitorPanel.Handle).Widget,0);
end;
{$ENDIF}
procedure TRemoteSessionForm.QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
var P:TPoint;
begin
  if not LocalToolbarInputAllowed then Exit;
  P:=TControl(Sender).ClientToParent(Point(X,Y),PanelVideo);
  if Button<>mbLeft then begin ImageRemoteVideoMouseDown(ImageRemoteVideo,Button,Shift,P.X-ImageRemoteVideo.Left,P.Y-ImageRemoteVideo.Top);Exit;end;
  FMonitorPress:=True;FMonitorMoved:=False;FMonitorDownPoint:=P;FMonitorDownShift:=Shift;
  FReplicatedPointer:=False;FQualityMonitor.SetPointerPassthrough(False);
  FQualityMonitor.QualityMonitorMouseDown(Sender,Button,Shift,X,Y);
  RefreshPointerCursor;
end;
procedure TRemoteSessionForm.QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
var P:TPoint;
begin
  if not LocalToolbarInputAllowed then begin RefreshPointerCursor;Exit;end;
  FReplicatedPointer:=False;FQualityMonitor.SetPointerPassthrough(False);
  {$IFDEF LINUX}FMonitorHovered:=True;{$ENDIF}
  if FMonitorPress then begin
    P:=TControl(Sender).ClientToParent(Point(X,Y),PanelVideo);
    if (Abs(P.X-FMonitorDownPoint.X)>Mouse.DragThreshold) or
       (Abs(P.Y-FMonitorDownPoint.Y)>Mouse.DragThreshold) then FMonitorMoved:=True;
    if FMonitorMoved then FQualityMonitor.QualityMonitorMouseMove(Sender,Shift,X,Y);
  end else
  FQualityMonitor.QualityMonitorMouseMove(Sender,Shift,X,Y);
  {$IFDEF LINUX}LayoutGpuVideo;{$ENDIF}
  if FGranted and FInput.Captured and not FQualityMonitor.Dragging then begin
    P:=TControl(Sender).ClientToParent(Types.Point(X,Y),PanelVideo);
    ImageRemoteVideoMouseMove(PanelVideo,Shift,P.X,P.Y);
  end;
  RefreshPointerCursor;
  {$IFDEF LINUX}if Assigned(SetMonitorMoveCursor) then
    SetMonitorMoveCursor(TQtWidget(QualityMonitorPanel.Handle).Widget,1);{$ENDIF}
end;
procedure TRemoteSessionForm.QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
var ForwardClick:Boolean;P:TPoint;
begin
  P:=TControl(Sender).ClientToParent(Point(X,Y),PanelVideo);
  if Button<>mbLeft then begin ImageRemoteVideoMouseUp(ImageRemoteVideo,Button,Shift,P.X-ImageRemoteVideo.Left,P.Y-ImageRemoteVideo.Top);Exit;end;
  ForwardClick:=FMonitorPress and not FMonitorMoved and
    (Abs(P.X-FMonitorDownPoint.X)<=Mouse.DragThreshold) and
    (Abs(P.Y-FMonitorDownPoint.Y)<=Mouse.DragThreshold);
  FMonitorPress:=False;
  FQualityMonitor.QualityMonitorMouseUp(Sender,Button,Shift,X,Y);
  if ForwardClick and FGranted and LocalToolbarInputAllowed then begin
    ImageRemoteVideoMouseDown(ImageRemoteVideo,Button,FMonitorDownShift,FMonitorDownPoint.X-ImageRemoteVideo.Left,FMonitorDownPoint.Y-ImageRemoteVideo.Top);
    ImageRemoteVideoMouseUp(ImageRemoteVideo,Button,Shift,FMonitorDownPoint.X-ImageRemoteVideo.Left,FMonitorDownPoint.Y-ImageRemoteVideo.Top);
  end;
end;
function TRemoteSessionForm.QualityMonitorSampleDue(ANow:QWord):Boolean;
begin Result:=Assigned(FQualityMonitor) and FQualityMonitor.QualityMonitorSampleDue(ANow);end;
procedure TRemoteSessionForm.UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string;const ADecoder:string);
begin
  FQualityMonitor.UpdateQualityMonitor(ANow,ABytes,AFrames,ACodec,ANetBird,ARendezvous,AProxy,ADecoder);
{$IFDEF DARWIN}  FQualityMonitorHint.Refresh;{$ENDIF}
end;

type TAccessibleToolButton=class(TToolButton);
  TAccessibleSpeedButton=class(TSpeedButton);
const ToolbarHoverColor=$F0E6DA;
{$IFDEF DARWIN}
procedure PaintMacToolbarBackground(Canvas:TCanvas;const R:TRect;Alpha:CGFloat);
var Context:CGContextRef;
begin
  Context:=TCocoaContext(Canvas.Handle).CGContext;
  if Context=nil then Exit;
  CGContextSaveGState(Context);
  CGContextSetBlendMode(Context,kCGBlendModeCopy);
  CGContextSetRGBFillColor(Context,1,1,1,Alpha);
  CGContextFillRect(Context,CGRectMake(R.Left,R.Top,R.Right-R.Left,R.Bottom-R.Top));
  CGContextRestoreGState(Context);
end;

procedure TRemoteSessionForm.PaintToolbarSurface(Sender:TObject);
begin
  if Sender=ControlToolbar then
    PaintMacToolbarBackground(ControlToolbar.Canvas,ControlToolbar.ClientRect,0.88)
  else
    PaintMacToolbarBackground(TPanel(Sender).Canvas,TPanel(Sender).ClientRect,0);
end;
{$ENDIF}

procedure TRemoteSessionForm.PaintCollapseButton(Sender:TObject);
var C:TCanvas;
begin
  { Use the same light-toolbar hover as the other original controls,
    independently of Cocoa's dark speed-button theme. }
  C:=CollapseButton.Canvas;
  C.Brush.Style:=bsSolid;
  C.Brush.Color:=ControlToolbar.Color;
  if CollapseButton.Enabled and
    TAccessibleSpeedButton(CollapseButton).MouseInControl then
    C.Brush.Color:=ToolbarHoverColor;
  {$IFDEF DARWIN}if C.Brush.Color=clWhite then
    PaintMacToolbarBackground(C,CollapseButton.ClientRect,0.88)
  else{$ENDIF}
    C.FillRect(CollapseButton.ClientRect);
  C.Brush.Style:=bsClear;
  C.Font.Assign(CollapseButton.Font);
  C.TextOut((CollapseButton.Width-C.TextWidth(CollapseButton.Caption)) div 2,
    (CollapseButton.Height-C.TextHeight(CollapseButton.Caption)) div 2,
    CollapseButton.Caption);
end;
procedure TRemoteSessionForm.PaintToolbarButton(Sender:TToolButton;State:Integer);
var C:TCanvas; IconSize,Gap:Integer;
begin
  { Cocoa dark mode otherwise paints disabled captions white on this shared
    Windows light toolbar. Keep the LCL controls, icons and logical metrics. }
  C:=TAccessibleToolButton(Sender).Canvas;
  C.Brush.Style:=bsSolid;
  C.Brush.Color:=clWhite;
  if Sender.Enabled and (State in [2,3]) then C.Brush.Color:=ToolbarHoverColor;
  {$IFDEF DARWIN}if C.Brush.Color=clWhite then
    PaintMacToolbarBackground(C,Sender.ClientRect,0.88)
  else{$ENDIF}
    C.FillRect(Sender.ClientRect);
  C.Brush.Style:=bsClear;
  C.Font.Assign(ControlToolbar.Font);
  if Sender.Enabled then C.Font.Color:=5718040 else C.Font.Color:=$808080;
  IconSize:=MulDiv(24,ControlToolbar.Font.PixelsPerInch,96);
  Gap:=MulDiv(4,ControlToolbar.Font.PixelsPerInch,96);
  ToolbarImages.ResolutionForPPI[24,ControlToolbar.Font.PixelsPerInch,
    Sender.GetCanvasScaleFactor].Draw(C,Gap,(Sender.Height-IconSize) div 2,Sender.ImageIndex,Sender.Enabled);
  C.TextOut(IconSize+Gap*2,(Sender.Height-C.TextHeight(Sender.Caption)) div 2,Sender.Caption);
end;
procedure TRemoteSessionForm.FormResize(Sender:TObject);
begin
  if not Assigned(ControlToolbar) or not Assigned(CollapseTabPanel) then Exit;
  {$IFDEF LINUX}LayoutVideoScale;{$ENDIF}
  LayoutRemoteToolbar(PanelVideo,ToolbarPanel,CollapseTabPanel,ControlToolbar,
    ButtonFullScreen,ButtonFiles,ButtonActions,ButtonDisplay,ButtonClose,
    ToolbarPanel.Visible);
{$IFDEF DARWIN}  if Assigned(FToolbarTracking) then FToolbarTracking.Update(ControlToolbar,CollapseButton);{$ENDIF}
  PositionQualityMonitor;
  LayoutGpuVideo;
end;
procedure TRemoteSessionForm.CollapseButtonClick(Sender:TObject);
begin
  ReleaseRemoteInput;
  SetRemoteToolbarExpanded(ToolbarPanel,CollapseButton,not ToolbarPanel.Visible);
  FormResize(Self);
end;
procedure TRemoteSessionForm.ButtonFullScreenClick(Sender:TObject);
begin
  if FFullScreen then begin ExitFullScreen(True);Exit;end;
  ReleaseRemoteInput;
  FNormalBounds:=BoundsRect;FNormalState:=WindowState;
  if FNormalState=wsFullScreen then FNormalState:=wsNormal;
  FFullScreen:=True;
  WindowState:=wsNormal;
  {$IFDEF DARWIN}BorderStyle:=bsNone;{$ENDIF}
  { Qt fullscreen hides decorations itself. Changing LCL BorderStyle here
    recreates native widgets and invalidates the child OpenGL renderer. }
  { Cocoa keeps the menu bar and Dock visible in this borderless mode. }
  {$IFDEF DARWIN}BoundsRect:=Monitor.WorkareaRect;{$ELSE}WindowState:=wsFullScreen;{$ENDIF}
  ButtonFullScreen.Caption:=StrViewerWindow;FormResize(Self);
  { Changing the native window style releases held keys/buttons. Restore the
    authenticated input after that transition, without requiring a click. }
  FAutoCapturePending:=FGranted;ActivateInitialInput;
end;
procedure TRemoteSessionForm.ExitFullScreen(ResumeInput:Boolean);
begin
  if not FFullScreen then Exit;
  if ResumeInput then ReleaseRemoteInput;
  FFullScreen:=False;WindowState:=wsNormal;
  {$IFDEF DARWIN}BorderStyle:=bsSizeable;{$ENDIF}
  BoundsRect:=FNormalBounds;WindowState:=FNormalState;
  ButtonFullScreen.Caption:=StrViewerFullScreen;FormResize(Self);
  { Closing/resetting a session uses the default False; only a user's mode
    change resumes input, subject to the normal active/visible/grant gates. }
  if ResumeInput then begin FAutoCapturePending:=FGranted;ActivateInitialInput;end;
end;
procedure TRemoteSessionForm.FitInitialWindow(VideoWidth,VideoHeight:Integer);
var R,Work:TRect; {$IFDEF DARWIN}NativeFrame,Content:NSRect;{$ENDIF} NativeTitle:Integer;
begin
  if FInitialWindowSized or (VideoWidth<=0) or (VideoHeight<=0) then Exit;
  HandleNeeded;
  if not Visible and (Owner is TCustomForm) then
    Work:=TCustomForm(Owner).Monitor.WorkareaRect
  else Work:=Monitor.WorkareaRect;
  Position:=poDesigned;
  {$IFDEF DARWIN}
  Content:=NSMakeRect(0,0,ClientWidth,ClientHeight);
  NativeFrame:=NSWindow.frameRectForContentRect_styleMask(Content,NSTitledWindowMask or NSResizableWindowMask);
  NativeTitle:=Round(NativeFrame.size.height-Content.size.height);
  {$ELSE}NativeTitle:=0;{$ENDIF}
  R:=InitialViewerBounds(Work,Width-ClientWidth,
    Height-ClientHeight+ViewerStatusPanel.Height+NativeTitle,VideoWidth,VideoHeight);
  { LCL Cocoa Height excludes the native title bar. InitialViewerBounds reserves
    it in the outer rectangle; SetBounds takes the content height. }
  Dec(R.Bottom,NativeTitle);
  FInitialWindowSized:=True;
  if FFullScreen then FNormalBounds:=R
  else begin
    WindowState:=wsNormal;
    BoundsRect:=R;
  end;
end;
procedure TRemoteSessionForm.DisplayFrame(const Frame: TDecodedVideoFrame);
var Raw: TRawImage; Image: TLazIntfImage; GeometryChanged:Boolean;
   View:TDecodedVideoFrame;
   Compat:TDecodedVideoFrame;{$IFDEF DARWIN}Geometry:TMacVideoGeometryGraphic;{$ELSE}Geometry:TLinuxVideoGeometryGraphic;{$ENDIF}Gpu:Boolean;
begin
  ValidateDecodedVideoFrame(Frame);
  {$IFDEF LINUX}if not FOverlaysStyled then StyleViewerOverlays;{$ENDIF}

  {$IFDEF DARWIN}
  Gpu:=Assigned(FGpuPresenter) and FGpuPresenter.Enabled and (MacDecodedPixelBuffer(Frame)<>nil);
  if Assigned(Frame.Surface) and not Gpu and (MacDecodedPixelBuffer(Frame)<>nil) then begin
    Compat:=Frame;Compat.Surface:=nil;
    try Frame.Surface.Materialize(Compat.Pixels,Compat.Stride);DisplayFrame(Compat);
    finally ClearDecodedVideoFrame(Compat);end;
    Exit;
  end;
  if not Gpu then begin

  if Assigned(Frame.Surface) then begin
    if not TryMacDecodedFrameView(Frame,View) then
    {$ELSE}
    Gpu:=Assigned(FGpuPresenter) and (NativeDecodedPixelBuffer(Frame)<>nil) and FGpuPresenter.Submit(Frame);
    if Assigned(Frame.Surface) and not Gpu and (NativeDecodedPixelBuffer(Frame)<>nil) then begin
      Compat:=Frame;Compat.Surface:=nil;
      try Frame.Surface.Materialize(Compat.Pixels,Compat.Stride);DisplayFrame(Compat);
      finally ClearDecodedVideoFrame(Compat);end;
      Exit;
    end;
    if not Gpu then begin
    if Assigned(Frame.Surface) then begin
    if not TryNativeDecodedFrameView(Frame,View) then
    {$ENDIF}
      raise EVideoDecoder.Create('Unsupported native frame surface');
    { The outer frame retains the lease throughout this synchronous copy to
      the independent Cocoa bitmap. Never wipe the borrowed pixel view. }
    DisplayFrame(View);
    Exit;
  end;

  if (Length(Frame.Pixels) = 0) or (Frame.Stride <> Frame.Width*4) then
    raise EVideoDecoder.Create('Display requires packed BGRA pixels');
  end;
  GeometryChanged:=(ImageRemoteVideo.Picture.Width<>Frame.Width) or
    (ImageRemoteVideo.Picture.Height<>Frame.Height);
  if not Visible then FQualityMonitor.BeginInitialPlacement;

  {$IFDEF DARWIN}
  if Gpu then begin
    if GeometryChanged or not (ImageRemoteVideo.Picture.Graphic is TMacVideoGeometryGraphic) then begin
      Geometry:=TMacVideoGeometryGraphic.Create;
      try Geometry.Width:=Frame.Width;Geometry.Height:=Frame.Height;ImageRemoteVideo.Picture.Graphic:=Geometry;
      finally Geometry.Free;end;
    end;
  end else begin
    LayoutGpuVideo; { Disable the native view before drawing the bitmap fallback. }
    if ImageRemoteVideo.Picture.Graphic is TMacVideoGeometryGraphic then
      ImageRemoteVideo.Picture.Clear;

  LoadMacDesktopBitmap(ImageRemoteVideo.Picture.Bitmap,Frame);

  end;
  {$ELSE}
  if Gpu then begin
    if GeometryChanged or not (ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic) then begin
      Geometry:=TLinuxVideoGeometryGraphic.Create;
      try Geometry.Width:=Frame.Width;Geometry.Height:=Frame.Height;ImageRemoteVideo.Picture.Graphic:=Geometry;
      finally Geometry.Free;end;
    end;
  end else begin
    if ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic then ImageRemoteVideo.Picture.Clear;
    if Assigned(FGpuPresenter) then FGpuPresenter.Reset;
    LoadLinuxDesktopBitmap(ImageRemoteVideo.Picture.Bitmap,Frame);
  end;
  {$ENDIF}

  {$IFDEF LINUX}LayoutVideoScale;{$ENDIF}
  FitInitialWindow(Frame.Width,Frame.Height);
  if GeometryChanged then PositionQualityMonitor;
  if not Visible then begin
    { Match Windows ShowRemoteWindow when reusing the viewer. Hiding the
      toolbar before rebuilding Cocoa tracking also clears the previous
      session's hovered item (typically Disconnect). }
    SetRemoteToolbarExpanded(ToolbarPanel,CollapseButton,False);
    ActiveControl:=nil;
    FormResize(Self);
    Show;BringToFront;
    FormResize(Self);
{$IFDEF DARWIN}    FToolbarTracking.Update(ControlToolbar,CollapseButton);{$ENDIF}
    { Same first-frame behavior as Windows ShowRemoteWindow. Subsequent frames
      must not minimize Home again if the user restores it during the session. }
    if Owner is TForm then MinimizeForm(TForm(Owner));
  end;
  { ClearVideo can reset a session while the viewer is still visible. Finish
    the initial placement for that path as well as the first Show. }
  FQualityMonitor.CompleteInitialPlacement;
  LayoutGpuVideo;
  ActivateInitialInput;
  UpdateStatus;
end;
procedure TRemoteSessionForm.ClearVideo;
begin
  {$IFDEF LINUX}FLinuxReplica:=False;FLinuxLocalKnown:=False;{$ENDIF}
  FReplicatedPointer:=False;
  if Assigned(FQualityMonitor) then FQualityMonitor.BeginInitialPlacement;
  SetRemoteDesktopLayout(Default(TDesktopLayout));

  if Assigned(FGpuPresenter) then FGpuPresenter.Reset;

  if Assigned(FQualityMonitor) then begin FQualityMonitor.EndQualityDrag;FQualityMonitor.ResetQualityMonitor;end;
  QualityMonitorPanel.Visible:=False;
  FRemoteCursorAvailable:=False;FLocalCursorPresentationActive:=False;FLocalCursorTick:=0;FCursorOverlay.Hide;ImageRemoteVideoMouseLeave(Self);ExitFullScreen;
  {$IFDEF LINUX}
  WindowState:=wsNormal;
  if HandleAllocated then QWidget_setWindowState(TQtWidget(Handle).Widget,QtWindowNoState);
  {$ENDIF}
  FInitialWindowSized:=False; FInput.SetPermission(False); FAutoCapturePending:=False; ImageRemoteVideo.Picture.Clear; PositionQualityMonitor; FGranted:=False; UpdateStatus; end;
procedure TRemoteSessionForm.ButtonCloseClick(Sender: TObject);
begin FormDeactivate(Self); if Assigned(FOnDisconnect) then FOnDisconnect(Self); end;
procedure TRemoteSessionForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin FormDeactivate(Self); ExitFullScreen; CloseAction := caHide; if Assigned(FOnDisconnect) then FOnDisconnect(Self); end;

{$IFDEF LINUX}
procedure TRemoteSessionForm.StyleViewerOverlays;
type TStyle=procedure(Panel,Actions,Display:Pointer);cdecl;
var Style:TStyle;
begin
  if ViewerStyleLibrary=NilHandle then ViewerStyleLibrary:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
  if ViewerStyleLibrary<>NilHandle then begin
   Pointer(Style):=GetProcedureAddress(ViewerStyleLibrary,'la_linux_style_viewer_overlays');
   Pointer(SetMonitorPresentation):=GetProcedureAddress(ViewerStyleLibrary,'la_linux_set_monitor_presentation');
   Pointer(SetToolbarPresentation):=GetProcedureAddress(ViewerStyleLibrary,'la_linux_set_toolbar_presentation');
   Pointer(SetMonitorMoveCursor):=GetProcedureAddress(ViewerStyleLibrary,'la_linux_monitor_move_cursor');
   if Assigned(Style) then begin
    QualityMonitorPanel.HandleNeeded;
    Style(TQtWidget(QualityMonitorPanel.Handle).Widget,nil,nil);
   end;
  end;
  FOverlaysStyled:=True;
end;
{$ENDIF}
procedure TRemoteSessionForm.FormCreate(Sender: TObject);
begin
  {$IFDEF LINUX}
  QualityMonitorPanel.OnMouseEnter:=@MonitorMouseEnter;QualityMonitorPanel.OnMouseLeave:=@MonitorMouseLeave;
  QualityMonitorNames.OnMouseEnter:=@MonitorMouseEnter;QualityMonitorNames.OnMouseLeave:=@MonitorMouseLeave;
  QualityMonitorValues.OnMouseEnter:=@MonitorMouseEnter;QualityMonitorValues.OnMouseLeave:=@MonitorMouseLeave;
  {$ENDIF}
  FInput:=TLclRemoteInput.Create;
  FCursorOverlay:={$IFDEF DARWIN}TMacRemoteCursorOverlay{$ELSE}TLinuxRemoteCursorOverlay{$ENDIF}.Create;
{$IFDEF DARWIN}  FToolbarTracking:=TMacToolbarTracking.Create(@LocalToolbarInputAllowed);{$ENDIF}
  SetRemoteToolbarExpanded(ToolbarPanel,CollapseButton,False);
  FormResize(Self);
end;
procedure TRemoteSessionForm.FormDestroy(Sender: TObject);
begin
  {$IFDEF LINUX}if Assigned(SetMonitorMoveCursor) and QualityMonitorPanel.HandleAllocated then
    SetMonitorMoveCursor(TQtWidget(QualityMonitorPanel.Handle).Widget,0);{$ENDIF}
  {$IFDEF DARWIN}FGpuPresenter:=nil;FGpuRef:=nil;FreeAndNil(FQualityMonitorHint);{$ELSE}FreeAndNil(FGpuPresenter);{$ENDIF}
  FreeAndNil(FQualityMonitor);{$IFDEF DARWIN}FreeAndNil(FToolbarTracking);{$ENDIF}FreeAndNil(FCursorOverlay);FreeAndNil(FInput);end;
procedure TRemoteSessionForm.UpdateStatus;
begin
  if ImageRemoteVideo.Picture.Width=0 then LabelSessionState.Caption:=StrViewerNoVideo
  else LabelSessionState.Caption:=StrViewerActive;
end;
function TRemoteSessionForm.CaptureVideoInput:Boolean;
{$IFDEF DARWIN}var VideoView:NSView;{$ENDIF}
begin
  Result:=False;
  PanelVideo.SetFocus;
  { AppKit resets the first responder to NSWindow when changing its style.
    LCL may still consider PanelVideo focused, so SetFocus alone does not
    restore native mouse-move delivery to the video view. }
  {$IFDEF DARWIN}
  VideoView:=NSObject(PanelVideo.Handle).lclContentView;
  if not Assigned(VideoView) or not Assigned(VideoView.window) or
    not VideoView.window.makeFirstResponder(VideoView) then Exit;
  {$ELSE}
  if not PanelVideo.Focused then Exit;
  {$ENDIF}
  FInput.Capture;
  Result:=FInput.Captured;
end;
procedure TRemoteSessionForm.ActivateInitialInput;
begin
  if not FAutoCapturePending or not Active or not Visible or
    (ImageRemoteVideo.Picture.Width=0) then Exit;
  FAutoCapturePending:=not CaptureVideoInput;
end;
procedure TRemoteSessionForm.SetControlState(Granted: Boolean);
begin
  if Granted and not FGranted then FAutoCapturePending:=True;
  if not Granted then begin FAutoCapturePending:=False;FLocalCursorPresentationActive:=False;{$IFDEF LINUX}FLinuxReplica:=False;{$ENDIF}end;
  if not Granted then FMonitorPress:=False;
  FGranted:=Granted;
  FInput.SetPermission(Granted);
  ActivateInitialInput;
  RefreshPointerCursor;
  UpdateStatus;
end;
procedure TRemoteSessionForm.ReleaseRemoteInput;
begin
  {$IFDEF LINUX}FLinuxReplica:=False;FLinuxLocalKnown:=False;{$ENDIF}
  FReplicatedPointer:=False;
  if Assigned(FQualityMonitor) then FQualityMonitor.SetPointerPassthrough(False);
  FAutoCapturePending:=False;
  if Assigned(FInput) then FInput.Release;
  ImageRemoteVideoMouseLeave(Self);
  if Assigned(FCursorOverlay) then FCursorOverlay.Hide;
  UpdateStatus;
end;
procedure TRemoteSessionForm.FormDeactivate(Sender: TObject);
begin
  FMonitorPress:=False;{$IFDEF LINUX}FMonitorHovered:=False;{$ENDIF}
  if Assigned(FQualityMonitor) then FQualityMonitor.EndQualityDrag;
  FLocalCursorPresentationActive:=False;
  ReleaseRemoteInput;
  {$IFDEF LINUX}if Assigned(SetMonitorMoveCursor) and QualityMonitorPanel.HandleAllocated then
    SetMonitorMoveCursor(TQtWidget(QualityMonitorPanel.Handle).Widget,0);{$ENDIF}
end;
procedure TRemoteSessionForm.SetRemoteCursorState(const State:TRemoteCursorState);
var P:TPoint;R:TRect;
begin
  { A real move on the assisted computer must remain visible after the local
    pointer stops. Ignore shape-only updates and recent echoes of our input. }
  {$IFDEF LINUX}
  if Visible and (WindowState<>wsMinimized) and (ImageRemoteVideo.Picture.Width>0) and
     ((not FRemoteCursorAvailable and State.Visible) or
      ShouldFollowRemoteCursor(State,FRemoteCursorState,FRemoteCursorAvailable,
        FLocalCursorTick,GetTickCount64,FLocalPointerX,FLocalPointerY)) then begin
    FLinuxReplica:=True;FLinuxReplicaAnchor:=LocalPointerPosition;
  end;
  {$ELSE}
  if FGranted and FLocalCursorPresentationActive and
     {$IFDEF LINUX}(not FLinuxLocalKnown or (LocalPointerPosition=FLinuxLastLocal)) and {$ENDIF}
     PointerOverVideo(PanelVideo.ScreenToClient(LocalPointerPosition),not LocalToolbarInputAllowed) and
     ShouldFollowRemoteCursor(State,FRemoteCursorState,FRemoteCursorAvailable,
       FLocalCursorTick,GetTickCount64,FLocalPointerX,FLocalPointerY) then begin
    R:={$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF};
    P:=Point(R.Left+Round(Int64(State.NormalizedX)*(R.Width-1)/65535),
      R.Top+Round(Int64(State.NormalizedY)*(R.Height-1)/65535));
    { Cocoa's LCL SetCursorPos uses CGWarpMouseCursorPosition: no input event
      is generated, so the position is not echoed back to the assisted peer. }
    if PointerOverVideo(P,True) then begin
      FReplicatedPointerPosition:=PanelVideo.ClientToScreen(P);FReplicatedPointer:=True;
      if not SetLocalPointerPosition(FReplicatedPointerPosition) then begin
        FReplicatedPointer:=False;
        {$IFDEF LINUX}
        FLinuxReplica:=True;FLinuxReplicaAnchor:=LocalPointerPosition;
        {$ENDIF}
      end;
    end;
  end;
  {$ENDIF}
  {$IFDEF LINUX}if not State.Visible then FLinuxReplica:=False;{$ENDIF}
  FRemoteCursorState:=State;FRemoteCursorAvailable:=True;RefreshPointerCursor;
end;
function TRemoteSessionForm.RemoteCursorOverlayVisible:Boolean;
begin Result:=FCursorOverlay.Visible;end;
procedure TRemoteSessionForm.RefreshPointerCursor;
var P:TPoint;
begin
  P:=PanelVideo.ScreenToClient(LocalPointerPosition);ApplyPointerCursor(P.X,P.Y);
end;
function TRemoteSessionForm.LocalPointerPosition:TPoint;
begin Result:=Mouse.CursorPos;end;
function TRemoteSessionForm.SetLocalPointerPosition(const P:TPoint):Boolean;
begin
 {$IFDEF DARWIN}Result:=LCLIntf.SetCursorPos(P.X,P.Y);{$ELSE}
 { Wayland forbids global pointer warping. Keep the replicated cursor in the viewer. }
 Result:=False;{$ENDIF}
end;
function TRemoteSessionForm.LocalToolbarInputAllowed:Boolean;
begin Result:=not (FReplicatedPointer and (LocalPointerPosition=FReplicatedPointerPosition));end;
procedure TRemoteSessionForm.LocalToolbarMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
begin if LocalToolbarInputAllowed then FReplicatedPointer:=False;end;
procedure TRemoteSessionForm.LocalToolbarMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin FReplicatedPointer:=False;{$IFDEF LINUX}FLinuxReplica:=False;{$ENDIF}end;
function TRemoteSessionForm.PointerOverVideo(const P:TPoint;IncludeLocalOverlays:Boolean):Boolean;
begin
  Result:=Visible and Active and ViewerPointInVideo(P,{$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF},
    ToolbarPanel.BoundsRect,CollapseTabPanel.BoundsRect,QualityMonitorPanel.BoundsRect,
    ToolbarPanel.Visible,CollapseTabPanel.Visible,QualityMonitorPanel.Visible,IncludeLocalOverlays);
end;
procedure TRemoteSessionForm.ApplyPointerCursor(X,Y:Integer);
var P:TPoint;OverVideo,OverToolbar,OverMonitor:Boolean;LocalCursor:TCursor;
  Scale:Double;NativeHandle:PtrUInt;Replicated:Boolean;
begin
  if not Assigned(FCursorOverlay) then Exit;
  P:=Point(X,Y);
  {$IFDEF LINUX}
  if FLinuxReplica and (LocalPointerPosition<>FLinuxReplicaAnchor) then FLinuxReplica:=False;
  {$ENDIF}
  Replicated:=not LocalToolbarInputAllowed;
  OverMonitor:=not Replicated and QualityMonitorPanel.Visible and
    ({$IFDEF LINUX}FMonitorHovered or {$ENDIF}PtInRect(QualityMonitorPanel.BoundsRect,P));
  OverToolbar:=not Replicated and ((ToolbarPanel.Visible and PtInRect(ToolbarPanel.BoundsRect,P)) or
    (CollapseTabPanel.Visible and PtInRect(CollapseTabPanel.BoundsRect,P)) or
    OverMonitor);
  {$IFDEF LINUX}
  OverVideo:=Visible and ViewerPointInVideo(P,VideoDisplayRect,ToolbarPanel.BoundsRect,
    CollapseTabPanel.BoundsRect,QualityMonitorPanel.BoundsRect,ToolbarPanel.Visible,
    CollapseTabPanel.Visible,QualityMonitorPanel.Visible,Replicated);
  {$ELSE}
  OverVideo:=PointerOverVideo(P,Replicated);
  {$ENDIF}
  LocalCursor:=crDefault;
  { Match the Windows viewer: cursor presentation starts on hover, independently
    of input capture. Toolbar actions release keys without reactivating the
    remote cursor at its last position; only real deactivation resets this. }
  if FGranted and (OverVideo or FInput.Captured) then
    FLocalCursorPresentationActive:=True;
  {$IFDEF LINUX}
  if FLinuxReplica and Visible and FRemoteCursorAvailable and not OverToolbar then begin
    FCursorOverlay.Show(PanelVideo,VideoDisplayRect,ImageRemoteVideo.Picture.Width,FRemoteCursorState);
    if OverVideo then LocalCursor:=crNone;
  end else
  {$ENDIF}
  if (FGranted and FLocalCursorPresentationActive) or OverToolbar then begin
    FCursorOverlay.Hide;
    if OverVideo and FGranted and FLocalCursorPresentationActive and FRemoteCursorAvailable then
    begin
      Scale:=1;
      if ImageRemoteVideo.Picture.Width>0 then Scale:=
        ({$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF}.Right-{$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF}.Left)/ImageRemoteVideo.Picture.Width;
      LocalCursor:=RemoteCursorStateToLCL(FRemoteCursorState,Scale);
    end;
  end else if Visible {$IFDEF DARWIN}and Active{$ENDIF} and FRemoteCursorAvailable then
    FCursorOverlay.Show(PanelVideo,{$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF},
      ImageRemoteVideo.Picture.Width,FRemoteCursorState)
  else FCursorOverlay.Hide;
  {$IFDEF LINUX}if OverMonitor then LocalCursor:=crSizeAll;{$ENDIF}
  ImageRemoteVideo.Cursor:=LocalCursor;PanelVideo.Cursor:=LocalCursor;
  FQualityMonitor.SetPointerPassthrough(Replicated,LocalCursor);
  {$IFDEF LINUX}
  if Assigned(SetMonitorMoveCursor) then
    SetMonitorMoveCursor(TQtWidget(QualityMonitorPanel.Handle).Widget,Ord(OverMonitor));
  {$ENDIF}
{$IFDEF DARWIN}  FQualityMonitorHint.Refresh;{$ENDIF}
  {$IFDEF DARWIN}
  if OverMonitor then begin
    NativeHandle:=Screen.Cursors[QualityMonitorPanel.Cursor];
    if NativeHandle<>0 then TCocoaCursor(NativeHandle).SetCursor;
  end else if OverVideo then begin
    NativeHandle:=Screen.Cursors[LocalCursor];
    if NativeHandle<>0 then TCocoaCursor(NativeHandle).SetCursor;
  end;
  {$ENDIF}
end;
function TRemoteSessionForm.MovePointer(X,Y: Integer): Boolean;
var NX,NY: Word;
begin
  FReplicatedPointer:=False;
  { Use the image's actual integer-rounded destination rectangle, including
    Cocoa logical coordinates and letterboxing. }
  Result:=NormalizeLclImagePoint({$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF},X,Y,NX,NY);
  if Result then begin
    {$IFDEF LINUX}
    if FLinuxReplica and (LocalPointerPosition=FLinuxReplicaAnchor) and FRemoteCursorState.Visible then begin
      { A click/wheel without physical movement targets the visible replica. }
      NX:=FRemoteCursorState.NormalizedX;NY:=FRemoteCursorState.NormalizedY;
    end else FLinuxReplica:=False;
    FLinuxLastLocal:=LocalPointerPosition;FLinuxLocalKnown:=True;
    {$ENDIF}
    FInput.PointerMove(NX,NY);FLocalPointerX:=NX;FLocalPointerY:=NY;
    FLocalCursorTick:=GetTickCount64;
  end;
end;
function RemoteButton(Button: TMouseButton): TRemotePointerButton;
begin
  case Button of
    mbLeft: Result:=rpbLeft; mbRight: Result:=rpbRight; mbMiddle: Result:=rpbMiddle;
    mbExtra1: Result:=rpbBack; mbExtra2: Result:=rpbForward;
    else Result:=rpbNone;
  end;
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X,Y: Integer);
var NX,NY: Word;
begin
  {$IFDEF LINUX}VideoEventPoint(Sender,X,Y);{$ENDIF}
  FReplicatedPointer:=False;
  if not FGranted or (ssMeta in Shift) then Exit;
  if not NormalizeLclImagePoint({$IFDEF LINUX}VideoDisplayRect{$ELSE}ImageRemoteVideo.DestRect{$ENDIF},X,Y,NX,NY) then begin FormDeactivate(Self); Exit; end;
  if not CaptureVideoInput then Exit;
  MovePointer(X,Y);
  FInput.PointerButton(RemoteButton(Button),True,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift);
  UpdateStatus;
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X,Y: Integer);
begin
  {$IFDEF LINUX}VideoEventPoint(Sender,X,Y);{$ENDIF}
  MovePointer(X,Y);
  { Release even outside the image: TImage's mouse capture delivers the up. }
  FInput.PointerButton(RemoteButton(Button),False,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift);
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseMove(Sender: TObject; Shift: TShiftState; X,Y: Integer);
begin
  {$IFDEF LINUX}VideoEventPoint(Sender,X,Y);{$ENDIF}
  if not LocalToolbarInputAllowed then Exit;
  FReplicatedPointer:=False;
  ApplyPointerCursor(X,Y);
  if not FInput.Captured or (GetTickCount64<FLastPointerTick+16) then Exit;
  if MovePointer(X,Y) then FLastPointerTick:=GetTickCount64;
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseWheel(Sender: TObject; Shift: TShiftState;
  WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
begin
  Handled:=False;
  if not FInput.Captured then Exit;
  { LCL Cocoa delivers wheel coordinates in the image client area. }
  {$IFDEF LINUX}VideoEventPoint(Sender,MousePos.X,MousePos.Y);{$ENDIF}
  if not MovePointer(MousePos.X,MousePos.Y) then Exit;
  FInput.Wheel(WheelDelta); Handled:=True;
end;
procedure TRemoteSessionForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key=VK_F11 then begin ButtonFullScreenClick(Self);Key:=0;Exit;end;
  if FFullScreen and (Key=VK_ESCAPE) then begin
    FConsumedEscapeKey:=True;ExitFullScreen(True);Key:=0;Exit;
  end;
  if (Key=VK_F12) and ([ssCtrl,ssAlt,ssShift]<=Shift) then begin
    ButtonCloseClick(Self);Key:=0;Exit;
  end;
  if FInput.KeyDown(Key,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift,ssMeta in Shift) then Key:=0;
  UpdateStatus;
end;
procedure TRemoteSessionForm.FormKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key=VK_F11 then begin Key:=0;Exit;end;
  if (Key=VK_ESCAPE) and FConsumedEscapeKey then begin FConsumedEscapeKey:=False;Key:=0;Exit;end;
  if FInput.KeyUp(Key,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift) then Key:=0; end;
procedure TRemoteSessionForm.FormUTF8KeyPress(Sender: TObject; var UTF8Key: TUTF8Char);
begin
  if not FInput.Captured then Exit;
  FInput.Text(UTF8String(UTF8Key)); UTF8Key:='';
end;

{$IFDEF DARWIN}
type
  TViewerMenuAppearance = objccategory external(NSMenu)
    procedure setAppearance(Value: NSAppearance); message 'setAppearance:';
  end;
  TViewerPopupStyle = class
    class procedure Apply(Sender: TObject);
  end;
var PreviousViewerPopupHandler: TNotifyEvent;

procedure SetLightViewerMenu(Menu: NSMenu; Appearance: NSAppearance);
var I: NSInteger;
begin
  if Menu = nil then Exit;
  if Menu.respondsToSelector(ObjCSelector('setAppearance:')) then
    Menu.setAppearance(Appearance);
  for I := 0 to Menu.numberOfItems - 1 do
    SetLightViewerMenu(Menu.itemAtIndex(I).submenu, Appearance);
end;

class procedure TViewerPopupStyle.Apply(Sender: TObject);
var Viewer: TRemoteSessionForm;
begin
  if Assigned(PreviousViewerPopupHandler) then PreviousViewerPopupHandler(Sender);
  if not (Sender is TPopupMenu) then Exit;
  if not (TPopupMenu(Sender).Owner is TRemoteSessionForm) then Exit;
  Viewer := TRemoteSessionForm(TPopupMenu(Sender).Owner);
  if (Sender <> Viewer.ActionsMenu) and (Sender <> Viewer.DisplayMenu) then Exit;
  SetLightViewerMenu(NSMenu(TPopupMenu(Sender).Handle),
    NSAppearance.appearanceNamed(NSAppearanceNameAqua));
end;

initialization
  { LCL recreates the native handle after OnPopup, including dynamic submenus. }
  PreviousViewerPopupHandler := OnMenuPopupHandler;
  OnMenuPopupHandler := @TViewerPopupStyle.Apply;
finalization
  OnMenuPopupHandler := PreviousViewerPopupHandler;
{$ENDIF}
