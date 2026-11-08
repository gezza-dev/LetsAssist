unit RemoteSessionForm;

{$mode objfpc}{$H+}

{$IF defined(DARWIN) or defined(LINUX)}
{$R RemoteSessionForm.lfm}
{$I posix/PosixVideoForm.inc}
{$ELSE}
interface

uses
  Classes,
  Controls, Buttons, ComCtrls, Menus,
  ExtCtrls,
  Forms,
  Graphics,
  IntfGraphics,
  LCLType,
  LMessages,
  LetsAssistCursorProtocol, GuiRemoteCursor,
  LetsAssistStrings, GuiSessionQualityMonitor, LetsAssistDisplayModes,
  LetsAssistTheme,
  LetsAssistVideoDecoderIntf,
  StdCtrls,
  SysUtils,
  WindowsD3D11VideoPresenterWorker;

type
  TRemoteSessionForm = class(TForm)
    ButtonClose: TToolButton;
    ButtonFiles: TToolButton;
    ButtonFullScreen: TToolButton;
    ImageRemoteVideo: TImage;
    LabelSessionState: TLabel;
    PanelVideo: TPanel;
    ToolbarPanel: TPanel;
    ViewerStatusPanel: TPanel;
    CollapseButton: TSpeedButton;
    ControlToolbar: TToolBar;
    CollapseTabPanel: TPanel;
    ButtonActions: TToolButton;
    ButtonDisplay: TToolButton;
    DisplayMenu: TPopupMenu;
    VideoQualityMenu, QualityItem, BalancedItem, DataSaverItem: TMenuItem;
    ScreenResolutionMenu: TMenuItem;
    QualityMonitorItem: TMenuItem;
    QualityMonitorPanel: TPanel;
    QualityMonitorNames, QualityMonitorValues: TLabel;
    CodecMenu, CodecH264HardwareItem, CodecH264SoftwareItem,
      CodecHevcHardwareItem, CodecHevcSoftwareItem: TMenuItem;
    ActionsMenu: TPopupMenu;
    HideWallpaperItem: TMenuItem;
    ToolbarImages: TImageList;
    procedure QualityMonitorClicked(Sender: TObject);
    procedure QualityMonitorMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure QualityMonitorMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure QualityMonitorMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ButtonCloseClick(Sender: TObject);
    procedure ButtonFullScreenClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormDeactivate(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormTextTyped(Sender: TObject; var UTF8Key: TUTF8Char);
    procedure FormResize(Sender: TObject);
    procedure ImageRemoteVideoMouseDown(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseLeave(Sender: TObject);
    procedure ImageRemoteVideoMouseMove(Sender: TObject;
      Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseUp(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteVideoMouseWheel(Sender: TObject;
      Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
      var Handled: Boolean);
    procedure LocalToolbarMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure LocalToolbarMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
  private
    FCollapseButton: TSpeedButton;
    FOverlay: TPanel;
    FOverlayVisible: Boolean;
    FStatusBar: TPanel;
    FControlActive: Boolean;
    FConsumedEscapeKey: Boolean;
    FFullScreen: Boolean;
    FFittingWindow: Boolean;
    FFitQueued: Boolean;
    FInitialWindowSized: Boolean;
    FNormalBounds: TRect;
    FOnDisconnectRequested: TNotifyEvent;

    FOnInputCaptureLost: TNotifyEvent;
    FOnRemoteKeyDown: TKeyEvent;
    FOnRemoteKeyUp: TKeyEvent;
    FOnRemoteTextTyped: TUTF8KeyPressEvent;
    FOnRemoteMouseDown: TMouseEvent;
    FOnRemoteMouseMove: TMouseMoveEvent;
    FOnRemoteMouseUp: TMouseEvent;
    FOnRemoteMouseWheel: TMouseWheelEvent;
    FLocalCursorPresentationActive: Boolean;
    FReplicatedPointer:Boolean;
    FReplicatedPointerPosition:TPoint;
    FLocalPointerX,FLocalPointerY:Word;
    FLocalCursorTick:QWord;
    FMonitorPress,FMonitorMoved:Boolean;
    FMonitorDownPoint:TPoint;
    FMonitorDownShift:TShiftState;
    FClosingSession: Boolean;
    FRemoteCursorAvailable: Boolean;
    FRemoteCursorOverlay: TObject;
    FRemoteCursorState: TRemoteCursorState;
    FVideoHeight: Cardinal;
    FVideoPresenter: TObject;
    FVideoPresenterSink: IDecodedVideoFrameSink;
    FVideoPresenterFailure: string;
    FDirectPresentationDisabled: Boolean;
    FVideoPresenterLastResizeMilliseconds: QWord;
    FVideoPresenterLastPresentMilliseconds: QWord;
    FVideoPresenterLastProcessorMilliseconds: QWord;
    FVideoPresenterAdapterDescription: string;
    FVideoPresenterSharedBridge: Boolean;
    FVideoPresenterInputWidth: Cardinal;
    FVideoPresenterInputHeight: Cardinal;
    FVideoPresenterOutputWidth: Cardinal;
    FVideoPresenterOutputHeight: Cardinal;
    FVideoPresenterLastQueueAgeMilliseconds: QWord;
    FVideoPresenterMaximumPresentMilliseconds: QWord;
    FVideoPresenterMaximumProcessorMilliseconds: QWord;
    FVideoPresenterMaximumQueueAgeMilliseconds: QWord;
    FVideoPresenterMaximumResizeMilliseconds: QWord;
    FVideoPresenterFramesPresented: QWord;
    FVideoPresenterFramesQueued: QWord;
    FVideoPresenterFramesReplaced: QWord;
    FVideoPresenterLatencyWaitTimeouts: QWord;
    FVideoPresenterOccludedPresents: QWord;
    FVideoPresenterTargetRebinds: QWord;
    FVideoPresenterResizeCount: QWord;
    FVideoResizeTimer: TTimer;
    FVideoWidth: Cardinal;
    FQualityMonitor:TSessionQualityMonitor;
    procedure EndQualityDrag;
    procedure PositionQualityMonitor;
    procedure ResetQualityMonitor;
    procedure ApplyPointerCursor(X, Y: Integer);
    function PointerOverVideo(const P:TPoint;IncludeLocalOverlays:Boolean=False):Boolean;
    function ReplicatedPointerAtCurrentPosition:Boolean;
    procedure NoteLocalPointer(X,Y:Integer);
    procedure InstallPointerSubclass(Enable:Boolean=True);
    procedure RefreshRemoteCursorOverlay;
    procedure SetPreviewCursor(AHide: Boolean);
    function EnsureVideoPresenter: TWindowsD3D11VideoPresenterWorker;
    procedure BuildOverlayToolbar;
    procedure CollapseClicked(ASender: TObject);
    procedure PositionOverlay;
    procedure SetOverlayVisible(AVisible: Boolean);
    function DirectPresentationAllowed: Boolean;
    procedure VideoResizeTimerTimer(Sender: TObject);
    procedure ExitFullScreen;
    procedure NotifyInputCaptureLost;
    procedure ToggleFullScreen;
    procedure FitWindowToVideo;
    procedure DeferredFit(Data: PtrInt);
    procedure WindowChrome(out CX, CY: Integer);
    procedure UpdateVideoSize(AWidth, AHeight: Cardinal);
    procedure WMSizing(var Message: TLMessage);
  protected
    function LocalPointerPosition:TPoint;virtual;
    function SetLocalPointerPosition(const P:TPoint):Boolean;virtual;
    procedure CreateWnd; override;
    procedure DestroyWnd; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure AfterConstruction; override;
    destructor Destroy; override;
    procedure ClearVideo(AHideWindow: Boolean);
    { Turns the D3D11 presenter off for this window, so decoded frames reach
      the picture through the GUI path instead. Set once for a Remote Desktop
      session, where a present goes through GDI regardless and the swap chain
      is only emulated above it. }
    procedure DisableDirectPresentation;
    function PrepareVideoPresenter: IDecodedVideoFrameSink;
    procedure ReleaseVideoPresenter;
    procedure RefreshVideoPresenterStatistics;
    procedure ObserveDirectVideoFrame(AWidth, AHeight: Cardinal;
      const AStatus: string; AShowWindow: Boolean);
    procedure ClearLocalCursorPresentation;
    procedure BeginSessionClose;
    function RemoteCursorOverlayVisible: Boolean;
    procedure ActivateLocalCursorPresentation;
    procedure SetRemoteCursorState(const AState: TRemoteCursorState);
    procedure SetVideoQualitySelection(Index: Integer);
    function QualityMonitorSampleDue(ANow: QWord): Boolean;
    procedure SetRemoteDesktopLayout(const Value:TDesktopLayout);
    procedure UpdateQualityMonitor(ANow, ABytes, AFrames: QWord; const ACodec, ANetBird: string; const ARendezvous:string='--'; const AProxy:string='--/--';const ADecoder:string='--');
    procedure SetControlState(AAvailable, APending, AActive: Boolean);
    procedure SetSessionState(const AText: string; AConnected: Boolean);
    procedure SetVideoImage(AImage: TLazIntfImage; const AStatus: string;
      AShowWindow: Boolean);
    procedure SetVideoPicture(APicture: TGraphic; const AStatus: string;
      AShowWindow: Boolean);
    function SetVideoPixels(const APixels: TBytes; AWidth, AHeight,
      AStride: Cardinal; const AStatus: string;
      AShowWindow: Boolean): Boolean;
    function SetVideoSurface(const ASurface: IDecodedVideoFrameSurface;
      AWidth, AHeight: Cardinal; const AStatus: string;
      AShowWindow: Boolean): Boolean;
    procedure RefreshPointerCursor;
    procedure ShowRemoteWindow;
    { The floating action bar and the tab that hides it, exposed so a test can
      check that the picture really does keep the whole window. }
    property OverlayToolbar: TPanel read FOverlay;
    property OverlayCollapseButton: TSpeedButton read FCollapseButton;
    property OverlayVisible: Boolean read FOverlayVisible;
    property StatusBar: TPanel read FStatusBar;
    { Closing this window ends the session. It is the operator's only way out
      of a session now that the window opens by itself with control already
      granted, and a viewer that merely disappeared left the assisted machine
      held open, correctly reporting itself ready, refusing new connections,
      and showing the strip that says someone is watching - until the
      assistant's process was killed and the connection dropped with it. }

    property OnDisconnectRequested: TNotifyEvent read FOnDisconnectRequested
      write FOnDisconnectRequested;
    property OnInputCaptureLost: TNotifyEvent read FOnInputCaptureLost
      write FOnInputCaptureLost;
    property OnRemoteKeyDown: TKeyEvent read FOnRemoteKeyDown
      write FOnRemoteKeyDown;
    property OnRemoteKeyUp: TKeyEvent read FOnRemoteKeyUp
      write FOnRemoteKeyUp;
    { The character a keystroke composed, which is what travels for text. }
    property OnRemoteTextTyped: TUTF8KeyPressEvent read FOnRemoteTextTyped
      write FOnRemoteTextTyped;
    property OnRemoteMouseDown: TMouseEvent read FOnRemoteMouseDown
      write FOnRemoteMouseDown;
    property OnRemoteMouseMove: TMouseMoveEvent read FOnRemoteMouseMove
      write FOnRemoteMouseMove;
    property OnRemoteMouseUp: TMouseEvent read FOnRemoteMouseUp
      write FOnRemoteMouseUp;
    property OnRemoteMouseWheel: TMouseWheelEvent read FOnRemoteMouseWheel
      write FOnRemoteMouseWheel;
    property VideoHeight: Cardinal read FVideoHeight;
    property VideoPresenterFailure: string read FVideoPresenterFailure;
    property VideoPresenterLastResizeMilliseconds: QWord
      read FVideoPresenterLastResizeMilliseconds;
    property VideoPresenterLastPresentMilliseconds: QWord
      read FVideoPresenterLastPresentMilliseconds;
    property VideoPresenterLastProcessorMilliseconds: QWord
      read FVideoPresenterLastProcessorMilliseconds;
    property VideoPresenterLastQueueAgeMilliseconds: QWord
      read FVideoPresenterLastQueueAgeMilliseconds;
    property VideoPresenterMaximumPresentMilliseconds: QWord
      read FVideoPresenterMaximumPresentMilliseconds;
    property VideoPresenterMaximumProcessorMilliseconds: QWord
      read FVideoPresenterMaximumProcessorMilliseconds;
    property VideoPresenterMaximumQueueAgeMilliseconds: QWord
      read FVideoPresenterMaximumQueueAgeMilliseconds;
    property VideoPresenterMaximumResizeMilliseconds: QWord
      read FVideoPresenterMaximumResizeMilliseconds;
    property VideoPresenterResizeCount: QWord read FVideoPresenterResizeCount;
    property VideoPresenterFramesPresented: QWord
      read FVideoPresenterFramesPresented;
    property VideoPresenterFramesQueued: QWord read FVideoPresenterFramesQueued;
    property VideoPresenterFramesReplaced: QWord
      read FVideoPresenterFramesReplaced;
    property VideoPresenterLatencyWaitTimeouts: QWord
      read FVideoPresenterLatencyWaitTimeouts;
    property VideoPresenterOccludedPresents: QWord
      read FVideoPresenterOccludedPresents;
    property VideoPresenterTargetRebinds: QWord
      read FVideoPresenterTargetRebinds;
    property VideoPresenterAdapterDescription: string
      read FVideoPresenterAdapterDescription;
    property VideoPresenterSharedBridge: Boolean
      read FVideoPresenterSharedBridge;
    property VideoPresenterInputWidth: Cardinal
      read FVideoPresenterInputWidth;
    property VideoPresenterInputHeight: Cardinal
      read FVideoPresenterInputHeight;
    property VideoPresenterOutputWidth: Cardinal
      read FVideoPresenterOutputWidth;
    property VideoPresenterOutputHeight: Cardinal
      read FVideoPresenterOutputHeight;
    property VideoWidth: Cardinal read FVideoWidth;
  end;

implementation

uses
  LetsAssistCaptureIntf,
  LetsAssistWindowGeometry,
  GuiViewerGeometry, GuiRemoteToolbar,
  LetsAssistRemoteInputCoordinates,
  LetsAssistViewerCursorSync,
  Math, Types,
  CommCtrl,
  Windows,
  WindowsRemoteCursorOverlay,
  WindowsCursorState, LetsAssistSettingsStore, LetsAssistLogPaths, Dialogs;

{$R *.lfm}

function ViewerSubclass(Wnd: HWND; Msg: UINT; WParam: WPARAM; LParam: LPARAM;
  SubclassID: UINT_PTR; RefData: DWORD_PTR): LRESULT; stdcall;
var M: TLMessage;
begin
  if (Msg = WM_SIZING) and (RefData <> 0) then
  begin
    FillChar(M, SizeOf(M), 0);
    M.Msg := Msg; M.WParam := WParam; M.LParam := LParam;
    TRemoteSessionForm(RefData).WMSizing(M);
    if M.Result <> 0 then Exit(M.Result);
  end;
  Result := DefSubclassProc(Wnd, Msg, WParam, LParam);
end;

function ViewerPointerSubclass(Wnd:HWND;Msg:UINT;WParam:WPARAM;LParam:LPARAM;
  SubclassID:UINT_PTR;RefData:DWORD_PTR):LRESULT;stdcall;
var Viewer:TRemoteSessionForm;
begin
  Viewer:=TRemoteSessionForm(RefData);
  if Msg=WM_NCDESTROY then RemoveWindowSubclass(Wnd,SUBCLASSPROC(@ViewerPointerSubclass),SubclassID)
  else if Assigned(Viewer) then begin
    case Msg of
      WM_LBUTTONDOWN,WM_RBUTTONDOWN,WM_MBUTTONDOWN,WM_XBUTTONDOWN,
      WM_LBUTTONDBLCLK,WM_RBUTTONDBLCLK,WM_MBUTTONDBLCLK,WM_XBUTTONDBLCLK,
      WM_MOUSEWHEEL,WM_MOUSEHWHEEL:Viewer.FReplicatedPointer:=False;
      WM_MOUSEMOVE,WM_MOUSEHOVER,WM_SETCURSOR:
        if Viewer.ReplicatedPointerAtCurrentPosition then begin
          { SetCursorPos can generate native mouse messages. They must neither
            activate toolbar hover nor be echoed as technician input. Actual
            local movement/clicks resume normal dispatch immediately. }
          if Msg=WM_SETCURSOR then begin Viewer.SetPreviewCursor(False);Exit(1);end;
          Exit(0);
        end else Viewer.FReplicatedPointer:=False;
    end;
  end;
  Result:=DefSubclassProc(Wnd,Msg,WParam,LParam);
end;

procedure TRemoteSessionForm.InstallPointerSubclass(Enable:Boolean);
var Control:TWinControl;Items:array[0..4] of TWinControl;
begin
  Items[0]:=PanelVideo;Items[1]:=ToolbarPanel;
  Items[2]:=ControlToolbar;Items[3]:=CollapseTabPanel;
  Items[4]:=QualityMonitorPanel;
  for Control in Items do begin
    if not Assigned(Control) then Continue;
    if Enable then begin
      Control.HandleNeeded;
      if not SetWindowSubclass(Control.Handle,@ViewerPointerSubclass,2,DWORD_PTR(Self)) then
        RaiseLastOSError;
    end else if Control.HandleAllocated then
      RemoveWindowSubclass(Control.Handle,@ViewerPointerSubclass,2);
  end;
end;

procedure TRemoteSessionForm.CreateWnd;
begin
  inherited CreateWnd;
  ApplyWindowsTitleBar(Self);
  if not SetWindowSubclass(Handle, @ViewerSubclass, 1, DWORD_PTR(Self)) then
    RaiseLastOSError;
end;

procedure TRemoteSessionForm.DestroyWnd;
begin
  if HandleAllocated then RemoveWindowSubclass(Handle, @ViewerSubclass, 1);
  inherited DestroyWnd;
end;

constructor TRemoteSessionForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FRemoteCursorOverlay := TWindowsRemoteCursorOverlay.Create;
  FVideoResizeTimer := TTimer.Create(Self);
  FVideoResizeTimer.Enabled := False;
  FVideoResizeTimer.Interval := 16;
  FVideoResizeTimer.OnTimer := @VideoResizeTimerTimer;
  { Assigned here rather than in the form file, beside the two key events it
    belongs with. }
  OnUTF8KeyPress := @FormTextTyped;
  BuildOverlayToolbar;
  FQualityMonitor:=TSessionQualityMonitor.Create(Self,PanelVideo,QualityMonitorPanel,
    QualityMonitorNames,QualityMonitorValues,QualityMonitorItem,FOverlay,CollapseTabPanel,@NotifyInputCaptureLost);
end;

procedure TRemoteSessionForm.ResetQualityMonitor;
begin if Assigned(FQualityMonitor) then FQualityMonitor.ResetQualityMonitor;end;
procedure TRemoteSessionForm.SetRemoteDesktopLayout(const Value:TDesktopLayout);
begin if Assigned(FQualityMonitor) then FQualityMonitor.SetRemoteDesktopLayout(Value);end;
procedure TRemoteSessionForm.PositionQualityMonitor;
begin if Assigned(FQualityMonitor) then FQualityMonitor.Layout(FVideoWidth,FVideoHeight,FOverlayVisible,FClosingSession);end;
procedure TRemoteSessionForm.EndQualityDrag;
begin FMonitorPress:=False;if Assigned(FQualityMonitor) then FQualityMonitor.EndQualityDrag;end;
procedure TRemoteSessionForm.QualityMonitorClicked(Sender:TObject);
begin FQualityMonitor.QualityMonitorClicked(Sender);end;
procedure TRemoteSessionForm.QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
var P:TPoint;
begin
  if ReplicatedPointerAtCurrentPosition then Exit;
  P:=TControl(Sender).ClientToParent(Types.Point(X,Y),PanelVideo);
  if Button<>mbLeft then begin ImageRemoteVideoMouseDown(PanelVideo,Button,Shift,P.X,P.Y);Exit;end;
  FMonitorPress:=True;FMonitorMoved:=False;FMonitorDownPoint:=P;FMonitorDownShift:=Shift;
  FReplicatedPointer:=False;FQualityMonitor.SetPointerPassthrough(False);
  FQualityMonitor.QualityMonitorMouseDown(Sender,Button,Shift,X,Y);
end;
procedure TRemoteSessionForm.QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
var P:TPoint;
begin
  if ReplicatedPointerAtCurrentPosition then begin SetPreviewCursor(False);Exit;end;
  FReplicatedPointer:=False;FQualityMonitor.SetPointerPassthrough(False);
  if FMonitorPress then begin
    P:=TControl(Sender).ClientToParent(Types.Point(X,Y),PanelVideo);
    if (Abs(P.X-FMonitorDownPoint.X)>Mouse.DragThreshold) or
       (Abs(P.Y-FMonitorDownPoint.Y)>Mouse.DragThreshold) then FMonitorMoved:=True;
    if FMonitorMoved then FQualityMonitor.QualityMonitorMouseMove(Sender,Shift,X,Y);
  end else FQualityMonitor.QualityMonitorMouseMove(Sender,Shift,X,Y);
  if FControlActive and not FClosingSession and not FQualityMonitor.Dragging then begin
    P:=PanelVideo.ScreenToClient(TControl(Sender).ClientToScreen(Types.Point(X,Y)));
    ImageRemoteVideoMouseMove(PanelVideo,Shift,P.X,P.Y);
  end;
  SetPreviewCursor(False);
end;
procedure TRemoteSessionForm.QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
var ForwardClick:Boolean;P:TPoint;
begin
  P:=TControl(Sender).ClientToParent(Types.Point(X,Y),PanelVideo);
  if Button<>mbLeft then begin ImageRemoteVideoMouseUp(PanelVideo,Button,Shift,P.X,P.Y);Exit;end;
  ForwardClick:=FMonitorPress and not FMonitorMoved and
    (Abs(P.X-FMonitorDownPoint.X)<=Mouse.DragThreshold) and
    (Abs(P.Y-FMonitorDownPoint.Y)<=Mouse.DragThreshold);
  FMonitorPress:=False;
  FQualityMonitor.QualityMonitorMouseUp(Sender,Button,Shift,X,Y);
  if ForwardClick and FControlActive and not FClosingSession and not ReplicatedPointerAtCurrentPosition then begin
    ImageRemoteVideoMouseDown(PanelVideo,Button,FMonitorDownShift,FMonitorDownPoint.X,FMonitorDownPoint.Y);
    ImageRemoteVideoMouseUp(PanelVideo,Button,Shift,FMonitorDownPoint.X,FMonitorDownPoint.Y);
  end;
end;
function TRemoteSessionForm.QualityMonitorSampleDue(ANow:QWord):Boolean;
begin Result:=Assigned(FQualityMonitor) and FQualityMonitor.QualityMonitorSampleDue(ANow);end;
procedure TRemoteSessionForm.UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string;const ADecoder:string);
begin FQualityMonitor.UpdateQualityMonitor(ANow,ABytes,AFrames,ACodec,ANetBird,ARendezvous,AProxy,ADecoder);end;

procedure TRemoteSessionForm.AfterConstruction;
var Work: TRect; W, H: Integer;
begin
  inherited AfterConstruction;
  { Select the assistant monitor while hidden. The first frame determines
    the final aspect ratio before the window becomes visible. }
  if Owner is TCustomForm then
    Work := TCustomForm(Owner).Monitor.WorkareaRect
  else
    Work := Monitor.WorkareaRect;
  W := Max(1, Work.Width * 9 div 10);
  H := Max(1, Work.Height * 4 div 5);
  Position := poDesigned;
  SetBounds(Work.Left + (Work.Width - W) div 2,
    Work.Top + (Work.Height - H) div 2, W, H);
end;

destructor TRemoteSessionForm.Destroy;
begin
  FReplicatedPointer:=False;
  InstallPointerSubclass(False);
  FreeAndNil(FQualityMonitor);
  Application.RemoveAsyncCalls(Self);
  ReleaseVideoPresenter;
  FRemoteCursorOverlay.Free;
  inherited Destroy;
end;

procedure TRemoteSessionForm.RefreshRemoteCursorOverlay;
var
  DisplayHeight: Integer;
  DisplayLeft: Integer;
  DisplayOrigin: TPoint;
  DisplayTop: Integer;
  DisplayWidth: Integer;
  FrameHeight: Integer;
  FrameWidth: Integer;
  Overlay: TWindowsRemoteCursorOverlay;
  Region: TCaptureRegion;
  Scale: Double;
  ScaledState: TRemoteCursorState;
begin
  Overlay := TWindowsRemoteCursorOverlay(FRemoteCursorOverlay);
  if not Assigned(Overlay) then
    Exit;
  if FClosingSession or (FControlActive and FLocalCursorPresentationActive) then
  begin
    Overlay.Hide;
    Exit;
  end;
  if not Visible or not Active or not FRemoteCursorAvailable or
    not FRemoteCursorState.Visible then
  begin
    Overlay.Hide;
    Exit;
  end;
  FrameWidth := FVideoWidth;
  FrameHeight := FVideoHeight;
  CalculatePreviewDisplayRect(PanelVideo.Width, PanelVideo.Height,
    FrameWidth, FrameHeight, DisplayLeft, DisplayTop, DisplayWidth,
    DisplayHeight);
  if (DisplayWidth < 2) or (DisplayHeight < 2) then
  begin
    Overlay.Hide;
    Exit;
  end;
  DisplayOrigin.X := DisplayLeft;
  DisplayOrigin.Y := DisplayTop;
  DisplayOrigin := PanelVideo.ClientToScreen(DisplayOrigin);
  Region := CreateCaptureRegion(DisplayOrigin.X, DisplayOrigin.Y,
    DisplayWidth, DisplayHeight);
  Overlay.SetTargetRegion(Region);
  Scale := DisplayWidth / FrameWidth;
  ScaledState := FRemoteCursorState;
  ScaledState.Width := EnsureRange(Round(ScaledState.Width * Scale), 1,
    REMOTE_CURSOR_MAX_DIMENSION);
  ScaledState.Height := EnsureRange(Round(ScaledState.Height * Scale), 1,
    REMOTE_CURSOR_MAX_DIMENSION);
  ScaledState.HotspotX := EnsureRange(
    Round(FRemoteCursorState.HotspotX * Scale), 0,
    ScaledState.Width - 1);
  ScaledState.HotspotY := EnsureRange(
    Round(FRemoteCursorState.HotspotY * Scale), 0,
    ScaledState.Height - 1);
  Overlay.Show(ScaledState, HCURSOR(Screen.Cursors[
    RemoteCursorStateToLCL(FRemoteCursorState, Scale)]));
end;

procedure TRemoteSessionForm.ClearLocalCursorPresentation;
begin
  FReplicatedPointer:=False;
  if Assigned(FQualityMonitor) then FQualityMonitor.SetPointerPassthrough(False);
  FLocalCursorTick:=0;
  FLocalCursorPresentationActive := False;
  RefreshRemoteCursorOverlay;
end;

procedure TRemoteSessionForm.BeginSessionClose;
begin
  FReplicatedPointer:=False;
  FLocalCursorTick:=0;
  EndQualityDrag;
  FClosingSession := True;
  QualityMonitorPanel.Visible := False;
  ResetQualityMonitor;
  FLocalCursorPresentationActive := False;
  FRemoteCursorAvailable := False;
  TWindowsRemoteCursorOverlay(FRemoteCursorOverlay).Hide;
  SetPreviewCursor(False);
end;

function TRemoteSessionForm.RemoteCursorOverlayVisible: Boolean;
begin
  Result := TWindowsRemoteCursorOverlay(FRemoteCursorOverlay).Visible;
end;

procedure TRemoteSessionForm.ActivateLocalCursorPresentation;
begin
  if FClosingSession or not FControlActive then
    Exit;
  FLocalCursorPresentationActive := True;
  TWindowsRemoteCursorOverlay(FRemoteCursorOverlay).Hide;
  SetPreviewCursor(False);
end;

procedure TRemoteSessionForm.ApplyPointerCursor(X, Y: Integer);
begin
  if ShouldHideLocalPreviewCursor(FControlActive,
    PanelVideo.Width, PanelVideo.Height, FVideoWidth, FVideoHeight, X, Y) then
  begin
    { Keep the local pointer visible before the first click. Only input
      capture, activated by that click, sends movement to the remote peer. }
    ActivateLocalCursorPresentation;
  end
  else
    SetPreviewCursor(False);
end;

procedure TRemoteSessionForm.SetPreviewCursor(AHide: Boolean);
var
  LocalCursor: TCursor;
  NativeCursor: HCURSOR;
  PointerPosition: TPoint;
  PointerWindow: HWND;
  OverVideo, OverMonitor: Boolean;
  L,T,W,H:Integer;
  Scale:Double;
begin
  OverVideo := False;
  OverMonitor := False;
  LocalCursor := crDefault;
  if Visible and PanelVideo.HandleAllocated and GetCursorPos(PointerPosition) then
  begin
    PointerWindow := WindowFromPoint(PointerPosition);
    OverVideo := (PointerWindow = PanelVideo.Handle) or
      Windows.IsChild(PanelVideo.Handle, PointerWindow);
    OverMonitor := QualityMonitorPanel.Visible and
      ((PointerWindow = QualityMonitorPanel.Handle) or
       Windows.IsChild(QualityMonitorPanel.Handle, PointerWindow));
    if not ReplicatedPointerAtCurrentPosition and (OverMonitor or (ToolbarPanel.Visible and
      ((PointerWindow = ToolbarPanel.Handle) or Windows.IsChild(ToolbarPanel.Handle, PointerWindow))) or
      (CollapseTabPanel.Visible and (PointerWindow=CollapseTabPanel.Handle))) then
      OverVideo := False;
  end;
  if AHide then
  begin
    LocalCursor := crNone;
    ImageRemoteVideo.Cursor := crNone;
    PanelVideo.Cursor := crNone;
    Cursor := crDefault;
    if OverVideo then Windows.SetCursor(0);
  end
  else
  begin
    LocalCursor := crDefault;
    NativeCursor := Windows.LoadCursor(0, IDC_ARROW);
    if FLocalCursorPresentationActive and FRemoteCursorAvailable then
    begin
      CalculatePreviewDisplayRect(PanelVideo.Width, PanelVideo.Height,
        FVideoWidth,FVideoHeight,L,T,W,H);
      Scale:=1;if FVideoWidth>0 then Scale:=W/FVideoWidth;
      LocalCursor := RemoteCursorStateToLCL(FRemoteCursorState,Scale);
      NativeCursor := HCURSOR(Screen.Cursors[LocalCursor]);
    end;
    ImageRemoteVideo.Cursor := LocalCursor;
    PanelVideo.Cursor := LocalCursor;
    Cursor := crDefault;
    if OverVideo then Windows.SetCursor(NativeCursor);
  end;
  if Assigned(FQualityMonitor) then
    FQualityMonitor.SetPointerPassthrough(ReplicatedPointerAtCurrentPosition,LocalCursor);
  if OverMonitor and not ReplicatedPointerAtCurrentPosition then
    Windows.SetCursor(LoadCursor(0, IDC_SIZEALL));
end;

procedure TRemoteSessionForm.NotifyInputCaptureLost;
begin
  ClearLocalCursorPresentation;
  SetPreviewCursor(False);
  if Assigned(FOnInputCaptureLost) then
    FOnInputCaptureLost(Self);
end;

function TRemoteSessionForm.EnsureVideoPresenter:
  TWindowsD3D11VideoPresenterWorker;
begin
  if FVideoPresenterFailure <> '' then
    raise Exception.Create(FVideoPresenterFailure);
  PanelVideo.HandleNeeded;
  if not Assigned(FVideoPresenter) then
  begin
    Result := TWindowsD3D11VideoPresenterWorker.Create(PanelVideo.Handle);
    FVideoPresenter := Result;
    FVideoPresenterSink := Result;
  end
  else
  begin
    Result := TWindowsD3D11VideoPresenterWorker(FVideoPresenter);
    Result.SetTargetWindow(PanelVideo.Handle);
  end;
end;

procedure TRemoteSessionForm.ReleaseVideoPresenter;
begin
  FVideoPresenter := nil;
  FVideoPresenterSink := nil;
end;

function TRemoteSessionForm.DirectPresentationAllowed: Boolean;
begin
  Result := not FDirectPresentationDisabled;
end;

procedure TRemoteSessionForm.DisableDirectPresentation;
begin
  FDirectPresentationDisabled := True;
  ReleaseVideoPresenter;
end;

function TRemoteSessionForm.PrepareVideoPresenter: IDecodedVideoFrameSink;
begin
  if not DirectPresentationAllowed then
    Exit(nil);
  EnsureVideoPresenter;
  Result := FVideoPresenterSink;
end;

procedure TRemoteSessionForm.RefreshVideoPresenterStatistics;
var
  Presenter: TWindowsD3D11VideoPresenterWorker;
  Statistics: TVideoPresenterWorkerStatistics;
begin
  if not Assigned(FVideoPresenter) then
    Exit;
  Presenter := TWindowsD3D11VideoPresenterWorker(FVideoPresenter);
  Statistics := Presenter.Statistics;
  FVideoPresenterResizeCount := Statistics.ResizeCount;
  FVideoPresenterLastResizeMilliseconds :=
    Statistics.LastResizeDurationMilliseconds;
  FVideoPresenterMaximumResizeMilliseconds :=
    Statistics.MaximumResizeDurationMilliseconds;
  FVideoPresenterFramesQueued := Statistics.FramesQueued;
  FVideoPresenterFramesPresented := Statistics.FramesPresented;
  FVideoPresenterFramesReplaced := Statistics.FramesReplaced;
  FVideoPresenterLatencyWaitTimeouts := Statistics.FrameLatencyWaitTimeouts;
  FVideoPresenterOccludedPresents := Statistics.OccludedPresents;
  FVideoPresenterTargetRebinds := Statistics.TargetRebinds;
  FVideoPresenterAdapterDescription := Statistics.AdapterDescription;
  FVideoPresenterSharedBridge := Statistics.SharedPresentationBridge;
  FVideoPresenterInputWidth := Statistics.InputWidth;
  FVideoPresenterInputHeight := Statistics.InputHeight;
  FVideoPresenterOutputWidth := Statistics.OutputWidth;
  FVideoPresenterOutputHeight := Statistics.OutputHeight;
  FVideoPresenterLastQueueAgeMilliseconds :=
    Statistics.LastQueueAgeMilliseconds;
  FVideoPresenterMaximumQueueAgeMilliseconds :=
    Statistics.MaximumQueueAgeMilliseconds;
  FVideoPresenterLastProcessorMilliseconds :=
    Statistics.LastVideoProcessorDurationMilliseconds;
  FVideoPresenterMaximumProcessorMilliseconds :=
    Statistics.MaximumVideoProcessorDurationMilliseconds;
  FVideoPresenterLastPresentMilliseconds :=
    Statistics.LastPresentDurationMilliseconds;
  FVideoPresenterMaximumPresentMilliseconds :=
    Statistics.MaximumPresentDurationMilliseconds;
  if Statistics.LastError <> '' then
    FVideoPresenterFailure := Statistics.LastError;
end;

procedure TRemoteSessionForm.VideoResizeTimerTimer(Sender: TObject);
var
  Presenter: TWindowsD3D11VideoPresenterWorker;
begin
  FVideoResizeTimer.Enabled := False;
  if not Visible or not Assigned(FVideoPresenter) or
    (FVideoPresenterFailure <> '') or (FVideoWidth = 0) or
    (FVideoHeight = 0) then
    Exit;
  try
    PanelVideo.HandleNeeded;
    Presenter := TWindowsD3D11VideoPresenterWorker(FVideoPresenter);
    Presenter.SetTargetWindow(PanelVideo.Handle);
    Presenter.RequestResize;
    RefreshVideoPresenterStatistics;
    RefreshRemoteCursorOverlay;
    RefreshPointerCursor;
  except
    on E: Exception do
    begin
      FVideoPresenterFailure := E.Message;
      ReleaseVideoPresenter;
      ImageRemoteVideo.Visible := True;
    end;
  end;
end;

procedure TRemoteSessionForm.UpdateVideoSize(AWidth, AHeight: Cardinal);
begin
  if (FVideoWidth = AWidth) and (FVideoHeight = AHeight) then Exit;
  FVideoWidth := AWidth; FVideoHeight := AHeight;
  FitWindowToVideo;
  PositionQualityMonitor;
end;

procedure TRemoteSessionForm.WindowChrome(out CX, CY: Integer);
var Outer, Inner: TRect;
begin
  HandleNeeded;
  Windows.GetWindowRect(Handle, Outer);
  Windows.GetClientRect(Handle, Inner);
  CX := (Outer.Right - Outer.Left) - (Inner.Right - Inner.Left);
  CY := (Outer.Bottom - Outer.Top) - (Inner.Bottom - Inner.Top) + FStatusBar.Height;
end;

procedure TRemoteSessionForm.DeferredFit(Data: PtrInt);
begin FFitQueued := False; FitWindowToVideo; end;

procedure TRemoteSessionForm.FitWindowToVideo;
var R, Work: TRect; CX, CY, NativeCX, NativeCY: Integer;
begin
  if FFittingWindow or FFullScreen or (FVideoWidth = 0) or
    (FVideoHeight = 0) or not Assigned(FStatusBar) or
    (WindowState = wsMinimized) or (csLoading in ComponentState) then Exit;
  FFittingWindow := True;
  try
    Work := Monitor.WorkareaRect;
    R := BoundsRect;
    if WindowState = wsMaximized then
    begin WindowState := wsNormal; R := Work; end;
    CX := Width - ClientWidth;
    CY := Height - ClientHeight + FStatusBar.Height;
    WindowChrome(NativeCX, NativeCY);
    Dec(Work.Right, Max(0, NativeCX - CX));
    Dec(Work.Bottom, Max(0, NativeCY - CY));
    if not FInitialWindowSized then
    begin
      R := InitialViewerBounds(Monitor.WorkareaRect, Max(CX, NativeCX),
        Max(CY, NativeCY), FVideoWidth, FVideoHeight);
      { LCL bounds may exclude part of the native nonclient frame. Reserve
        margins around the actual window, not just its logical rectangle. }
      Dec(R.Right, Max(0, NativeCX - CX));
      Dec(R.Bottom, Max(0, NativeCY - CY));
      FInitialWindowSized := True;
    end
    else
      R := FitWindowBounds(R, Work, CX, CY, FVideoWidth, FVideoHeight);
    SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
  finally FFittingWindow := False; end;
end;

procedure TRemoteSessionForm.WMSizing(var Message: TLMessage);
var R: PRect; CX, CY, W, H: Integer;
begin
  if FFullScreen or (FVideoWidth = 0) or (FVideoHeight = 0) or
    not Assigned(FStatusBar) then Exit;
  R := PRect(Message.LParam);
  if R = nil then Exit;
  WindowChrome(CX, CY);
  W := Max(1, R^.Right - R^.Left - CX);
  H := Max(1, R^.Bottom - R^.Top - CY);
  if Message.WParam in [3, 6] then
  begin
    W := Round(H * Double(FVideoWidth) / FVideoHeight);
    R^.Right := R^.Left + W + CX;
  end
  else
  begin
    H := Round(W * Double(FVideoHeight) / FVideoWidth);
    if Message.WParam in [4, 5] then R^.Top := R^.Bottom - H - CY
    else R^.Bottom := R^.Top + H + CY;
  end;
  R^ := FitWindowBounds(R^, Monitor.WorkareaRect, CX, CY, FVideoWidth, FVideoHeight);
  Message.Result := 1;
end;

procedure TRemoteSessionForm.FormResize(Sender: TObject);
begin
  if not FFittingWindow and not FFitQueued and Assigned(FStatusBar) and
    not (csDestroying in ComponentState) then
  begin
    FFitQueued := True;
    Application.QueueAsyncCall(@DeferredFit, 0);
  end;
  PositionOverlay;
  RefreshRemoteCursorOverlay;
  if Assigned(FVideoResizeTimer) and Assigned(FVideoPresenter) and
    (FVideoPresenterFailure = '') and (FVideoWidth > 0) and
    (FVideoHeight > 0) then
  begin
    FVideoResizeTimer.Enabled := False;
    FVideoResizeTimer.Enabled := True;
  end;
end;

procedure TRemoteSessionForm.ToggleFullScreen;
begin
  if FFullScreen then
  begin
    ExitFullScreen;
    Exit;
  end;
  FNormalBounds := BoundsRect;
  FFullScreen := True;
  BorderStyle := bsNone;
  WindowState := wsMaximized;
  ButtonFullScreen.Caption := StrViewerWindow;
  PositionOverlay;
end;

procedure TRemoteSessionForm.ExitFullScreen;
begin
  if not FFullScreen then
    Exit;
  WindowState := wsNormal;
  BorderStyle := bsSizeable;
  BoundsRect := FNormalBounds;
  FFullScreen := False;
  FitWindowToVideo;
  ButtonFullScreen.Caption := StrViewerFullScreen;
  PositionOverlay;
end;

{ The form has no canvas to measure with until it has a handle, and this runs
  from the constructor. }
function OverlayTextWidth(const AText: string): Integer;
var
  { Qualified: the Windows unit in the implementation uses clause shadows the
    name with the GDI BITMAP record. }
  Measure: Graphics.TBitmap;
begin
  Measure := Graphics.TBitmap.Create;
  try
    Measure.Canvas.Font := Screen.SystemFont;
    Result := Measure.Canvas.TextWidth(AText);
  finally
    Measure.Free;
  end;
end;

{ The widest of the captions these buttons ever carry, so that every one of
  them can be made that wide.

  Sizing each to its own words left two buttons of different lengths sitting
  side by side over the picture, which reads as an accident rather than as a
  pair. Finestra is in the list because the full-screen action swaps to it and
  back, and a button that changed width as it was pressed would be worse than
  either. }
function WidestOverlayButton(const ACaptions: array of string): Integer;
var
  Index: Integer;
  Width: Integer;
begin
  Result := 0;
  for Index := Low(ACaptions) to High(ACaptions) do
  begin
    Width := OverlayTextWidth(ACaptions[Index]);
    if Width > Result then
      Result := Width;
  end;
  Result := Result + 34;
end;

procedure TRemoteSessionForm.BuildOverlayToolbar;
begin
  FStatusBar := ViewerStatusPanel;
  FOverlay := ToolbarPanel;
  FCollapseButton := CollapseButton;
  FCollapseButton.OnClick := @CollapseClicked;
  ButtonFullScreen.Caption := StrViewerFullScreen;
  ButtonClose.Caption := StrViewerDisconnect;
  FOverlayVisible := False;
  SetOverlayVisible(False);
  PositionOverlay;
  ApplyTheme(Self);
  ToolbarPanel.Color := ControlToolbar.Color;
  CollapseTabPanel.Color := ControlToolbar.Color;
  PanelVideo.Color := clBlack;
end;

procedure TRemoteSessionForm.PositionOverlay;
begin
  if not Assigned(FOverlay) then Exit;
  InstallPointerSubclass;
  LayoutRemoteToolbar(PanelVideo, FOverlay, CollapseTabPanel, ControlToolbar,
    ButtonFullScreen, ButtonFiles, ButtonActions, ButtonDisplay, ButtonClose,
    FOverlayVisible);
  PositionQualityMonitor;
end;

procedure TRemoteSessionForm.SetOverlayVisible(AVisible: Boolean);
begin
  FOverlayVisible := AVisible;
  SetRemoteToolbarExpanded(FOverlay, FCollapseButton, AVisible);
  PositionOverlay;
end;

procedure TRemoteSessionForm.CollapseClicked(ASender: TObject);
begin
  FReplicatedPointer:=False;
  SetOverlayVisible(not FOverlayVisible);
end;

procedure TRemoteSessionForm.ButtonCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TRemoteSessionForm.ButtonFullScreenClick(Sender: TObject);
begin
  ToggleFullScreen;
end;

procedure TRemoteSessionForm.FormClose(Sender: TObject;
  var CloseAction: TCloseAction);
begin
  BeginSessionClose;
  NotifyInputCaptureLost;
  CloseAction := caHide;
  { Nothing here touches the window itself. Leaving full screen changes
    BorderStyle, and the LCL recreates the window handle when that changes -
    in the middle of closing it. Closing from full screen then put the window
    back on screen, windowed and blank, instead of taking it away, and the
    request that should have ended the session never got this far. Full screen
    is left later, once the window is hidden and a recreated handle costs
    nothing.

    Both ways out lead here, the toolbar action and the title bar's own close,
    so the session is ended in one place. The session teardown hides this
    window rather than closing it, so this cannot come back on itself. }
  if Assigned(FOnDisconnectRequested) then
    FOnDisconnectRequested(Self);
end;

procedure TRemoteSessionForm.FormDeactivate(Sender: TObject);
begin
  EndQualityDrag;
  if Assigned(FRemoteCursorOverlay) then
    TWindowsRemoteCursorOverlay(FRemoteCursorOverlay).Hide;
  NotifyInputCaptureLost;
end;

{ F11 is the only local fullscreen shortcut. }
function IsFullScreenToggleKey(AKey: Word): Boolean;
begin
  Result := AKey = VK_F11;
end;

procedure TRemoteSessionForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  { Nothing on this window may hold the keyboard.

    A keystroke that travels as text is deliberately not swallowed - it has to
    reach the step that turns it into a character - which means the overlay
    buttons see it too, and a button with focus treats a space as a press.
    Somebody typing a sentence into the other machine would close their own
    session with the first word. Focus goes back to the window, where a key
    means nothing locally. }
  if Assigned(ActiveControl) then
    ActiveControl := nil;
  if IsFullScreenToggleKey(Key) then
  begin
    ToggleFullScreen;
    Key := 0;
    Exit;
  end;
  if FFullScreen and (Key = VK_ESCAPE) then
  begin
    FConsumedEscapeKey := True;
    ExitFullScreen;
    Key := 0;
    Exit;
  end;
  if Assigned(FOnRemoteKeyDown) then
    FOnRemoteKeyDown(Sender, Key, Shift);
end;

procedure TRemoteSessionForm.FormKeyUp(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if IsFullScreenToggleKey(Key) then
    Exit;
  if (Key = VK_ESCAPE) and FConsumedEscapeKey then
  begin
    FConsumedEscapeKey := False;
    Key := 0;
    Exit;
  end;
  if Assigned(FOnRemoteKeyUp) then
    FOnRemoteKeyUp(Sender, Key, Shift);
end;

{ Passed straight through. The window's own shortcuts are handled on the key
  events above, which run first; whatever reaches here is text. }
procedure TRemoteSessionForm.FormTextTyped(Sender: TObject;
  var UTF8Key: TUTF8Char);
begin
  if Assigned(FOnRemoteTextTyped) then
    FOnRemoteTextTyped(Sender, UTF8Key);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FReplicatedPointer:=False;
  SetFocus;
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseDown) then
    FOnRemoteMouseDown(Sender, Button, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseLeave(Sender: TObject);
begin
  SetPreviewCursor(False);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseMove(Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
begin
  if ReplicatedPointerAtCurrentPosition then Exit;
  FReplicatedPointer:=False;
  NoteLocalPointer(X,Y);
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseMove) then
    FOnRemoteMouseMove(Sender, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseUp(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FReplicatedPointer:=False;
  NoteLocalPointer(X,Y);
  ApplyPointerCursor(X, Y);
  if Assigned(FOnRemoteMouseUp) then
    FOnRemoteMouseUp(Sender, Button, Shift, X, Y);
end;

procedure TRemoteSessionForm.ImageRemoteVideoMouseWheel(Sender: TObject;
  Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
  var Handled: Boolean);
begin
  if Assigned(FOnRemoteMouseWheel) then
    FOnRemoteMouseWheel(Sender, Shift, WheelDelta, MousePos, Handled);
end;

procedure TRemoteSessionForm.ClearVideo(AHideWindow: Boolean);
begin
  SetRemoteDesktopLayout(Default(TDesktopLayout));
  BeginSessionClose;
  if Assigned(FVideoResizeTimer) then
    FVideoResizeTimer.Enabled := False;
  FLocalCursorPresentationActive := False;
  FRemoteCursorAvailable := False;
  if Assigned(FRemoteCursorOverlay) then
    TWindowsRemoteCursorOverlay(FRemoteCursorOverlay).Hide;
  SetControlState(False, False, False);
  ImageRemoteVideo.Picture.Clear;
  ImageRemoteVideo.Visible := True;
  ReleaseVideoPresenter;
  FVideoPresenterFailure := '';
  FVideoPresenterResizeCount := 0;
  FVideoPresenterLastResizeMilliseconds := 0;
  FVideoPresenterMaximumResizeMilliseconds := 0;
  FVideoPresenterFramesQueued := 0;
  FVideoPresenterFramesPresented := 0;
  FVideoPresenterAdapterDescription := '';
  FVideoPresenterSharedBridge := False;
  FVideoPresenterInputWidth := 0;
  FVideoPresenterInputHeight := 0;
  FVideoPresenterOutputWidth := 0;
  FVideoPresenterOutputHeight := 0;
  FVideoPresenterFramesReplaced := 0;
  FVideoPresenterTargetRebinds := 0;
  FVideoPresenterLastQueueAgeMilliseconds := 0;
  FVideoPresenterMaximumQueueAgeMilliseconds := 0;
  FVideoPresenterLastProcessorMilliseconds := 0;
  FVideoPresenterMaximumProcessorMilliseconds := 0;
  FVideoPresenterLastPresentMilliseconds := 0;
  FVideoPresenterMaximumPresentMilliseconds := 0;
  FVideoWidth := 0;
  FVideoHeight := 0;
  FInitialWindowSized := False;
  LabelSessionState.Caption := StrViewerNoVideo;
  if AHideWindow then
  begin
    { Hidden first, then taken out of full screen. The other order changes
      BorderStyle on a window that is still on screen, and the handle the LCL
      recreates for that comes back visible. }
    Hide;
    ExitFullScreen;
  end;
end;

procedure TRemoteSessionForm.SetRemoteCursorState(
  const AState: TRemoteCursorState);
var P:TPoint;L,T,W,H:Integer;
begin
  if FControlActive and FLocalCursorPresentationActive and not FClosingSession and
    PointerOverVideo(PanelVideo.ScreenToClient(LocalPointerPosition),ReplicatedPointerAtCurrentPosition) and
    ShouldFollowRemoteCursor(AState,FRemoteCursorState,FRemoteCursorAvailable,
      FLocalCursorTick,GetTickCount64,FLocalPointerX,FLocalPointerY) then begin
    CalculatePreviewDisplayRect(PanelVideo.Width,PanelVideo.Height,FVideoWidth,FVideoHeight,L,T,W,H);
    P:=Types.Point(L+Round(Int64(AState.NormalizedX)*(W-1)/65535),
      T+Round(Int64(AState.NormalizedY)*(H-1)/65535));
    if PointerOverVideo(P,True) then begin
      FReplicatedPointerPosition:=PanelVideo.ClientToScreen(P);
      FReplicatedPointer:=True; { Before the native move can dispatch messages. }
      if not SetLocalPointerPosition(FReplicatedPointerPosition) then FReplicatedPointer:=False;
    end;
  end;
  FRemoteCursorState := AState;
  FRemoteCursorAvailable := True;
  RefreshRemoteCursorOverlay;
  if FControlActive and FLocalCursorPresentationActive then
    SetPreviewCursor(False);
end;

function TRemoteSessionForm.LocalPointerPosition:TPoint;
begin Result:=Mouse.CursorPos;end;
function TRemoteSessionForm.SetLocalPointerPosition(const P:TPoint):Boolean;
begin Result:=Windows.SetCursorPos(P.X,P.Y);end;
function TRemoteSessionForm.ReplicatedPointerAtCurrentPosition:Boolean;
begin Result:=FReplicatedPointer and (LocalPointerPosition=FReplicatedPointerPosition);end;
function TRemoteSessionForm.PointerOverVideo(const P:TPoint;IncludeLocalOverlays:Boolean):Boolean;
var L,T,W,H:Integer;
begin
  CalculatePreviewDisplayRect(PanelVideo.Width,PanelVideo.Height,FVideoWidth,FVideoHeight,L,T,W,H);
  Result:=Visible and Active and ViewerPointInVideo(P,Types.Rect(L,T,L+W,T+H),
    ToolbarPanel.BoundsRect,CollapseTabPanel.BoundsRect,QualityMonitorPanel.BoundsRect,
    ToolbarPanel.Visible,CollapseTabPanel.Visible,QualityMonitorPanel.Visible,IncludeLocalOverlays);
end;
procedure TRemoteSessionForm.NoteLocalPointer(X,Y:Integer);
begin
  if FControlActive and NormalizePreviewPoint(PanelVideo.Width,PanelVideo.Height,
    FVideoWidth,FVideoHeight,X,Y,FLocalPointerX,FLocalPointerY) then
    FLocalCursorTick:=GetTickCount64;
end;
procedure TRemoteSessionForm.LocalToolbarMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
begin if not ReplicatedPointerAtCurrentPosition then FReplicatedPointer:=False;end;
procedure TRemoteSessionForm.LocalToolbarMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin FReplicatedPointer:=False;end;

procedure TRemoteSessionForm.SetVideoQualitySelection(Index: Integer);
begin
  QualityItem.Checked := Index = 0;
  BalancedItem.Checked := Index = 1;
  DataSaverItem.Checked := Index = 2;
end;
procedure TRemoteSessionForm.SetControlState(AAvailable, APending,
  AActive: Boolean);
begin
  if FControlActive and not AActive then
    NotifyInputCaptureLost;
  FControlActive := AActive;
  if not AActive then
  begin
    FMonitorPress:=False;
    FLocalCursorPresentationActive := False;
    SetPreviewCursor(False);
  end;
end;

procedure TRemoteSessionForm.SetSessionState(const AText: string;
  AConnected: Boolean);
begin
  LabelSessionState.Caption := AText;
end;

procedure TRemoteSessionForm.SetVideoPicture(APicture: TGraphic;
  const AStatus: string; AShowWindow: Boolean);
begin
  { On Win32, amOn selects HALFTONE for StretchBlt. The default mode can use
    COLORONCOLOR, which visibly pixelates text and window edges whenever the
    assisted desktop is fitted to a differently sized assistant surface. }
  ImageRemoteVideo.AntialiasingMode := amOn;
  ImageRemoteVideo.Center := True;
  ImageRemoteVideo.Proportional := True;
  ImageRemoteVideo.Stretch := True;
  ImageRemoteVideo.Picture.Assign(APicture);
  ImageRemoteVideo.Visible := True;
  UpdateVideoSize(APicture.Width, APicture.Height);
  LabelSessionState.Caption := AStatus;
  RefreshRemoteCursorOverlay;
  RefreshPointerCursor;
  if AShowWindow and not Visible then
    ShowRemoteWindow;
end;

procedure TRemoteSessionForm.SetVideoImage(AImage: TLazIntfImage;
  const AStatus: string; AShowWindow: Boolean);
begin
  if not Assigned(AImage) then
    Exit;
  ImageRemoteVideo.AntialiasingMode := amOn;
  ImageRemoteVideo.Center := True;
  ImageRemoteVideo.Proportional := True;
  ImageRemoteVideo.Stretch := True;
  ImageRemoteVideo.Picture.Bitmap.LoadFromIntfImage(AImage);
  ImageRemoteVideo.Visible := True;
  UpdateVideoSize(AImage.Width, AImage.Height);
  LabelSessionState.Caption := AStatus;
  RefreshRemoteCursorOverlay;
  RefreshPointerCursor;
  if AShowWindow and not Visible then
    ShowRemoteWindow;
end;

function TRemoteSessionForm.SetVideoPixels(const APixels: TBytes;
  AWidth, AHeight, AStride: Cardinal; const AStatus: string;
  AShowWindow: Boolean): Boolean;
var
  Presenter: TWindowsD3D11VideoPresenterWorker;
begin
  Result := False;
  if (FVideoPresenterFailure <> '') or not DirectPresentationAllowed then
    Exit;
  try
    Presenter := EnsureVideoPresenter;
    ImageRemoteVideo.Visible := False;
    if not Presenter.QueueBgra(APixels, AWidth, AHeight, AStride) then
    begin
      RefreshVideoPresenterStatistics;
      if FVideoPresenterFailure <> '' then
        raise Exception.Create(FVideoPresenterFailure);
      Exit;
    end;
    RefreshVideoPresenterStatistics;
    UpdateVideoSize(AWidth, AHeight);
    LabelSessionState.Caption := AStatus;
    RefreshRemoteCursorOverlay;
    RefreshPointerCursor;
    if AShowWindow and not Visible then
      ShowRemoteWindow;
    Result := True;
  except
    on E: Exception do
    begin
      FVideoPresenterFailure := E.Message;
      ReleaseVideoPresenter;
      ImageRemoteVideo.Visible := True;
    end;
  end;
end;

function TRemoteSessionForm.SetVideoSurface(
  const ASurface: IDecodedVideoFrameSurface; AWidth, AHeight: Cardinal;
  const AStatus: string; AShowWindow: Boolean): Boolean;
var
  Presenter: TWindowsD3D11VideoPresenterWorker;
begin
  Result := False;
  if not Assigned(ASurface) or (FVideoPresenterFailure <> '') or
    not DirectPresentationAllowed then
    Exit;
  try
    Presenter := EnsureVideoPresenter;
    if not Presenter.QueueD3D11Surface(ASurface, AWidth, AHeight) then
    begin
      RefreshVideoPresenterStatistics;
      if FVideoPresenterFailure <> '' then
        raise Exception.Create(FVideoPresenterFailure);
      Exit;
    end;
    ImageRemoteVideo.Visible := False;
    RefreshVideoPresenterStatistics;
    UpdateVideoSize(AWidth, AHeight);
    LabelSessionState.Caption := AStatus;
    RefreshRemoteCursorOverlay;
    RefreshPointerCursor;
    if AShowWindow and not Visible then
      ShowRemoteWindow;
    Result := True;
  except
    on E: Exception do
    begin
      FVideoPresenterFailure := E.Message;
      ReleaseVideoPresenter;
      ImageRemoteVideo.Visible := True;
    end;
  end;
end;

procedure TRemoteSessionForm.ObserveDirectVideoFrame(AWidth,
  AHeight: Cardinal; const AStatus: string; AShowWindow: Boolean);
begin
  ImageRemoteVideo.Visible := False;
  UpdateVideoSize(AWidth, AHeight);
  LabelSessionState.Caption := AStatus;
  RefreshVideoPresenterStatistics;
  RefreshRemoteCursorOverlay;
  RefreshPointerCursor;
  if AShowWindow and not Visible then
    ShowRemoteWindow;
end;

procedure TRemoteSessionForm.RefreshPointerCursor;
var
  ClientPosition: TPoint;
  ScreenPosition: TPoint;
begin
  RefreshRemoteCursorOverlay;
  if not Visible or not Active or not Windows.GetCursorPos(ScreenPosition) then
    Exit;
  ClientPosition := ScreenToClient(ScreenPosition);
  if PtInRect(ClientRect, ClientPosition) then
    ApplyPointerCursor(ClientPosition.X - PanelVideo.Left,
      ClientPosition.Y - PanelVideo.Top);
end;

procedure TRemoteSessionForm.ShowRemoteWindow;
begin
  if (FVideoWidth = 0) or (FVideoHeight = 0) then Exit;
  if not Visible then FQualityMonitor.BeginInitialPlacement;
  FClosingSession := False;
  PositionQualityMonitor;
  if not Visible then SetOverlayVisible(False);
  DoubleBuffered := True;
  if WindowState = wsMinimized then
    WindowState := wsNormal;
  FitWindowToVideo;
  Show;
  FitWindowToVideo;
  BringToFront;
  FQualityMonitor.CompleteInitialPlacement;
  if Owner is TCustomForm then
    TCustomForm(Owner).WindowState := wsMinimized;
end;

{$ENDIF}
end.
