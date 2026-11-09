unit LinuxGpuVideoPresenter;
{$mode objfpc}{$H+}
interface
uses Classes,SysUtils,Graphics,Types,Dynlibs,LetsAssistVideoDecoderIntf,LetsAssistVideoReceiverControl;
type
 TLinuxVideoGeometryGraphic=class(TGraphic)
 private FWidth,FHeight:Integer;
 protected
  procedure Draw(Canvas:TCanvas;const Rect:TRect);override;
  function GetEmpty:Boolean;override;
  function GetWidth:Integer;override;
  function GetHeight:Integer;override;
  function GetTransparent:Boolean;override;
  procedure SetWidth(Value:Integer);override;
  procedure SetHeight(Value:Integer);override;
  procedure SetTransparent(Value:Boolean);override;
 public
  procedure Assign(Source:TPersistent);override;
  procedure LoadFromStream(Stream:TStream);override;
  procedure SaveToStream(Stream:TStream);override;
 end;
 TLinuxGpuVideoPresenter=class
 private
  FLibrary:TLibHandle;FHandle,FHost:Pointer;FLastFrame:TDecodedVideoFrame;FDisabled,FVisible:Boolean;
  FOpen:function(Host:Pointer;out Handle:Pointer):LongInt;cdecl;
  FSubmit:function(Handle,Surface:Pointer):LongInt;cdecl;
  FOverlays:procedure(Handle:Pointer;Rectangles:PLongInt;Count:LongInt);cdecl;
  FTranslucent:procedure(Handle:Pointer;X,Y,W,H,Opacity:LongInt);cdecl;
  FLayout:procedure(Handle:Pointer;X,Y,W,H,Visible:LongInt);cdecl;
  FFailed:function(Handle:Pointer):LongInt;cdecl;
  FDestroy:procedure(Handle:Pointer);cdecl;
  FStats:procedure(Handle:Pointer;out Submitted,Presented,Replaced,Queue:QWord);cdecl;
  procedure ReleaseNativeSurface;
 public
  constructor Create(const LibraryPath:string;Host:Pointer);
  destructor Destroy;override;
  function Submit(const Frame:TDecodedVideoFrame):Boolean;
  function TakeFallback(out Frame:TDecodedVideoFrame):Boolean;
  procedure SetTranslucentOverlay(const Video,Panel:TRect;Visible:Boolean);
  procedure SetOverlays(const Video:TRect;const Rectangles:array of TRect);
  procedure Layout(const Rect:TRect;Visible:Boolean);
  procedure Reset;
  function Feedback:TVideoPresentationFeedback;
 end;
implementation
uses LetsAssistNativeFFmpegDecoder;
procedure TLinuxVideoGeometryGraphic.Draw(Canvas:TCanvas;const Rect:TRect);begin end;
function TLinuxVideoGeometryGraphic.GetEmpty:Boolean;begin Result:=(FWidth=0) or (FHeight=0);end;
function TLinuxVideoGeometryGraphic.GetWidth:Integer;begin Result:=FWidth;end;
function TLinuxVideoGeometryGraphic.GetHeight:Integer;begin Result:=FHeight;end;
function TLinuxVideoGeometryGraphic.GetTransparent:Boolean;begin Result:=True;end;
procedure TLinuxVideoGeometryGraphic.SetWidth(Value:Integer);begin FWidth:=Value;end;
procedure TLinuxVideoGeometryGraphic.SetHeight(Value:Integer);begin FHeight:=Value;end;
procedure TLinuxVideoGeometryGraphic.SetTransparent(Value:Boolean);begin end;
procedure TLinuxVideoGeometryGraphic.Assign(Source:TPersistent);
begin
 if Source is TLinuxVideoGeometryGraphic then begin
  FWidth:=TLinuxVideoGeometryGraphic(Source).Width;FHeight:=TLinuxVideoGeometryGraphic(Source).Height;
 end else inherited Assign(Source);
end;
procedure TLinuxVideoGeometryGraphic.LoadFromStream(Stream:TStream);begin raise EVideoDecoder.Create('Runtime GPU geometry cannot be loaded');end;
procedure TLinuxVideoGeometryGraphic.SaveToStream(Stream:TStream);begin raise EVideoDecoder.Create('Runtime GPU geometry cannot be saved');end;
constructor TLinuxGpuVideoPresenter.Create(const LibraryPath:string;Host:Pointer);
 function Symbol(const Name:string):Pointer;
 begin Result:=GetProcedureAddress(FLibrary,'la_linux_present_'+Name);if Result=nil then raise EVideoDecoder.Create('Missing Linux GPU presenter symbol: '+Name);end;
