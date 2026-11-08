program MacSessionQualityMonitorTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Classes, Interfaces, CocoaAll, Forms, Controls, ExtCtrls, StdCtrls, Menus,
  SysUtils, Types, Graphics, MacVideoForm, GuiSessionQualityMonitor,
  LetsAssistVideoDecoderIntf, LetsAssistRemoteInputIntf, LetsAssistSettingsStore, LetsAssistDisplayModes, Math;
type TMonitorInputProbe=class
 Down,Up:Integer;
 procedure Input(const Event:TRemoteInputEvent);
end;
procedure TMonitorInputProbe.Input(const Event:TRemoteInputEvent);
begin
 if Event.Kind<>riekPointerButton then Exit;
 if Event.Action=riaPress then Inc(Down);
 if Event.Action=riaRelease then Inc(Up);
end;
const WindowWidths:array[0..2] of Integer=(720,1100,1600);
var ExpectedLayout:TDesktopLayout;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
procedure CheckBounds(Viewer:TMacRemoteVideoForm);
var R,B:TRect;W,H,I,Inset:Integer;LabelControl:TLabel;
  View:NSView;Win:NSWindow;NativeScreen:NSScreen;NativeBounds,Work,Frame:NSRect;MenuHeight:Double;
begin
  R:=Viewer.ImageRemoteVideo.DestRect;B:=Viewer.QualityMonitorPanel.BoundsRect;
  Check((B.Left>=R.Left) and (B.Top>=R.Top) and (B.Right<=R.Right) and (B.Bottom<=R.Bottom),
    Format('Monitor bounds (%d,%d,%d,%d) outside image (%d,%d,%d,%d)',[B.Left,B.Top,B.Right,B.Bottom,R.Left,R.Top,R.Right,R.Bottom]));
  Inset:=Viewer.ToolbarPanel.Height;
  if ExpectedLayout.Height>0 then Inset:=Ceil(R.Height*ExpectedLayout.TopInset/ExpectedLayout.Height);
  Check(B.Top>=R.Top+Inset,
    'Monitor overlaps the remote desktop menu band after resize/collapse/drag');
  B.TopLeft:=Viewer.PanelVideo.ClientToScreen(B.TopLeft);
  B.BottomRight:=Viewer.PanelVideo.ClientToScreen(B.BottomRight);
  R:=Viewer.Monitor.WorkareaRect;
  Check((B.Top>=R.Top) and (B.Bottom<=R.Bottom) and (B.Left>=R.Left) and (B.Right<=R.Right),
    Format('Monitor overlaps macOS menu bar or Dock: screen=(%d,%d,%d,%d), work=(%d,%d,%d,%d)',
      [B.Left,B.Top,B.Right,B.Bottom,R.Left,R.Top,R.Right,R.Bottom]));
  { Independent check: LCL ClientToScreen and WorkareaRect can share the same
    erroneous origin after Cocoa replaces a window during a style change. }
  View:=NSView(Viewer.QualityMonitorPanel.Handle);Win:=View.window;NativeScreen:=Win.screen;
  NativeBounds:=Win.convertRectToScreen(View.convertRect_toView(View.bounds,nil));
  Work:=NativeScreen.visibleFrame;Frame:=NativeScreen.frame;
  MenuHeight:=NSStatusBar.systemStatusBar.thickness;
  if MenuHeight<22 then MenuHeight:=22;
  if Work.origin.y+Work.size.height>Frame.origin.y+Frame.size.height-MenuHeight then
    Work.size.height:=Frame.origin.y+Frame.size.height-MenuHeight-Work.origin.y;
  Check((NativeBounds.origin.y>=Work.origin.y-0.5) and
    (NativeBounds.origin.y+NativeBounds.size.height<=Work.origin.y+Work.size.height+0.5),
    Format('Native monitor crosses menu/Dock: top %.1f bottom %.1f; allowed top %.1f bottom %.1f',
      [NativeBounds.origin.y+NativeBounds.size.height,NativeBounds.origin.y,Work.origin.y+Work.size.height,Work.origin.y]));
  for I:=0 to 1 do begin
    if I=0 then LabelControl:=Viewer.QualityMonitorNames else LabelControl:=Viewer.QualityMonitorValues;
    LabelControl.GetPreferredSize(W,H,True);
    Check(LabelControl.Height>=H,Format('%s clips multiline text: height %d, required %d at %d DPI',
      [LabelControl.Name,LabelControl.Height,H,Viewer.PixelsPerInch]));
    Check(LabelControl.Top+H+Viewer.QualityMonitorNames.Top<=Viewer.QualityMonitorPanel.ClientHeight,
      LabelControl.Name+' must keep bottom padding below the last complete line');
  end;
