{$modeswitch objectivec1}
interface
uses GuiSessionQualityMonitor, Types,LetsAssistStrings,Classes, SysUtils, LCLType, Forms, Controls, ExtCtrls, StdCtrls, Graphics, ComCtrls, Buttons, Menus, ImgList,
  LetsAssistVideoDecoderIntf, MacRemoteInput, LetsAssistRemoteInputIntf,
  LetsAssistCursorProtocol, GuiRemoteCursor, MacRemoteCursorPresentation, MacToolbarTracking;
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
    QualityMonitorItem: TMenuItem;
    VideoQualityMenu: TMenuItem;
    QualityItem: TMenuItem;
    BalancedItem: TMenuItem;
    DataSaverItem: TMenuItem;
    ActionsMenu: TPopupMenu;
    HideWallpaperItem: TMenuItem;
    SendSasItem: TMenuItem;
    ToolbarImages: TImageList;
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure ImageRemoteVideoMouseLeave(Sender:TObject);
    procedure QualityMonitorClicked(Sender:TObject);
    procedure QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure PaintToolbarButton(Sender:TToolButton;State:Integer);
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
  private
    FQualityMonitor:TSessionQualityMonitor;
    FFullScreen,FInitialWindowSized,FConsumedEscapeKey:Boolean;
    FNormalBounds:TRect;
    FNormalState:TWindowState;
    FOnDisconnect: TNotifyEvent;
    FInput: TMacRemoteInput;
    FGranted, FAutoCapturePending: Boolean;
    FRemoteCursorAvailable:Boolean;
    FLocalCursorPresentationActive:Boolean;
    FRemoteCursorState:TRemoteCursorState;
    FCursorOverlay:TMacRemoteCursorOverlay;
    FToolbarTracking:TMacToolbarTracking;
    FLastPointerTick: QWord;
    procedure PositionQualityMonitor;
    procedure FitInitialWindow(VideoWidth,VideoHeight:Integer);
    procedure ExitFullScreen(ResumeInput:Boolean=False);
    function CaptureVideoInput:Boolean;
    procedure ActivateInitialInput;
    procedure ReleaseRemoteInput;
    procedure UpdateStatus;
    procedure ApplyPointerCursor(X,Y:Integer);
    function MovePointer(X,Y: Integer): Boolean;
  public
    function QualityMonitorSampleDue(ANow:QWord):Boolean;
    procedure UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string);
    procedure SetVideoQualitySelection(Index:Integer);
    procedure SetControlState(Granted: Boolean);
    procedure SetRemoteCursorState(const State:TRemoteCursorState);
    procedure RefreshPointerCursor;
    function RemoteCursorOverlayVisible:Boolean;
    property Input: TMacRemoteInput read FInput;
    procedure DisplayFrame(const Frame: TDecodedVideoFrame);
    procedure ClearVideo;
    property OnDisconnect: TNotifyEvent read FOnDisconnect write FOnDisconnect;
  end;
implementation
uses MacVideoPresentation,GraphType, IntfGraphics, Math, CocoaAll, CocoaPrivate, GuiViewerGeometry, GuiLayout, GuiRemoteToolbar;

constructor TRemoteSessionForm.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);FormCreate(Self);
  OnUTF8KeyPress:=@FormUTF8KeyPress;
  CollapseButton.OnClick:=@CollapseButtonClick;
  { Keep the original controls; unsupported platform integrations stay disabled. }
  ButtonFiles.Enabled:=False;VideoQualityMenu.Enabled:=False;
  FQualityMonitor:=TSessionQualityMonitor.Create(Self,PanelVideo,QualityMonitorPanel,
    QualityMonitorNames,QualityMonitorValues,QualityMonitorItem,ToolbarPanel,CollapseTabPanel,@ReleaseRemoteInput);
  HideWallpaperItem.Enabled:=False;SendSasItem.Enabled:=False;
  ControlToolbar.OnPaintButton:=@PaintToolbarButton;
  CollapseButton.OnPaint:=@PaintCollapseButton;
end;
destructor TRemoteSessionForm.Destroy;
begin FormDestroy(Self);inherited Destroy;end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseLeave(Sender:TObject);
begin ImageRemoteVideo.Cursor:=crDefault;PanelVideo.Cursor:=crDefault;end;
procedure TRemoteSessionForm.PositionQualityMonitor;
var R:TRect;
begin
  R:=ImageRemoteVideo.DestRect;
  if Assigned(FQualityMonitor) then FQualityMonitor.Layout(ImageRemoteVideo.Picture.Width,
    ImageRemoteVideo.Picture.Height,ToolbarPanel.Visible,False,@R);