begin
 inherited Create;
 if GetEnvironmentVariable('LETSASSIST_LINUX_CPU_PRESENTATION')='1' then
   raise EVideoDecoder.Create('CPU presentation requested for diagnosis; hardware decoding unchanged');
 if Host=nil then raise EVideoDecoder.Create('Linux video host is required');
 FHost:=Host;
 FLibrary:=LoadLibrary(LibraryPath);
 if FLibrary=NilHandle then raise EVideoDecoder.Create('Linux GPU presenter unavailable');
 Pointer(FOpen):=Symbol('open');Pointer(FSubmit):=Symbol('submit');Pointer(FLayout):=Symbol('layout');Pointer(FOverlays):=Symbol('overlays');Pointer(FTranslucent):=Symbol('translucent_overlay');
 Pointer(FFailed):=Symbol('failed');Pointer(FDestroy):=Symbol('destroy');Pointer(FStats):=Symbol('stats');
 { A QOpenGLWidget changes composition of the entire window even when its
   video is unused. Keep software-decoded video raster-only; create a native
   presenter only when the first actual GPU surface arrives. }
end;
procedure TLinuxGpuVideoPresenter.ReleaseNativeSurface;
begin
 if FHandle<>nil then begin FDestroy(FHandle);FHandle:=nil;end;
 FVisible:=False;
end;
destructor TLinuxGpuVideoPresenter.Destroy;
begin
 ReleaseNativeSurface;ClearDecodedVideoFrame(FLastFrame);
 if FLibrary<>NilHandle then UnloadLibrary(FLibrary);inherited Destroy;
end;
function TLinuxGpuVideoPresenter.Submit(const Frame:TDecodedVideoFrame):Boolean;
var Surface:Pointer;
begin
 Result:=False;if FDisabled then Exit;
 Surface:=NativeDecodedPixelBuffer(Frame);if Surface=nil then Exit;
 if (FHandle=nil) and (FOpen(FHost,FHandle)<>0) then begin FDisabled:=True;ReleaseNativeSurface;Exit;end;
 if FFailed(FHandle)<>0 then begin FDisabled:=True;ReleaseNativeSurface;Exit;end;
 Result:=FSubmit(FHandle,Surface)=1;
 if Result then begin ClearDecodedVideoFrame(FLastFrame);FLastFrame:=Frame;end;
end;
function TLinuxGpuVideoPresenter.TakeFallback(out Frame:TDecodedVideoFrame):Boolean;
begin
 Frame:=Default(TDecodedVideoFrame);Result:=False;
 if FDisabled or (FHandle=nil) or (FFailed(FHandle)=0) then Exit;
 FDisabled:=True;ReleaseNativeSurface;
 if Assigned(FLastFrame.Surface) then begin Frame:=FLastFrame;FLastFrame:=Default(TDecodedVideoFrame);Result:=True;end;
end;
procedure TLinuxGpuVideoPresenter.SetTranslucentOverlay(const Video,Panel:TRect;Visible:Boolean);
begin
 if FHandle=nil then Exit;
 if Visible then FTranslucent(FHandle,Panel.Left-Video.Left,Panel.Top-Video.Top,Panel.Width,Panel.Height,195)
 else FTranslucent(FHandle,0,0,0,0,195);
end;
procedure TLinuxGpuVideoPresenter.SetOverlays(const Video:TRect;const Rectangles:array of TRect);
var Data:array[0..31]of LongInt;I,N:Integer;
begin
 if FHandle=nil then Exit;N:=Length(Rectangles);if N>8 then N:=8;
 for I:=0 to N-1 do begin
  Data[I*4]:=Rectangles[I].Left-Video.Left;Data[I*4+1]:=Rectangles[I].Top-Video.Top;
  Data[I*4+2]:=Rectangles[I].Width;Data[I*4+3]:=Rectangles[I].Height;
 end;
 FOverlays(FHandle,@Data[0],N);
end;
procedure TLinuxGpuVideoPresenter.Layout(const Rect:TRect;Visible:Boolean);
begin FVisible:=Visible and not FDisabled;if FHandle<>nil then FLayout(FHandle,Rect.Left,Rect.Top,Rect.Width,Rect.Height,Ord(FVisible));end;
procedure TLinuxGpuVideoPresenter.Reset;
begin ReleaseNativeSurface;ClearDecodedVideoFrame(FLastFrame);end;
function TLinuxGpuVideoPresenter.Feedback:TVideoPresentationFeedback;
var Submitted,Presented,Replaced,Queue:QWord;
begin
 Result:=Default(TVideoPresentationFeedback);
 if FDisabled or not FVisible or (FHandle=nil) or (FFailed(FHandle)<>0) then Exit;
 FStats(FHandle,Submitted,Presented,Replaced,Queue);Result.Active:=Submitted>0;Result.FramesPresented:=Presented;Result.FramesReplaced:=Replaced;Result.LastQueueAgeMilliseconds:=Queue;
end;
end.
