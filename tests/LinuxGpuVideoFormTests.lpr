program LinuxGpuVideoFormTests;
{$mode objfpc}{$H+}
uses cthreads,LinuxQtGlStartup,Interfaces,Forms,Classes,Menus,ExtCtrls,SysUtils,Dynlibs,Graphics,Types,qt5,qtwidgets,RemoteSessionForm,
 LetsAssistVideoDecoderIntf,LetsAssistVideoEncoderIntf,LetsAssistNativeFFmpegDecoder,
 LetsAssistLatestVideoFrame,LinuxGpuVideoPresenter;
type
 TFixtureMainForm=class(TForm)
 public constructor Create(AOwner:TComponent);override;
 end;
 TPaintCount=function(Host:Pointer):QWord;cdecl;
 TOpen=function(Codec:Cardinal;Device:Pointer;W,H,FN,FD,Rate:Cardinal;out Handle:Pointer;Error:PChar;Capacity:Cardinal):LongInt;cdecl;
 TSend=function(Handle:Pointer;Data:PByte;Bytes:QWord;Stride:Cardinal;Pts:Int64;Key:Cardinal):LongInt;cdecl;
 TReceive=function(Handle:Pointer;out Data:PByte;out Bytes:Cardinal;out Pts:Int64;out Key:Cardinal):LongInt;cdecl;
 TDrain=function(Handle:Pointer):LongInt;cdecl;
 TClose=procedure(Handle:Pointer);cdecl;
constructor TFixtureMainForm.Create(AOwner:TComponent);
begin inherited CreateNew(AOwner);end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure CheckVisibleFrame(Viewer:TRemoteSessionForm;const Phase:string);
type TNativeSnapshot=function(Host,Image:Pointer):LongInt;cdecl;
var Pix:QPixmapH;Image:QImageH;R:TRect;Color:QRgb;Lib:TLibHandle;Snapshot:TNativeSnapshot;Native:Boolean;
begin
 Pix:=QPixmap_Create();Image:=QImage_Create();
 try
  Native:=False;Lib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
  try
   Pointer(Snapshot):=GetProcedureAddress(Lib,'la_linux_present_native_snapshot');
   if Assigned(Snapshot) then Native:=Snapshot(TQtWidget(Viewer.PanelVideo.Handle).Widget,Image)=1;
  finally if Lib<>NilHandle then UnloadLibrary(Lib);end;
  QWidget_rect(TQtWidget(Viewer.PanelVideo.Handle).Widget,@R);
  if not Native then begin QWidget_grab(TQtWidget(Viewer.PanelVideo.Handle).Widget,Pix,@R);QPixmap_toImage(Pix,Image);end;
  Color:=QImage_pixel(Image,QImage_width(Image) div 2,QImage_height(Image) div 2);
  WriteLn(Phase,' synthetic pixel RGB=',(Color shr 16) and 255,',',(Color shr 8) and 255,',',Color and 255);
  Check((Abs(Integer((Color shr 16) and 255)-200)<12) and
    (Abs(Integer((Color shr 8) and 255)-80)<12),Phase+': visible synthetic video is missing');
 finally QImage_Destroy(Image);QPixmap_Destroy(Pix);end;
end;
procedure CheckPopupRecreation(Viewer:TRemoteSessionForm);
type TClosePopup=procedure(Delay:LongInt);cdecl;
var I:Integer;Style:WideString;P:TPoint;Lib:TLibHandle;ClosePopup:TClosePopup;
begin
 Lib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
 try
 Pointer(ClosePopup):=GetProcedureAddress(Lib,'la_linux_test_close_popup_after');
 Check(Assigned(ClosePopup),'Native test popup timer unavailable');
 for I:=1 to 2 do begin
  P:=Viewer.PanelVideo.ClientToScreen(Point(100,100));
  WriteLn('Popup recreation trial ',I);Flush(Output);
  ClosePopup(200);Viewer.ActionsMenu.PopUp(P.X,P.Y);Application.ProcessMessages;
  QWidget_styleSheet(TQtMenu(Viewer.ActionsMenu.Handle).Widget,@Style);
  Viewer.ActionsMenu.Close;Application.ProcessMessages;
  Check(Pos('195',string(Style))>0,'Recreated action popup lost its translucent style');
 end;
 WriteLn('PASS recreated Qt popup styles');
 finally UnloadLibrary(Lib);end;