end;
procedure TestPersistence;
var F:TForm;Video,Panel:TPanel;Names,Values:TLabel;Item:TMenuItem;Monitor:TSessionQualityMonitor;Saved:TStringList;
begin
  F:=TForm.Create(nil);
  try
    Video:=TPanel.Create(F);Video.Parent:=F;
    Panel:=TPanel.Create(F);Panel.Parent:=Video;
    Names:=TLabel.Create(F);Names.Parent:=Panel;
    Values:=TLabel.Create(F);Values.Parent:=Panel;
    Item:=TMenuItem.Create(F);
    Monitor:=TSessionQualityMonitor.Create(F,Video,Panel,Names,Values,Item,nil,nil,nil,ParamStr(1));
    try Monitor.QualityMonitorClicked(nil);Check(Item.Checked,'Monitor enabled');finally Monitor.Free;end;
    Check(FileExists(IncludeTrailingPathDelimiter(ParamStr(1))+'settings.json'),'Monitor flag in settings.json');
    Item.Checked:=False;
    Monitor:=TSessionQualityMonitor.Create(F,Video,Panel,Names,Values,Item,nil,nil,nil,ParamStr(1));
    try Check(Item.Checked,'Reload monitor preference');Monitor.QualityMonitorClicked(nil);finally Monitor.Free;end;
    Saved:=TStringList.Create;
    try ReadSettings(IncludeTrailingPathDelimiter(ParamStr(1))+'quality-monitor-v1.txt',Saved);
      Check((Saved.Count=1) and (Saved[0]='0'),'Disabled preference persisted');
    finally Saved.Free;end;
  finally F.Free;end;
  WriteLn('PASS shared monitor preference persistence in isolated settings.json');
end;
procedure TestViewer;
var Probe:TMonitorInputProbe;Viewer:TMacRemoteVideoForm;Frame:TDecodedVideoFrame;I,Scale,OldScale:Integer;
  Normal,R:TRect;V:string;Shot:TBitmap;PNG:TPortableNetworkGraphic;Mode,Width,ExpectedY:Integer;
  procedure CheckDefaultGap;
  begin
    R:=Viewer.ImageRemoteVideo.DestRect;
    ExpectedY:=R.Top+Ceil(R.Height*ExpectedLayout.TopInset/ExpectedLayout.Height)+
      Max(4,Round(12*Viewer.PixelsPerInch/96));
    Check(Viewer.QualityMonitorPanel.Top=ExpectedY,
      Format('Menu-relative default gap changed: y %d expected %d',
        [Viewer.QualityMonitorPanel.Top,ExpectedY]));
    CheckBounds(Viewer);
  end;