end;
procedure TRemoteSessionForm.SetVideoQualitySelection(Index:Integer);
begin QualityItem.Checked:=Index=0;BalancedItem.Checked:=Index=1;DataSaverItem.Checked:=Index=2;end;
procedure TRemoteSessionForm.QualityMonitorClicked(Sender:TObject);
begin FQualityMonitor.QualityMonitorClicked(Sender);end;
procedure TRemoteSessionForm.QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin FQualityMonitor.QualityMonitorMouseDown(Sender,Button,Shift,X,Y);end;
procedure TRemoteSessionForm.QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
begin FQualityMonitor.QualityMonitorMouseMove(Sender,Shift,X,Y);end;
procedure TRemoteSessionForm.QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin FQualityMonitor.QualityMonitorMouseUp(Sender,Button,Shift,X,Y);end;
function TRemoteSessionForm.QualityMonitorSampleDue(ANow:QWord):Boolean;
begin Result:=Assigned(FQualityMonitor) and FQualityMonitor.QualityMonitorSampleDue(ANow);end;
procedure TRemoteSessionForm.UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string);
begin FQualityMonitor.UpdateQualityMonitor(ANow,ABytes,AFrames,ACodec,ANetBird,ARendezvous,AProxy);end;

type TAccessibleToolButton=class(TToolButton);
  TAccessibleSpeedButton=class(TSpeedButton);
