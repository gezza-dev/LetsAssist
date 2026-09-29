program MacSessionQualityMonitorTests;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
uses cthreads, Classes, Interfaces, CocoaAll, Forms, Controls, ExtCtrls, StdCtrls, Menus,
  SysUtils, Types, Graphics, MacVideoForm, GuiSessionQualityMonitor,
  LetsAssistVideoDecoderIntf, LetsAssistSettingsStore;
procedure Check(Value:Boolean;const Message:string);
begin if not Value then raise Exception.Create(Message);end;
procedure CheckBounds(Viewer:TMacRemoteVideoForm);
var R,B:TRect;W,H,I:Integer;LabelControl:TLabel;
begin
  R:=Viewer.ImageRemoteVideo.DestRect;B:=Viewer.QualityMonitorPanel.BoundsRect;
  Check((B.Left>=R.Left) and (B.Top>=R.Top) and (B.Right<=R.Right) and (B.Bottom<=R.Bottom),
    Format('Monitor bounds (%d,%d,%d,%d) outside image (%d,%d,%d,%d)',[B.Left,B.Top,B.Right,B.Bottom,R.Left,R.Top,R.Right,R.Bottom]));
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
var Viewer:TMacRemoteVideoForm;Frame:TDecodedVideoFrame;I,Scale,OldScale:Integer;
  Normal:TRect;V:string;Shot:TBitmap;PNG:TPortableNetworkGraphic;
begin
  Viewer:=TMacRemoteVideoForm.Create(nil);
  Frame:=Default(TDecodedVideoFrame);
  try
    Viewer.Show;Application.ProcessMessages;
    Viewer.QualityMonitorItem.Checked:=True;
    Check(Viewer.QualityMonitorItem.Enabled,'Original monitor menu enabled');
    Frame.Width:=1920;Frame.Height:=1080;Frame.Stride:=Frame.Width*4;
    SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
    for I:=0 to Frame.Width*Frame.Height-1 do Frame.Pixels[I*4+3]:=255;
    Viewer.DisplayFrame(Frame);Viewer.FormResize(nil);Application.ProcessMessages;
    Check(Viewer.QualityMonitorPanel.Visible,'First frame monitor visible');CheckBounds(Viewer);
    Check(Abs(NSView(Viewer.QualityMonitorPanel.Handle).alphaValue-195/255)<0.001,'Native Cocoa monitor opacity');
    Check(Viewer.QualityMonitorSampleDue(1000),'Initial sample');
    Viewer.UpdateQualityMonitor(1000,100,10,'H.264','Direct','LAN','NO/YES');
    Check(not Viewer.QualityMonitorSampleDue(1999) and Viewer.QualityMonitorSampleDue(2000),'One second cadence');
    Viewer.UpdateQualityMonitor(2000,1000100,34,'H.264','Direct','LAN','NO/YES');
    V:='24.0'+LineEnding+'8.00 Mbps'+LineEnding+'H.264'+LineEnding+'Direct'+LineEnding+'LAN'+LineEnding+'NO'+LineEnding+'YES';
    Check(Viewer.QualityMonitorValues.Caption=V,'FPS/bitrate and telemetry values');
    CheckBounds(Viewer);
    Shot:=Viewer.GetFormImage;PNG:=TPortableNetworkGraphic.Create;
    try PNG.Assign(Shot);PNG.SaveToFile('artifacts/macos-arm64/monitor-height.png');
    finally PNG.Free;Shot.Free;end;
    Viewer.UpdateQualityMonitor(3000,100,2,'HEVC','Relayed','Nostr','YES/NO');
    Check(Pos('--'+LineEnding+'-- Mbps',Viewer.QualityMonitorValues.Caption)=1,'Counter reset must not underflow');
    Viewer.SetControlState(True);
    Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorNames,mbLeft,[ssLeft],5,5);
    Check(not Viewer.Input.Captured,'Dragging monitor must release remote input');
    Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],-2000,8000);
    CheckBounds(Viewer);
    Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],0,0);
    Check(GetCaptureControl<>Viewer.QualityMonitorPanel,'Drag capture released');
    Normal:=Viewer.BoundsRect;
    Viewer.ButtonFullScreenClick(nil);Application.ProcessMessages;CheckBounds(Viewer);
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
    Viewer.ClearVideo;Check(not Viewer.QualityMonitorPanel.Visible,'Clear hides monitor');
    Viewer.QualityMonitorItem.Checked:=False;
    Check(not Viewer.QualityMonitorSampleDue(4000),'Disabled monitor skips sampling');
    WriteLn('PASS original viewer monitor values, reset, drag/input release, portrait, 96/192/288 DPI, fullscreen and menu');
  finally ClearDecodedVideoFrame(Frame);Viewer.Free;end;
end;
begin
  Application.Initialize;NSApp.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApp.finishLaunching;NSApp.activateIgnoringOtherApps(True);
  try
    EnableUnifiedSettings(ParamStr(1));TestPersistence;TestViewer;
  except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
