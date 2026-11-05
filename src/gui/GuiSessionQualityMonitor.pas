unit GuiSessionQualityMonitor;
{$mode objfpc}{$H+}
{$IFDEF DARWIN}{$modeswitch objectivec1}{$ENDIF}
interface
uses Classes, SysUtils, Types, Forms, Controls, ExtCtrls, StdCtrls, Menus, LetsAssistDisplayModes;
type
  TReleaseQualityInput = procedure of object;
  TSessionQualityMonitor = class
  private
    FForm:TForm;
    PanelVideo:TWinControl;
    QualityMonitorPanel:TPanel;
    QualityMonitorNames,QualityMonitorValues:TLabel;
    QualityMonitorItem:TMenuItem;
    FOverlay,FCollapseTab:TControl;
    FOverlayVisible,FClosingSession:Boolean;
    FOverlayHeight,FVideoWidth,FVideoHeight,FVideoTopInset:Integer;
    FRemoteLayout:TDesktopLayout;
    FNativeDisplayBounds:Boolean;
    FDisplayBounds:TRect;
    FSettingsDirectory:string;
    FReleaseInput:TReleaseQualityInput;
    FQualityTick, FQualityBytes, FQualityFrames: QWord;
    FQualitySampleValid: Boolean;
    FQualityDragging, FQualityMoved: Boolean;
    FQualityDragOffset: TPoint;
    FQualityPositionX, FQualityPositionY: Double;
    FInitialPlacementPending,FInitialPlacementArmed,FInitialPlacementQueued:Boolean;
    FInitialPlacementBounds:TRect;
    FPointerPassthrough:Boolean;
    FPanelCursor,FNamesCursor,FValuesCursor:TCursor;
    procedure DisplayBounds(out X,Y,W,H:Integer);
    procedure PositionQualityMonitor;
    procedure QueueInitialPlacement;
    procedure CompleteDeferredPlacement(Data:PtrInt);
  public
    constructor Create(Form:TForm;Video:TWinControl;Panel:TPanel;Names,Values:TLabel;
      Item:TMenuItem;Overlay,CollapseTab:TControl;ReleaseInput:TReleaseQualityInput;
      const SettingsDirectory:string='');
    destructor Destroy;override;
    property Dragging:Boolean read FQualityDragging;
    procedure BeginInitialPlacement;
    procedure CompleteInitialPlacement;
    procedure Layout(VideoWidth,VideoHeight:Integer;OverlayVisible,Closing:Boolean;NativeBounds:Types.PRect=nil;VideoTopInset:Integer=0);
    procedure SetRemoteDesktopLayout(const Value:TDesktopLayout);
    procedure EndQualityDrag;
    procedure SetPointerPassthrough(Value:Boolean;RemoteCursor:TCursor=crDefault);
    procedure ResetQualityMonitor;
    procedure QualityMonitorClicked(Sender:TObject);
    procedure QualityMonitorMouseDown(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure QualityMonitorMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
    function QualityMonitorSampleDue(ANow:QWord):Boolean;
    procedure UpdateQualityMonitor(ANow,ABytes,AFrames:QWord;const ACodec,ANetBird,ARendezvous,AProxy:string;const ADecoder:string='--');
  end;
implementation
uses Math, Dialogs, LCLType, LetsAssistStrings, LetsAssistLogPaths,
  LetsAssistSettingsStore, LetsAssistRemoteInputCoordinates
  {$IFDEF WINDOWS}, Windows{$ENDIF}{$IFDEF DARWIN}, CocoaAll{$ENDIF};
constructor TSessionQualityMonitor.Create(Form:TForm;Video:TWinControl;Panel:TPanel;Names,Values:TLabel;
  Item:TMenuItem;Overlay,CollapseTab:TControl;ReleaseInput:TReleaseQualityInput;const SettingsDirectory:string);
var Saved:TStringList;Path:string;
begin
  inherited Create;
  FForm:=Form;PanelVideo:=Video;QualityMonitorPanel:=Panel;
  QualityMonitorNames:=Names;QualityMonitorValues:=Values;QualityMonitorItem:=Item;
  FPanelCursor:=Panel.Cursor;FNamesCursor:=Names.Cursor;FValuesCursor:=Values.Cursor;
  FOverlay:=Overlay;FCollapseTab:=CollapseTab;FReleaseInput:=ReleaseInput;
  FSettingsDirectory:=SettingsDirectory;
  if FSettingsDirectory='' then FSettingsDirectory:=LetsAssistDataDirectory;
  FSettingsDirectory:=IncludeTrailingPathDelimiter(FSettingsDirectory);
  QualityMonitorNames.Caption := StrQualityMonitorNames;
  ResetQualityMonitor;
  Saved:=TStringList.Create;
  try
    Path:=FSettingsDirectory+'quality-monitor-v1.txt';
    try
      if UnifiedSettings(Path) then begin
        ReadSettings(Path,Saved);QualityMonitorItem.Checked:=(Saved.Count=1) and (Saved[0]='1');
      end;
    except QualityMonitorItem.Checked:=False;end;
  finally Saved.Free;end;
end;
destructor TSessionQualityMonitor.Destroy;
begin Application.RemoveAsyncCalls(Self);EndQualityDrag;inherited Destroy;end;
procedure TSessionQualityMonitor.BeginInitialPlacement;
begin
  SetPointerPassthrough(False);
  Application.RemoveAsyncCalls(Self);
  FInitialPlacementQueued:=False;
  FInitialPlacementPending:=True;
  FInitialPlacementArmed:=False;
  EndQualityDrag;
  QualityMonitorPanel.Visible:=False;
end;
procedure TSessionQualityMonitor.CompleteInitialPlacement;
begin
  if not FInitialPlacementPending then Exit;
  FInitialPlacementArmed:=True;
  PositionQualityMonitor;
end;
procedure TSessionQualityMonitor.QueueInitialPlacement;
begin
  if not FInitialPlacementPending or not FInitialPlacementArmed or
    FInitialPlacementQueued or not FForm.Visible or FClosingSession or
    (FVideoWidth<=0) or (FVideoHeight<=0) then Exit;
  FInitialPlacementBounds:=QualityMonitorPanel.BoundsRect;
  FInitialPlacementQueued:=True;
  Application.QueueAsyncCall(@CompleteDeferredPlacement,0);
end;
procedure TSessionQualityMonitor.CompleteDeferredPlacement(Data:PtrInt);
var PreviousBounds:TRect;X,Y,W,H:Integer;
begin
  if not FInitialPlacementPending or not FInitialPlacementArmed then begin
    FInitialPlacementQueued:=False;Exit;
  end;
  PreviousBounds:=FInitialPlacementBounds;
  { Recalculate after Show/resize/native work-area updates have been delivered.
    Keep the queue flag set while laying out so this pass cannot queue itself. }
  PositionQualityMonitor;
  FInitialPlacementQueued:=False;
  if not FForm.Visible or FClosingSession or (FVideoWidth<=0) or
    (FVideoHeight<=0) then Exit;
  DisplayBounds(X,Y,W,H);
  if (W<=0) or (H<=0) then Exit;
  if not EqualRect(PreviousBounds,QualityMonitorPanel.BoundsRect) then begin
    QueueInitialPlacement;Exit;
  end;
  FInitialPlacementPending:=False;
  FInitialPlacementArmed:=False;
  PositionQualityMonitor;
end;
procedure TSessionQualityMonitor.Layout(VideoWidth,VideoHeight:Integer;OverlayVisible,Closing:Boolean;NativeBounds:Types.PRect;VideoTopInset:Integer);
begin
  FVideoTopInset:=Max(0,VideoTopInset);
  FNativeDisplayBounds:=Assigned(NativeBounds);
  if FNativeDisplayBounds then FDisplayBounds:=NativeBounds^;
  FVideoWidth:=VideoWidth;FVideoHeight:=VideoHeight;FOverlayVisible:=OverlayVisible;
  FClosingSession:=Closing;FOverlayHeight:=0;
  if Assigned(FOverlay) then FOverlayHeight:=FOverlay.Height;
  PositionQualityMonitor;
end;
procedure TSessionQualityMonitor.SetRemoteDesktopLayout(const Value:TDesktopLayout);
begin
  if (FRemoteLayout.Height=Value.Height) and (FRemoteLayout.TopInset=Value.TopInset) then Exit;
  FRemoteLayout:=Value;
  PositionQualityMonitor;
end;
procedure TSessionQualityMonitor.DisplayBounds(out X,Y,W,H:Integer);
var TopInset:Integer;
{$IFDEF DARWIN}
  Work,NativeBounds:TRect;View:NSView;Window:NSWindow;Screen:NSScreen;
  NativeFrame,NativeWork,Local:NSRect;MenuHeight,TopLimit:Double;
{$ENDIF}
begin
  { Cocoa TImage rounds its destination differently from the Windows presenter.
    Use the actual platform display rectangle for both layout and dragging. }
  if FNativeDisplayBounds then begin
    X:=FDisplayBounds.Left;Y:=FDisplayBounds.Top;
    W:=FDisplayBounds.Width;H:=FDisplayBounds.Height;
  end else CalculatePreviewDisplayRect(PanelVideo.ClientWidth,PanelVideo.ClientHeight,
    FVideoWidth,FVideoHeight,X,Y,W,H);
  { Scale the assisted menu band into the actual displayed image rectangle.
    The ratio avoids mixing remote logical points, Retina backing pixels,
    encoder output size and local DPI. Padding below it remains local LCL
    units. The fallback supplied by the adapter is only for older peers. }
  TopInset:=FVideoTopInset; { Conservative fallback for older peers. }
  if FRemoteLayout.Height>0 then
    TopInset:=(QWord(Max(0,H))*FRemoteLayout.TopInset+FRemoteLayout.Height-1) div FRemoteLayout.Height;
  Inc(Y,Min(H,TopInset));H:=Max(0,H-TopInset);
  {$IFDEF DARWIN}
  { Intersect in LCL logical screen coordinates. A Cocoa borderless window can
    overlap the menu/Dock even when the video destination itself starts at 0. }
  if Assigned(FForm.Monitor) then begin
    Work:=FForm.Monitor.WorkareaRect;
    Work.TopLeft:=PanelVideo.ScreenToClient(Work.TopLeft);
    Work.BottomRight:=PanelVideo.ScreenToClient(Work.BottomRight);
    { Resolve the window's current screen natively. LCL work-area coordinates
      can lag a borderless/fullscreen transition; ScreenToClient alone then
      places the monitor partly over the menu bar when the toolbar collapses.
      Keep menu-bar space reserved even while macOS auto-hides that bar. }
    PanelVideo.HandleNeeded;View:=NSView(PanelVideo.Handle);Window:=View.window;
    if Assigned(Window) then begin
      Screen:=Window.screen;
      if Assigned(Screen) then begin
        NativeFrame:=Screen.frame;NativeWork:=Screen.visibleFrame;
        MenuHeight:=22;
        if Assigned(NSApp.mainMenu) then
          MenuHeight:=Max(MenuHeight,NSApp.mainMenu.menuBarHeight);
        TopLimit:=Min(NativeWork.origin.y+NativeWork.size.height,
          NativeFrame.origin.y+NativeFrame.size.height-MenuHeight);
        NativeWork.size.height:=Max(0,TopLimit-NativeWork.origin.y);
        Local:=View.convertRect_fromView(Window.convertRectFromScreen(NativeWork),nil);
        if not View.isFlipped then
          Local.origin.y:=View.bounds.size.height-Local.origin.y-Local.size.height;
        NativeBounds:=Types.Rect(Ceil(Local.origin.x),Ceil(Local.origin.y),
          Floor(Local.origin.x+Local.size.width),Floor(Local.origin.y+Local.size.height));
        { Keep both constraints: Cocoa and LCL may update at different points
          during a DPI/window transition. Neither may place the overlay beyond
          the current logical work area. }
        Work:=Types.Rect(Max(Work.Left,NativeBounds.Left),Max(Work.Top,NativeBounds.Top),
          Min(Work.Right,NativeBounds.Right),Min(Work.Bottom,NativeBounds.Bottom));
      end;
    end;
    Work:=Types.Rect(Max(X,Work.Left),Max(Y,Work.Top),
      Min(X+W,Work.Right),Min(Y+H,Work.Bottom));
    X:=Work.Left;Y:=Work.Top;
    W:=Max(0,Work.Width);H:=Max(0,Work.Height);
  end;
  {$ENDIF}
  if (FVideoWidth=0) or (FVideoHeight=0) then begin W:=0;H:=0;end;
end;
procedure TSessionQualityMonitor.ResetQualityMonitor;
begin
  FQualitySampleValid := False;
  FQualityTick := 0; FQualityBytes := 0; FQualityFrames := 0;
  QualityMonitorValues.Caption := '--' + LineEnding + '-- Mbps' + LineEnding + '--' + LineEnding + '--' + LineEnding + '--' + LineEnding + '--' + LineEnding + '--' + LineEnding + '--';
end;

procedure TSessionQualityMonitor.QualityMonitorClicked(Sender: TObject);
var Values: TStringList; Path: string;
begin
  Values := TStringList.Create;
  try
    if QualityMonitorItem.Checked then Values.Add('0') else Values.Add('1');
    try
      Path := FSettingsDirectory + 'quality-monitor-v1.txt';
      if not UnifiedSettings(Path) then EnableUnifiedSettings(FSettingsDirectory);
      WriteSettings(Path, Values);
    except
      on E: Exception do begin
        MessageDlg(Format(StrQualityMonitorSaveFailed,[E.Message]), mtError, [mbOK], 0);
        Exit;
      end;
    end;
    QualityMonitorItem.Checked := not QualityMonitorItem.Checked;
    ResetQualityMonitor;
    PositionQualityMonitor;
  finally Values.Free; end;
end;

procedure TSessionQualityMonitor.PositionQualityMonitor;
var Padding, LabelWidth, ValueWidth, TextHeight, MeasuredWidth, MeasuredHeight, TopEdge: Integer;
  DisplayLeft, DisplayTop, DisplayWidth, DisplayHeight, W, H, X, Y: Integer;
begin
  if not Assigned(QualityMonitorPanel) then Exit;
  DisplayBounds(DisplayLeft,DisplayTop,DisplayWidth,DisplayHeight);
  if (DisplayWidth < 1) or (DisplayHeight < 1) then begin
    EndQualityDrag;
    QualityMonitorPanel.Visible := False;
    Exit;
  end;
  Padding := Max(4, MulDiv(12, FForm.PixelsPerInch, 96));
  FForm.Canvas.Font.Assign(QualityMonitorPanel.Font);
  LabelWidth := Max(FForm.Canvas.TextWidth('Proxy Technician'), FForm.Canvas.TextWidth('Rendezvous'));
  ValueWidth := Max(FForm.Canvas.TextWidth('999.99 Mbps'), Max(FForm.Canvas.TextWidth('H.265 sw'), FForm.Canvas.TextWidth('Disconnected')));
  TextHeight := 8*FForm.Canvas.TextHeight('Ag');
  { Use the labels' actual multiline metrics, including the widgetset's line
    spacing. On Cocoa single-line glyph heights undercount the text and
    clip Proxy Technician. Keep the existing minimum and logical padding. }
  QualityMonitorPanel.HandleNeeded;
  QualityMonitorNames.GetPreferredSize(MeasuredWidth,MeasuredHeight,True);
  TextHeight := Max(TextHeight,MeasuredHeight);
  QualityMonitorValues.GetPreferredSize(MeasuredWidth,MeasuredHeight,True);
  TextHeight := Max(TextHeight,MeasuredHeight);
  W := Min(DisplayWidth, LabelWidth + ValueWidth + 3*Padding);
  H := Min(DisplayHeight, TextHeight + 2*Padding);
  TopEdge := DisplayTop + Padding;
  if FOverlayVisible then TopEdge := Max(TopEdge,FOverlayHeight + Padding);
  { Use the displayed image bounds (excluding letterboxing), and one atomic
    bounds update. The LFM does not also anchor this panel to the right. }
  X:=Max(DisplayLeft,DisplayLeft+DisplayWidth-W-Padding);
  Y:=Max(DisplayTop,Min(TopEdge,DisplayTop+DisplayHeight-H));
  if FQualityMoved then begin
    X:=DisplayLeft+Round(FQualityPositionX*(DisplayWidth-W));
    Y:=DisplayTop+Round(FQualityPositionY*(DisplayHeight-H));
  end;
  QualityMonitorPanel.SetBounds(X,Y,W,H);
  QualityMonitorNames.SetBounds(Padding,Padding,LabelWidth,TextHeight);
  QualityMonitorValues.SetBounds(LabelWidth+2*Padding,Padding,
    Max(0,QualityMonitorPanel.Width-LabelWidth-3*Padding),TextHeight);
  QualityMonitorPanel.Visible := QualityMonitorItem.Checked and not FClosingSession and
    not FInitialPlacementPending and (FVideoWidth > 0);
  if not QualityMonitorPanel.Visible then EndQualityDrag;
  {$IFDEF WINDOWS}
  { A layered child is composed by Windows over both GDI and D3D video.
    No screen readback or video-frame copy is needed for this overlay. }
  QualityMonitorPanel.HandleNeeded;
  if (GetWindowLongPtr(QualityMonitorPanel.Handle,GWL_EXSTYLE) and $80000)=0 then begin
    SetWindowLongPtr(QualityMonitorPanel.Handle,GWL_EXSTYLE,
      GetWindowLongPtr(QualityMonitorPanel.Handle,GWL_EXSTYLE) or $80000);
    if not SetLayeredWindowAttributes(QualityMonitorPanel.Handle,0,195,2) then
      SetWindowLongPtr(QualityMonitorPanel.Handle,GWL_EXSTYLE,
        GetWindowLongPtr(QualityMonitorPanel.Handle,GWL_EXSTYLE) and not $80000);
  end;
  {$ENDIF}
  {$IFDEF DARWIN}
  QualityMonitorPanel.HandleNeeded;
  NSView(QualityMonitorPanel.Handle).setAlphaValue(195/255);
  {$ENDIF}
  if QualityMonitorPanel.Visible then QualityMonitorPanel.BringToFront;
  if Assigned(FOverlay) and FOverlayVisible then FOverlay.BringToFront;
  if Assigned(FCollapseTab) then FCollapseTab.BringToFront;
  QueueInitialPlacement;
end;

procedure TSessionQualityMonitor.EndQualityDrag;
begin
  FQualityDragging:=False;
  if Assigned(QualityMonitorPanel) and (GetCaptureControl=QualityMonitorPanel) then
    SetCaptureControl(nil);
end;

procedure TSessionQualityMonitor.SetPointerPassthrough(Value:Boolean;RemoteCursor:TCursor);
begin
  if Value then begin
    if not FPointerPassthrough then Application.CancelHint;
    EndQualityDrag;
    QualityMonitorPanel.Cursor:=RemoteCursor;
    QualityMonitorNames.Cursor:=RemoteCursor;
    QualityMonitorValues.Cursor:=RemoteCursor;
  end else begin
    QualityMonitorPanel.Cursor:=FPanelCursor;
    QualityMonitorNames.Cursor:=FNamesCursor;
    QualityMonitorValues.Cursor:=FValuesCursor;
  end;
  FPointerPassthrough:=Value;
end;

procedure TSessionQualityMonitor.QualityMonitorMouseDown(Sender:TObject;
  Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
var P:TPoint;
begin
  if FPointerPassthrough or (Button<>mbLeft) or FClosingSession then Exit;
  if Assigned(FReleaseInput) then FReleaseInput;
  P:=QualityMonitorPanel.ScreenToClient(TControl(Sender).ClientToScreen(Types.Point(X,Y)));
  FQualityDragOffset:=P;FQualityDragging:=True;
  SetCaptureControl(QualityMonitorPanel);
end;

procedure TSessionQualityMonitor.QualityMonitorMouseMove(Sender:TObject;
  Shift:TShiftState;X,Y:Integer);
var P:TPoint;DX,DY,DW,DH,RX,RY:Integer;
begin
  if FPointerPassthrough or not FQualityDragging then Exit;
  if not (ssLeft in Shift) or not (GetCaptureControl=QualityMonitorPanel) then begin EndQualityDrag;Exit;end;
  P:=PanelVideo.ScreenToClient(TControl(Sender).ClientToScreen(Types.Point(X,Y)));
  DisplayBounds(DX,DY,DW,DH);
  RX:=Max(0,DW-QualityMonitorPanel.Width);RY:=Max(0,DH-QualityMonitorPanel.Height);
  P.X:=EnsureRange(P.X-FQualityDragOffset.X-DX,0,RX);
  P.Y:=EnsureRange(P.Y-FQualityDragOffset.Y-DY,0,RY);
  FQualityMoved:=True;
  if RX>0 then FQualityPositionX:=P.X/RX;
  if RY>0 then FQualityPositionY:=P.Y/RY;
  PositionQualityMonitor;
end;

procedure TSessionQualityMonitor.QualityMonitorMouseUp(Sender:TObject;
  Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin
  if Button=mbLeft then EndQualityDrag;
end;

function TSessionQualityMonitor.QualityMonitorSampleDue(ANow: QWord): Boolean;
begin
  Result := QualityMonitorItem.Checked and FForm.Visible and not FClosingSession and
    ((not FQualitySampleValid) or (ANow < FQualityTick) or (ANow-FQualityTick >= 1000));
end;

procedure TSessionQualityMonitor.UpdateQualityMonitor(ANow, ABytes, AFrames: QWord; const ACodec, ANetBird, ARendezvous, AProxy: string; const ADecoder:string);
var Seconds, BytesPerSecond, FramesPerSecond: Double; Rates: string; Numbers: TFormatSettings;
begin
  if not QualityMonitorItem.Checked then Exit;
  Numbers := DefaultFormatSettings; Numbers.DecimalSeparator := '.';
  Rates := '--' + LineEnding + '-- Mbps';
  if FQualitySampleValid and (ANow > FQualityTick) and
    (ABytes >= FQualityBytes) and (AFrames >= FQualityFrames) then begin
    Seconds := (ANow-FQualityTick)/1000.0;
    BytesPerSecond := (ABytes-FQualityBytes)/Seconds;
    FramesPerSecond := (AFrames-FQualityFrames)/Seconds;
    Rates := Format('%.1f', [FramesPerSecond], Numbers) + LineEnding + Format('%.2f Mbps', [BytesPerSecond*8/1000000.0], Numbers);
  end;
  FQualitySampleValid := True; FQualityTick := ANow;
  FQualityBytes := ABytes; FQualityFrames := AFrames;
  QualityMonitorValues.Caption := Rates + LineEnding + ACodec + LineEnding + ADecoder + LineEnding + ANetBird + LineEnding + ARendezvous + LineEnding + StringReplace(AProxy,'/',LineEnding,[rfReplaceAll]);
end;

end.
