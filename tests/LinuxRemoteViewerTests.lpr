program LinuxRemoteViewerTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,SysUtils,Classes,Controls,Graphics,Types,Menus,ExtCtrls,
 RemoteSessionForm,LetsAssistVideoDecoderIntf,LetsAssistCursorProtocol,LetsAssistRemoteInputIntf;
type TProbe=class
 Count:Integer;LastMove:TRemoteInputEvent;
 procedure Input(const Event:TRemoteInputEvent);
end;
procedure TProbe.Input(const Event:TRemoteInputEvent);
begin Inc(Count);if Event.Kind=riekPointerMove then LastMove:=Event;end;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
var Viewer:TRemoteSessionForm;Frame:TDecodedVideoFrame;I:Integer;Probe:TProbe;State:TRemoteCursorState;Start:Integer;Item:TMenuItem;Viewport:TScrollBox;
begin
 try
 Application.Initialize;Probe:=TProbe.Create;Viewer:=TRemoteSessionForm.Create(nil);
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
  Viewer.SetControlState(True);
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],
    Viewer.ImageRemoteVideo.DestRect.Left+20,Viewer.ImageRemoteVideo.DestRect.Top+20);
  Check(Viewer.Input.Captured,'Clicking the granted video did not capture input');
  Check(Probe.Count=2,'A granted video click did not emit pointer movement and button press');
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],
    Viewer.ImageRemoteVideo.DestRect.Left+20,Viewer.ImageRemoteVideo.DestRect.Top+20);
  Viewer.Input.PointerMove(123,456);Check(Probe.Count=5,'Granted pointer did not reach the shared sender');
  Viewer.QualityMonitorPanel.Visible:=True;
  Viewer.QualityMonitorPanel.SetBounds(40,50,200,100);
  Sleep(20);Start:=Probe.Count;
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorNames,[],10,10);
  Check(Probe.Count=Start+1,'Session monitor intercepted pointer movement');
  Viewer.QualityMonitorMouseDown(Viewer.QualityMonitorPanel,mbLeft,[],10,10);
  Start:=Probe.Count;
  Viewer.QualityMonitorMouseMove(Viewer.QualityMonitorPanel,[ssLeft],30,30);
  Check(Probe.Count=Start,'Dragging the local monitor injected remote input');
  Viewer.QualityMonitorMouseUp(Viewer.QualityMonitorPanel,mbLeft,[],30,30);
  Frame.Width:=2400;Frame.Height:=1800;Frame.Stride:=Frame.Width*4;
  SetLength(Frame.Pixels,Frame.Stride*Frame.Height);FillChar(Frame.Pixels[0],Length(Frame.Pixels),0);
  Viewer.DisplayFrame(Frame);
  Item:=nil;
  for I:=0 to Viewer.DisplayMenu.Items.Count-1 do
    if Pos('100%',Viewer.DisplayMenu.Items[I].Caption)=1 then Item:=Viewer.DisplayMenu.Items[I];
  Check(Item<>nil,'Actual-size menu missing');Item.Click;Application.ProcessMessages;
  Check((Viewer.ImageRemoteVideo.Width=2400) and (Viewer.ImageRemoteVideo.Height=1800),'Actual-size mode still shrinks text');
  Viewport:=TScrollBox(Viewer.ImageRemoteVideo.Parent);
  Viewport.HorzScrollBar.Position:=500;Viewport.VertScrollBar.Position:=200;Application.ProcessMessages;
  Viewer.ImageRemoteVideoMouseDown(Viewer.ImageRemoteVideo,mbLeft,[],540,240);
  Check(Probe.LastMove.NormalizedX=Word(Int64(540)*65535 div 2399),'Scrolled horizontal pointer coordinates changed');
  Check(Probe.LastMove.NormalizedY=Word(Int64(240)*65535 div 1799),'Scrolled vertical pointer coordinates changed');
  Viewer.ImageRemoteVideoMouseUp(Viewer.ImageRemoteVideo,mbLeft,[],540,240);
  for I:=0 to Viewer.DisplayMenu.Items.Count-1 do
    if Viewer.DisplayMenu.Items[I].Caption='Fit to window' then Viewer.DisplayMenu.Items[I].Click;
  Application.ProcessMessages;
  Check(Viewer.ImageRemoteVideo.Width=Viewport.ClientWidth,'Fit mode did not restore the viewport width');
  Check((Viewport.HorzScrollBar.Position=0) and (Viewport.VertScrollBar.Position=0),'Fit mode retained scrolled coordinates');
  Viewer.FormDeactivate(Viewer);Check(not Viewer.Input.Captured,'Focus loss retained remote input');
  Viewer.SetControlState(False);Viewer.ClearVideo;
  Check(Viewer.ImageRemoteVideo.Picture.Width=0,'Viewer reset retained a frame');
  Check(not Viewer.RemoteCursorOverlayVisible,'Viewer reset retained a cursor');
  WriteLn('PASS original remote-session form: BGRA presentation, geometry, authenticated input gate, focus release, monitor pointer forwarding/local dragging, actual-size scrolling coordinates, cursor and cleanup');
 finally ClearDecodedVideoFrame(Frame);Viewer.Free;Probe.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL viewer: ',E.Message);Halt(1);end;end;
end.