const ToolbarHoverColor=$F0E6DA;
procedure TRemoteSessionForm.PaintCollapseButton(Sender:TObject);
var C:TCanvas;
begin
  { Use the same light-toolbar hover as the other original controls,
    independently of Cocoa's dark speed-button theme. }
  C:=CollapseButton.Canvas;
  C.Brush.Color:=ControlToolbar.Color;
  if CollapseButton.Enabled and
    TAccessibleSpeedButton(CollapseButton).MouseInControl then
    C.Brush.Color:=ToolbarHoverColor;
  C.FillRect(CollapseButton.ClientRect);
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
  C.Brush.Color:=clWhite;
  if Sender.Enabled and (State in [2,3]) then C.Brush.Color:=ToolbarHoverColor;
  C.FillRect(Sender.ClientRect);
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
  LayoutRemoteToolbar(PanelVideo,ToolbarPanel,CollapseTabPanel,ControlToolbar,
    ButtonFullScreen,ButtonFiles,ButtonActions,ButtonDisplay,ButtonClose,
    ToolbarPanel.Visible);
  if Assigned(FToolbarTracking) then FToolbarTracking.Update(ControlToolbar,CollapseButton);
  PositionQualityMonitor;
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
  FFullScreen:=True;
  WindowState:=wsNormal;BorderStyle:=bsNone;
  { Cocoa keeps the menu bar and Dock visible in this borderless mode. }
  BoundsRect:=Monitor.WorkareaRect;
  ButtonFullScreen.Caption:=StrViewerWindow;FormResize(Self);
  { Changing the native window style releases held keys/buttons. Restore the
    authenticated input after that transition, without requiring a click. }
  FAutoCapturePending:=FGranted;ActivateInitialInput;
end;
procedure TRemoteSessionForm.ExitFullScreen(ResumeInput:Boolean);
begin
  if not FFullScreen then Exit;
  if ResumeInput then ReleaseRemoteInput;
  FFullScreen:=False;WindowState:=wsNormal;BorderStyle:=bsSizeable;
  BoundsRect:=FNormalBounds;WindowState:=FNormalState;
  ButtonFullScreen.Caption:=StrViewerFullScreen;FormResize(Self);
  { Closing/resetting a session uses the default False; only a user's mode
    change resumes input, subject to the normal active/visible/grant gates. }
  if ResumeInput then begin FAutoCapturePending:=FGranted;ActivateInitialInput;end;
end;
procedure TRemoteSessionForm.FitInitialWindow(VideoWidth,VideoHeight:Integer);
var R,Work:TRect; NativeFrame,Content:NSRect; NativeTitle:Integer;
begin
  if FInitialWindowSized or (VideoWidth<=0) or (VideoHeight<=0) then Exit;
  HandleNeeded;
  if not Visible and (Owner is TCustomForm) then
    Work:=TCustomForm(Owner).Monitor.WorkareaRect
  else Work:=Monitor.WorkareaRect;
  Position:=poDesigned;
  Content:=NSMakeRect(0,0,ClientWidth,ClientHeight);
  NativeFrame:=NSWindow.frameRectForContentRect_styleMask(Content,NSTitledWindowMask or NSResizableWindowMask);
  NativeTitle:=Round(NativeFrame.size.height-Content.size.height);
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
begin
  ValidateDecodedVideoFrame(Frame);
  if (Length(Frame.Pixels) = 0) or (Frame.Stride <> Frame.Width*4) then
    raise EVideoDecoder.Create('Display requires packed BGRA pixels');
  GeometryChanged:=(ImageRemoteVideo.Picture.Width<>Frame.Width) or
    (ImageRemoteVideo.Picture.Height<>Frame.Height);
  Raw.Init;
  Raw.Description.Init_BPP32_B8G8R8A8_BIO_TTB(Frame.Width, Frame.Height);
  Raw.Data := @Frame.Pixels[0]; Raw.DataSize := Length(Frame.Pixels);
  Image := TLazIntfImage.Create(0,0);
  try
    Image.SetRawImage(Raw,False);
    ImageRemoteVideo.Picture.Bitmap.LoadFromIntfImage(Image);
    TagMacDesktopBitmap(ImageRemoteVideo.Picture.Bitmap);
  finally Image.Free; end;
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
    FToolbarTracking.Update(ControlToolbar,CollapseButton);
    { Same first-frame behavior as Windows ShowRemoteWindow. Subsequent frames
      must not minimize Home again if the user restores it during the session. }
    if Owner is TForm then MinimizeForm(TForm(Owner));
  end;
  ActivateInitialInput;
  UpdateStatus;
end;
procedure TRemoteSessionForm.ClearVideo;
begin
  if Assigned(FQualityMonitor) then begin FQualityMonitor.EndQualityDrag;FQualityMonitor.ResetQualityMonitor;end;
  QualityMonitorPanel.Visible:=False;
  FRemoteCursorAvailable:=False;FLocalCursorPresentationActive:=False;FCursorOverlay.Hide;ImageRemoteVideoMouseLeave(Self);ExitFullScreen; FInitialWindowSized:=False; FInput.SetPermission(False); FAutoCapturePending:=False; ImageRemoteVideo.Picture.Clear; PositionQualityMonitor; FGranted:=False; UpdateStatus; end;
procedure TRemoteSessionForm.ButtonCloseClick(Sender: TObject);
begin FormDeactivate(Self); if Assigned(FOnDisconnect) then FOnDisconnect(Self); end;
procedure TRemoteSessionForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin FormDeactivate(Self); ExitFullScreen; CloseAction := caHide; if Assigned(FOnDisconnect) then FOnDisconnect(Self); end;

procedure TRemoteSessionForm.FormCreate(Sender: TObject);
begin
  FInput:=TMacRemoteInput.Create;
  FCursorOverlay:=TMacRemoteCursorOverlay.Create;
  FToolbarTracking:=TMacToolbarTracking.Create;
  SetRemoteToolbarExpanded(ToolbarPanel,CollapseButton,False);
  FormResize(Self);
end;
procedure TRemoteSessionForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FQualityMonitor); FreeAndNil(FToolbarTracking);FreeAndNil(FCursorOverlay);FreeAndNil(FInput); end;
procedure TRemoteSessionForm.UpdateStatus;
begin
  if ImageRemoteVideo.Picture.Width=0 then LabelSessionState.Caption:=StrViewerNoVideo
  else LabelSessionState.Caption:=StrViewerActive;
end;
function TRemoteSessionForm.CaptureVideoInput:Boolean;
var VideoView:NSView;
begin
  Result:=False;
  PanelVideo.SetFocus;
  { AppKit resets the first responder to NSWindow when changing its style.
    LCL may still consider PanelVideo focused, so SetFocus alone does not
    restore native mouse-move delivery to the video view. }
  VideoView:=NSObject(PanelVideo.Handle).lclContentView;
  if not Assigned(VideoView) or not Assigned(VideoView.window) or
    not VideoView.window.makeFirstResponder(VideoView) then Exit;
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
  if not Granted then begin FAutoCapturePending:=False;FLocalCursorPresentationActive:=False;end;
  FGranted:=Granted;
  FInput.SetPermission(Granted);
  ActivateInitialInput;
  RefreshPointerCursor;
  UpdateStatus;