end;
procedure CheckContinuousFrames(Viewer:TRemoteSessionForm;const Frame:TDecodedVideoFrame);
var I:Integer;UntilTick,Before:QWord;
begin
 Before:=Viewer.GpuFeedback.FramesPresented;
 for I:=1 to 60 do begin
  Viewer.DisplayFrame(Frame);UntilTick:=GetTickCount64+35;
  repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(2);until GetTickCount64>=UntilTick;
 end;
 WriteLn('Continuous frames presented=',Viewer.GpuFeedback.FramesPresented-Before);
 Check(Viewer.GpuFeedback.Active and (Viewer.GpuFeedback.FramesPresented>=Before+50),
   'Continuous GPU presentation stalled without framebuffer readback');
end;
procedure CheckNativeOverlays(Viewer:TRemoteSessionForm);
type TSnapshot=function(Host,Image:Pointer):LongInt;cdecl;
 TProperties=function(Host:Pointer):LongInt;cdecl;
var Lib:TLibHandle;Snapshot:TSnapshot;Properties:TProperties;Image:QImageH;
 R,Video,Bounds:TRect;Color:QRgb;WasVisible,MonitorVisible:Boolean;MonitorBounds:TRect;X,Y:Integer;UntilTick:QWord;Pix:QPixmapH;Raster:QImageH;
begin
 Lib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
 Image:=QImage_Create();WasVisible:=Viewer.ToolbarPanel.Visible;
 MonitorVisible:=Viewer.QualityMonitorPanel.Visible;MonitorBounds:=Viewer.QualityMonitorPanel.BoundsRect;
 try
  Pointer(Snapshot):=GetProcedureAddress(Lib,'la_linux_present_native_snapshot');
  Pointer(Properties):=GetProcedureAddress(Lib,'la_linux_present_native_properties');
  if not Assigned(Properties) or (Properties(TQtWidget(Viewer.PanelVideo.Handle).Widget)=0) then Exit;
  Check(Properties(TQtWidget(Viewer.PanelVideo.Handle).Widget)=7,
    'Native GL did not retain a raster parent and transparent input region');
  Viewer.ToolbarPanel.Visible:=True;Viewer.FormResize(nil);
  UntilTick:=GetTickCount64+150;
  repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>=UntilTick;
  Check(Snapshot(TQtWidget(Viewer.PanelVideo.Handle).Widget,Image)=1,'Native GL snapshot unavailable');
  Video:=Viewer.ImageRemoteVideo.DestRect;
  OffsetRect(Video,Viewer.ImageRemoteVideo.Left,Viewer.ImageRemoteVideo.Top);
  if IntersectRect(R,Viewer.ToolbarPanel.BoundsRect,Video) then begin
   X:=Round(((R.Left+R.Right) div 2-Video.Left)*QImage_width(Image)/Video.Width);
   Y:=Round(((R.Top+R.Bottom) div 2-Video.Top)*QImage_height(Image)/Video.Height);
   Color:=QImage_pixel(Image,X,Y);
   WriteLn('Overlay check video=',Video.Left,',',Video.Top,' ',Video.Width,'x',Video.Height,
     ' overlap=',R.Left,',',R.Top,' ',R.Width,'x',R.Height,' pixel=',X,',',Y,' alpha=',Color shr 24);
   Check((Color shr 24)=0,'Native video covers the toolbar instead of leaving a transparent hole');
   Pix:=QPixmap_Create();Raster:=QImage_Create();
   try
    QWidget_rect(TQtWidget(Viewer.PanelVideo.Handle).Widget,@Bounds);
    QWidget_grab(TQtWidget(Viewer.PanelVideo.Handle).Widget,Pix,@Bounds);QPixmap_toImage(Pix,Raster);
    X:=Round((R.Left+1)*QImage_width(Raster)/Viewer.PanelVideo.ClientWidth);
    Y:=Round((R.Bottom-2)*QImage_height(Raster)/Viewer.PanelVideo.ClientHeight);
    Color:=QImage_pixel(Raster,X,Y);
    Check((Color and $FFFFFF)<>0,'Raster toolbar underneath the native video is missing');
   finally QImage_Destroy(Raster);QPixmap_Destroy(Pix);end;
  end;
  Viewer.QualityMonitorPanel.Visible:=True;
  Viewer.QualityMonitorPanel.SetBounds(Video.Left+Video.Width div 3,Video.Top+Video.Height div 2,180,100);
  Viewer.RefreshGpuVideo;
  UntilTick:=GetTickCount64+150;
  repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>=UntilTick;
  Check(Snapshot(TQtWidget(Viewer.PanelVideo.Handle).Widget,Image)=1,'Monitor alpha snapshot unavailable');
  X:=Round((Viewer.QualityMonitorPanel.Left-Video.Left+90)*QImage_width(Image)/Video.Width);
  Y:=Round((Viewer.QualityMonitorPanel.Top-Video.Top+50)*QImage_height(Image)/Video.Height);
  Color:=QImage_pixel(Image,X,Y);
  WriteLn('Native monitor video alpha=',Color shr 24,' red=',(Color shr 16) and 255);
  Check(Abs(Integer(Color shr 24)-60)<=2,'Monitor transparency does not match Cocoa opacity 195/255');
  Check(Abs(Integer((Color shr 16) and 255)-47)<=4,'Monitor video is not premultiplied correctly');
 finally
  Viewer.QualityMonitorPanel.SetBounds(MonitorBounds.Left,MonitorBounds.Top,MonitorBounds.Width,MonitorBounds.Height);
  Viewer.QualityMonitorPanel.Visible:=MonitorVisible;
  Viewer.ToolbarPanel.Visible:=WasVisible;Viewer.FormResize(nil);
  QImage_Destroy(Image);if Lib<>NilHandle then UnloadLibrary(Lib);
 end;
