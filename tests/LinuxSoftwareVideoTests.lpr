program LinuxSoftwareVideoTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Graphics,IntfGraphics,SysUtils,qt5,qtwidgets,RemoteSessionForm,
 LinuxGpuVideoPresenter,LetsAssistNativeFFmpegDecoder,LetsAssistVideoDecoderIntf;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
function GpuObjects(Root:QObjectH):Integer;
var Children:TPtrIntArray;Child:PtrInt;
begin
 Result:=Ord(QObject_inherits(Root,'QOpenGLWidget') or QObject_inherits(Root,'QOpenGLWindow'));
 QObject_children(Root,@Children);
 for Child in Children do Inc(Result,GpuObjects(QObjectH(Child)));
end;
function ValueAt(X,Y,Shift:Integer):Byte;
begin
 if (((X+Shift) mod 7)=1) or ((Y mod 6)=1) then Result:=35 else Result:=225;
end;
var Viewer:TRemoteSessionForm;Presenter:TLinuxGpuVideoPresenter;Frame:TDecodedVideoFrame;
 X,Y,N,Offset_:Integer;Value:Byte;LibraryPath:string;Window:QWindowH;Image:TLazIntfImage;
begin
 try
 Application.Initialize;
 Viewer:=TRemoteSessionForm.Create(nil);Presenter:=nil;
 try
  Viewer.PanelVideo.HandleNeeded;
  LibraryPath:=ExtractFilePath(ParamStr(0))+'libletsassist_video.so';
  { This must be constructible without an OpenGL-capable window system. }
  Presenter:=TLinuxGpuVideoPresenter.Create(LibraryPath,TQtWidget(Viewer.PanelVideo.Handle).Widget);
  Viewer.InitializeGpuVideo(LibraryPath,nil);
  Check(GpuObjects(TQtWidget(Viewer.Handle).Widget)=0,'A presenter created OpenGL objects before a GPU frame existed');
  for N:=0 to 5 do begin
   WriteLn('CPU text update ',N);Flush(Output);
   Frame:=Default(TDecodedVideoFrame);Frame.Width:=640;Frame.Height:=360;Frame.Stride:=2560;
   SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
   for Y:=0 to 359 do for X:=0 to 639 do begin
    Value:=ValueAt(X,Y,N);Offset_:=Y*Frame.Stride+X*4;
    Frame.Pixels[Offset_]:=Value;Frame.Pixels[Offset_+1]:=Value;
    Frame.Pixels[Offset_+2]:=Value;Frame.Pixels[Offset_+3]:=255;
   end;
   OwnNativeDecodedFrame(Frame); { Same CPU lease as the actual FFmpeg decoder. }
   try
    Check(not Presenter.Submit(Frame),'CPU pixels were accepted as a GPU surface');
    Viewer.DisplayFrame(Frame);
   finally ClearDecodedVideoFrame(Frame);end;
   Application.ProcessMessages;
   Check(Viewer.ImageRemoteVideo.Picture.Graphic is TBitmap,'Software frame did not produce a bitmap');
   Image:=Viewer.ImageRemoteVideo.Picture.Bitmap.CreateIntfImage;
   try
    for Y:=0 to 359 do for X:=0 to 639 do
     Check((Image.Colors[X,Y].Red shr 8)=ValueAt(X,Y,N),
       'Software text bitmap retained old pixels or lost its source storage');
   finally Image.Free;end;
   Check(GpuObjects(TQtWidget(Viewer.Handle).Widget)=0,'CPU presentation created an OpenGL child');
   Window:=QWidget_windowHandle(QWidget_window(TQtWidget(Viewer.Handle).Widget));
   Check((Window<>nil) and (QWindow_surfaceType(Window)<>QSurfaceSurfaceTypeOpenGLSurface),
     'CPU presentation used an OpenGL-only window surface');
   if N=2 then Viewer.ButtonFullScreenClick(nil);
   if N=4 then Viewer.ButtonFullScreenClick(nil);
  end;
  Presenter.Reset;Viewer.ClearVideo;
  Check(GpuObjects(TQtWidget(Viewer.Handle).Widget)=0,'Reset left an OpenGL child behind');
  WriteLn('PASS CPU video: deferred GPU creation, dense text updates, frame lease lifetime, no OpenGL children and fullscreen reset');
 finally Presenter.Free;Viewer.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL software video: ',E.ClassName,': ',E.Message);Halt(1);end;end;
end.