end;
procedure TRemoteSessionForm.ReleaseRemoteInput;
begin
  FAutoCapturePending:=False;
  if Assigned(FInput) then FInput.Release;
  ImageRemoteVideoMouseLeave(Self);
  if Assigned(FCursorOverlay) then FCursorOverlay.Hide;
  UpdateStatus;
end;
procedure TRemoteSessionForm.FormDeactivate(Sender: TObject);
begin
  if Assigned(FQualityMonitor) then FQualityMonitor.EndQualityDrag;
  FLocalCursorPresentationActive:=False;
  ReleaseRemoteInput;
end;
procedure TRemoteSessionForm.SetRemoteCursorState(const State:TRemoteCursorState);
begin
  FRemoteCursorState:=State;FRemoteCursorAvailable:=True;RefreshPointerCursor;
end;
function TRemoteSessionForm.RemoteCursorOverlayVisible:Boolean;
begin Result:=FCursorOverlay.Visible;end;
procedure TRemoteSessionForm.RefreshPointerCursor;
var P:TPoint;
begin
  P:=PanelVideo.ScreenToClient(Mouse.CursorPos);ApplyPointerCursor(P.X,P.Y);
end;
procedure TRemoteSessionForm.ApplyPointerCursor(X,Y:Integer);
var P:TPoint;OverVideo,OverToolbar:Boolean;LocalCursor:TCursor;
begin
  if not Assigned(FCursorOverlay) then Exit;
  P:=Point(X,Y);
  OverToolbar:=(ToolbarPanel.Visible and PtInRect(ToolbarPanel.BoundsRect,P)) or
    (CollapseTabPanel.Visible and PtInRect(CollapseTabPanel.BoundsRect,P)) or
    (QualityMonitorPanel.Visible and PtInRect(QualityMonitorPanel.BoundsRect,P));
  OverVideo:=Visible and Active and PtInRect(ImageRemoteVideo.DestRect,P) and
    not OverToolbar;
  LocalCursor:=crDefault;
  { Match the Windows viewer: cursor presentation starts on hover, independently
    of input capture. Toolbar actions release keys without reactivating the
    remote cursor at its last position; only real deactivation resets this. }
  if FGranted and (OverVideo or FInput.Captured) then
    FLocalCursorPresentationActive:=True;
  if (FGranted and FLocalCursorPresentationActive) or OverToolbar then begin
    FCursorOverlay.Hide;
    if OverVideo and FGranted and FLocalCursorPresentationActive and FRemoteCursorAvailable then
      LocalCursor:=RemoteCursorToLCL(FRemoteCursorState.Shape);
  end else if Visible and Active and FRemoteCursorAvailable then
    FCursorOverlay.Show(PanelVideo,ImageRemoteVideo.DestRect,
      ImageRemoteVideo.Picture.Width,FRemoteCursorState)
  else FCursorOverlay.Hide;
  ImageRemoteVideo.Cursor:=LocalCursor;PanelVideo.Cursor:=LocalCursor;
end;
function TRemoteSessionForm.MovePointer(X,Y: Integer): Boolean;
var NX,NY: Word;
begin
  { Use the image's actual integer-rounded destination rectangle, including
    Cocoa logical coordinates and letterboxing. }
  Result:=NormalizeMacImagePoint(ImageRemoteVideo.DestRect,X,Y,NX,NY);
  if Result then FInput.PointerMove(NX,NY);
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
  if not FGranted or (ssMeta in Shift) then Exit;
  if not NormalizeMacImagePoint(ImageRemoteVideo.DestRect,X,Y,NX,NY) then begin FormDeactivate(Self); Exit; end;
  if not CaptureVideoInput then Exit;
  FInput.PointerMove(NX,NY);
  FInput.PointerButton(RemoteButton(Button),True,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift);
  UpdateStatus;
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X,Y: Integer);
begin
  MovePointer(X,Y);
  { Release even outside the image: TImage's mouse capture delivers the up. }
  FInput.PointerButton(RemoteButton(Button),False,ssCtrl in Shift,ssShift in Shift,ssAlt in Shift);
end;
procedure TRemoteSessionForm.ImageRemoteVideoMouseMove(Sender: TObject; Shift: TShiftState; X,Y: Integer);
begin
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