end;
var LibraryPath:string;Lib:TLibHandle;Open:TOpen;Send:TSend;Receive:TReceive;Drain:TDrain;Close:TClose;
 Handle:Pointer;Error:array[0..511]of Char;Pixels:TBytes;I:Integer;Data:PByte;Size,Key:Cardinal;Pts:Int64;
 Decoder:IVideoDecoder;Configuration:TVideoEncoderConfiguration;Packet:TEncodedVideoPacket;
 Latest:TLatestDecodedVideoFrame;Sink:IDecodedVideoFrameSink;Frame:TDecodedVideoFrame;Generation:QWord;Viewer:TRemoteSessionForm;OwnerHost:TFixtureMainForm;Deadline:QWord;R:TRect;NativePanel:QWidgetH;PaintCount:TPaintCount;
begin
 try
 Application.Initialize;LibraryPath:=ExtractFilePath(ParamStr(0))+'libletsassist_video.so';Lib:=LoadLibrary(LibraryPath);
 Check(Lib<>NilHandle,'Video library unavailable');
 Pointer(PaintCount):=GetProcedureAddress(Lib,'la_linux_present_paint_count');
 Pointer(Open):=GetProcedureAddress(Lib,'la_ffmpeg_open_codec');Pointer(Send):=GetProcedureAddress(Lib,'la_ffmpeg_send');
 Pointer(Receive):=GetProcedureAddress(Lib,'la_ffmpeg_receive');Pointer(Drain):=GetProcedureAddress(Lib,'la_ffmpeg_drain');Pointer(Close):=GetProcedureAddress(Lib,'la_ffmpeg_close');
 Check(Open(0,nil,640,360,30,1,2000000,Handle,@Error[0],SizeOf(Error))=0,'VAAPI encoder open failed');
 try
  SetLength(Pixels,640*360*4);for I:=0 to 640*360-1 do begin Pixels[I*4]:=20;Pixels[I*4+1]:=80;Pixels[I*4+2]:=200;Pixels[I*4+3]:=255;end;
  Check(Send(Handle,@Pixels[0],Length(Pixels),640*4,0,1)=0,'Encode failed');Check(Drain(Handle)=0,'Drain failed');
  Check(Receive(Handle,Data,Size,Pts,Key)=0,'No encoded fixture');
  Packet:=Default(TEncodedVideoPacket);Packet.Codec:=vcH264;Packet.TimestampMilliseconds:=Pts;Packet.Flags:=[vpfKeyFrame];
  SetLength(Packet.Data,Size);Move(Data^,Packet.Data[0],Size);
 finally Close(Handle);end;
 Latest:=TLatestDecodedVideoFrame.Create;Sink:=Latest;Decoder:=TNativeFFmpegDecoder.Create(LibraryPath,True);
 Configuration:=Default(TVideoEncoderConfiguration);Configuration.Codec:=vcH264;Configuration.Width:=640;Configuration.Height:=360;Configuration.FramesPerSecondNumerator:=30;Configuration.FramesPerSecondDenominator:=1;Configuration.TargetBitrateBitsPerSecond:=2000000;Decoder.Configure(Configuration);
 Decoder.DecodePacket(Packet,Sink);Check(Latest.TryTakeLatest(Frame,Generation),'No decoded fixture');Decoder:=nil;
 Check(Assigned(Frame.Surface) and (Length(Frame.Pixels)=0),'Decoder materialized hardware pixels eagerly');
 Application.CreateForm(TFixtureMainForm,OwnerHost);OwnerHost.Show;Application.ProcessMessages;
 { Keep the fixture main form independent: GNOME can minimize transient
   children with a synthetic owner, obscuring presentation tests. }
 Viewer:=TRemoteSessionForm.Create(nil);
 try
  Viewer.InitializeGpuVideo(LibraryPath,Sink);Viewer.DisplayFrame(Frame);
  Deadline:=GetTickCount64+1500;
  repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>Deadline;
  if ParamStr(1)='--expect-fallback' then begin
   Check(Viewer.ImageRemoteVideo.Picture.Graphic is TBitmap,'Failed GPU view did not materialize a bitmap');
   Check(not Viewer.GpuFeedback.Active,'Failed GPU presenter still reported active');
   Check(Abs(Integer(ColorToRGB(Viewer.ImageRemoteVideo.Picture.Bitmap.Canvas.Pixels[20,20]) and 255)-200)<8,'Fallback bitmap color changed');
  end else begin
   Check(Viewer.ImageRemoteVideo.Picture.Graphic is TLinuxVideoGeometryGraphic,'GPU view fell back to bitmap');
   CheckContinuousFrames(Viewer,Frame);
   CheckVisibleFrame(Viewer,'Initial window');
   CheckPopupRecreation(Viewer);
   Check(Viewer.GpuFeedback.Active and (Viewer.GpuFeedback.FramesPresented>=1),'GPU did not present the synthetic frame');CheckNativeOverlays(Viewer);
  end;
  begin
   NativePanel:=TQtWidget(Viewer.PanelVideo.Handle).Widget;
   for I:=1 to 2 do begin
    Viewer.ButtonFullScreenClick(nil);
    Deadline:=GetTickCount64+800;
    repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>=Deadline;
    Check(TQtWidget(Viewer.PanelVideo.Handle).Widget=NativePanel,'Fullscreen recreated the native GPU parent');
    Check(Viewer.GpuFeedback.Active=(ParamStr(1)<>'--expect-fallback'),'Fullscreen presentation backend changed unexpectedly');

    if ParamStr(1)<>'--expect-fallback' then CheckContinuousFrames(Viewer,Frame);
    CheckVisibleFrame(Viewer,'Fullscreen');CheckNativeOverlays(Viewer);
    Viewer.ButtonFullScreenClick(nil);
    Deadline:=GetTickCount64+800;
    repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>=Deadline;
    Check(TQtWidget(Viewer.PanelVideo.Handle).Widget=NativePanel,'Windowed restore recreated the native GPU parent');
    Check(Viewer.GpuFeedback.Active=(ParamStr(1)<>'--expect-fallback'),'Windowed presentation backend changed unexpectedly');
    if ParamStr(1)<>'--expect-fallback' then Check(PaintCount(NativePanel)>0,'Restored GPU renderer did not repaint');
    CheckVisibleFrame(Viewer,'Windowed restore');
   end;
  end;
  Viewer.SetBounds(Viewer.Left,Viewer.Top,640,420);Viewer.FormResize(nil);Application.ProcessMessages;
  R:=Viewer.ImageRemoteVideo.DestRect;
  Check((Viewer.ImageRemoteVideo.Parent=Viewer.PanelVideo) and
    (Viewer.ImageRemoteVideo.Width=Viewer.PanelVideo.ClientWidth) and
    (Viewer.ImageRemoteVideo.Height=Viewer.PanelVideo.ClientHeight),
    'Video uses geometry outside the visible panel after resize');
  Check((R.Left>=0) and (R.Top>=0) and (R.Right<=Viewer.PanelVideo.ClientWidth) and
    (R.Bottom<=Viewer.PanelVideo.ClientHeight),'Proportional video extends past the panel');
  Viewer.SetControlState(False);Viewer.FormResize(nil);Viewer.ClearVideo;
  Check(Viewer.ImageRemoteVideo.Picture.Width=0,'GPU clear retained geometry');
  Viewer.Hide;
  QWidget_setWindowState(TQtWidget(Viewer.Handle).Widget,QtWindowFullScreen);
  Viewer.ClearVideo;
  Check(not Viewer.Visible,'Session reset unexpectedly showed hidden viewer');
  Viewer.DisplayFrame(Frame);
  Deadline:=GetTickCount64+500;
  repeat Application.ProcessMessages;Viewer.RefreshGpuVideo;Sleep(10);until GetTickCount64>=Deadline;
  Check((Viewer.WindowState<>wsFullScreen) and
    ((QWidget_windowState(TQtWidget(Viewer.Handle).Widget) and QtWindowFullScreen)=0),
    'New session retained a stale native fullscreen state');
  CheckVisibleFrame(Viewer,'New windowed session');
  Viewer.ClearVideo;
 finally Viewer.Free;OwnerHost.Free;ClearDecodedVideoFrame(Frame);Sink:=nil;UnloadLibrary(Lib);end;
 WriteLn('PASS real Qt/LCL viewer: hardware surface, presentation colors, fullscreen/windowed cycles, stale-state reset, new session and cleanup');
 except on E:Exception do begin WriteLn(StdErr,'FAIL Linux GPU form: ',E.Message);Halt(1);end;end;
end.