begin
  Probe:=TMonitorInputProbe.Create;Viewer:=TMacRemoteVideoForm.Create(nil);
  Viewer.Input.OnInput:=@Probe.Input;
  Frame:=Default(TDecodedVideoFrame);
  try
    Viewer.QualityMonitorItem.Checked:=True;
    Check(Viewer.QualityMonitorItem.Enabled,'Original monitor menu enabled');
    Check((Viewer.ActionsMenu.Items.Count=3) and
      (Viewer.ActionsMenu.Items[1]=Viewer.QualityMonitorItem) and
      (Viewer.ActionsMenu.Items[2]=Viewer.CodecMenu) and
      (Viewer.FindComponent('SendSasItem')=nil),
      'Control actions must omit unimplemented secure attention');
    Frame.Width:=1920;Frame.Height:=1080;Frame.Stride:=Frame.Width*4;
    SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
    for I:=0 to Frame.Width*Frame.Height-1 do Frame.Pixels[I*4+3]:=255;
    Viewer.DisplayFrame(Frame);
    Check(Viewer.Visible,'First frame opens viewer');
    Check(not Viewer.QualityMonitorPanel.Visible,'Initial monitor stays hidden until queued layout settles');
    Viewer.SetBounds(80,100,1100,650);Viewer.FormResize(nil);
    Check(not Viewer.QualityMonitorPanel.Visible,'Startup resize must not expose provisional coordinates');
    Application.ProcessMessages;
    Check(Viewer.QualityMonitorPanel.Visible,'First frame monitor visible');CheckBounds(Viewer);
    R:=Viewer.QualityMonitorPanel.BoundsRect;Application.ProcessMessages;
    Check(EqualRect(R,Viewer.QualityMonitorPanel.BoundsRect),'First revealed monitor must stay at settled coordinates');
    Check(Abs(NSView(Viewer.QualityMonitorPanel.Handle).alphaValue-195/255)<0.001,'Native Cocoa monitor opacity');
    Check(Viewer.QualityMonitorSampleDue(1000),'Initial sample');
    Viewer.UpdateQualityMonitor(1000,100,10,'H.264 hw','Direct','LAN','NO/YES','H.264 sw');
    Check(not Viewer.QualityMonitorSampleDue(1999) and Viewer.QualityMonitorSampleDue(2000),'One second cadence');
    Viewer.UpdateQualityMonitor(2000,1000100,34,'H.264 hw','Direct','LAN','NO/YES','H.264 sw');
    V:='24.0'+LineEnding+'8.00 Mbps'+LineEnding+'H.264 hw'+LineEnding+'H.264 sw'+LineEnding+'Direct'+LineEnding+'LAN'+LineEnding+'NO'+LineEnding+'YES';
    Check(Viewer.QualityMonitorValues.Caption=V,'FPS/bitrate and telemetry values');
    CheckBounds(Viewer);
    Application.ProcessMessages;
    Shot:=Viewer.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
    try PNG.Assign(Shot);PNG.SaveToFile('artifacts/macos-arm64/monitor-height.png');
    finally PNG.Free;Shot.Free;end;
    Viewer.UpdateQualityMonitor(3000,100,2,'HEVC','Relayed','Nostr','YES/NO');
    Check(Pos('--'+LineEnding+'-- Mbps',Viewer.QualityMonitorValues.Caption)=1,'Counter reset must not underflow');
    { Remote menu height is logical desktop geometry, independent of Retina
      backing size, encoder downscaling and local toolbar/font metrics. }
    for Mode:=0 to 1 do begin
      if Mode=0 then begin ExpectedLayout.Height:=800;ExpectedLayout.TopInset:=24;end
      else begin ExpectedLayout.Height:=1440;ExpectedLayout.TopInset:=33;end;
      Viewer.SetRemoteDesktopLayout(ExpectedLayout);
      for Width in WindowWidths do begin
        Viewer.SetBounds(80,100,Width,650);Viewer.FormResize(nil);Application.ProcessMessages;
        CheckDefaultGap;
      end;
      Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;CheckDefaultGap;
      Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;CheckDefaultGap;
    end;
    WriteLn('PASS constant menu-relative gap at three window sizes/fullscreen and two remote logical/Retina layouts');
    Viewer.SetControlState(True);
    Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[],5,5);
    Check(Probe.Down=0,'Monitor sent press before click/drag classification');
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorNames,mbLeft,[],5,5);
    Check((Probe.Down=1) and (Probe.Up=1),'Single click under monitor was lost');
    Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssDouble],5,5);
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorNames,mbLeft,[],5,5);
    Check((Probe.Down=2) and (Probe.Up=2),'Double-click second pair under monitor was lost');
    Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssLeft],5,5);
    Check(not Viewer.Input.Captured,'Dragging monitor must release remote input');
    Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],-2000,8000);
    CheckBounds(Viewer);
    Check(Probe.Down=2,'Dragging monitor leaked a remote click');
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],0,0);
    Check(GetCaptureControl<>Viewer.QualityMonitorPanel,'Drag capture released');
    Normal:=Viewer.BoundsRect;
    Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;CheckBounds(Viewer);
    { Exercise the upper edge, not only a monitor previously dragged to the
      bottom: that position concealed the original fullscreen regression. }
    Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[ssLeft],5,5);
    Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],8000,-8000);
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],0,0);
    CheckBounds(Viewer);
    if Viewer.ToolbarPanel.Visible then Viewer.CollapseButtonClick(nil);
    Application.ProcessMessages;CheckBounds(Viewer);
    Viewer.CollapseButtonClick(nil);Application.ProcessMessages;CheckBounds(Viewer);
    Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;
    Check(EqualRect(Viewer.BoundsRect,Normal),'Monitor must not affect fullscreen restore');CheckBounds(Viewer);
    Frame.Width:=1080;Frame.Height:=1920;Frame.Stride:=Frame.Width*4;
    Viewer.DisplayFrame(Frame);Application.ProcessMessages;CheckBounds(Viewer);
    OldScale:=1;
    for Scale:=2 to 3 do begin
      Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,96*OldScale,96*Scale,Viewer.Width,Viewer.Width*Scale div OldScale);
      Viewer.FormResize(nil);Application.ProcessMessages;CheckBounds(Viewer);OldScale:=Scale;
    end;
    Viewer.AutoAdjustLayout(lapAutoAdjustForDPI,288,96,Viewer.Width,Viewer.Width div 3);
    Viewer.FormResize(nil);Application.ProcessMessages;CheckBounds(Viewer);
    Viewer.SetVideoQualitySelection(2);
    Check(Viewer.DataSaverItem.Checked and not Viewer.QualityItem.Checked and not Viewer.BalancedItem.Checked,'Menu profile selection');
    Viewer.ClearVideo;ExpectedLayout:=Default(TDesktopLayout);Check(not Viewer.QualityMonitorPanel.Visible,'Clear hides monitor');
    Viewer.Hide;
    Viewer.DisplayFrame(Frame);
    Check(not Viewer.QualityMonitorPanel.Visible,'Reused session also starts with hidden monitor');
    Application.ProcessMessages;
    Check(Viewer.QualityMonitorPanel.Visible,'Reused session reveals monitor after layout');CheckBounds(Viewer);
    Viewer.ClearVideo;
    Viewer.DisplayFrame(Frame);
    Check(not Viewer.QualityMonitorPanel.Visible,'Visible viewer reset must still defer monitor placement');
    Application.ProcessMessages;
    Check(Viewer.QualityMonitorPanel.Visible,'Visible viewer reset must finalize monitor placement');CheckBounds(Viewer);
    Viewer.ClearVideo;Viewer.Hide;
    Viewer.QualityMonitorItem.Checked:=False;
    Viewer.DisplayFrame(Frame);Application.ProcessMessages;
    Check(not Viewer.QualityMonitorPanel.Visible,'Disabled menu preference must not reveal monitor');
    Check(not Viewer.QualityMonitorSampleDue(4000),'Disabled monitor skips sampling');
    Viewer.ClearVideo;Viewer.Hide;Viewer.QualityMonitorItem.Checked:=True;
    Viewer.DisplayFrame(Frame);Viewer.ClearVideo;
    Application.ProcessMessages;
    Check(not Viewer.QualityMonitorPanel.Visible,'Closing before deferred reveal must keep monitor hidden');
    WriteLn('PASS deferred initial reveal, resize before reveal, reused session, disabled preference and close before reveal');
    WriteLn('PASS original viewer monitor values, reset, drag/input release, portrait, 96/192/288 DPI, fullscreen and menu');
  finally ClearDecodedVideoFrame(Frame);Viewer.Free;Probe.Free;end;
end;
begin
  Application.Initialize;NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.finishLaunching;NSApp.activateIgnoringOtherApps(True);
  try
    EnableUnifiedSettings(ParamStr(1));TestPersistence;TestViewer;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
