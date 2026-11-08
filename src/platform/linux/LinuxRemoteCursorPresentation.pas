unit LinuxRemoteCursorPresentation;
{$mode objfpc}{$H+}{$packrecords c}
interface
uses Classes,SysUtils,Controls,Graphics,Types,Dynlibs,LetsAssistCursorProtocol;
type
  TLinuxCursorControl=class(TCustomControl)
  private FImage:Pointer;FPixels:TBytes;FImageWidth,FImageHeight:Integer;
    procedure UpdateMask;
  protected procedure Paint;override;procedure Resize;override;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure SetPixels(Pixels:PByte;W,H:Integer);
  end;
  TLinuxRemoteCursorOverlay=class
  private
    FView:TLinuxCursorControl;FImageValid,FGpuVisible:Boolean;
    FLibrary:TLibHandle;
    FGpuCursor:function(Host:Pointer;Pixels:PByte;W,H,X,Y,DW,DH:LongInt):LongInt;cdecl;
    FImageID:QWord;FShape:TRemoteCursorShape;FWidth,FHeight:Word;
  public
    destructor Destroy;override;
    procedure Hide;
    procedure Show(Host:TWinControl;const Dest:TRect;VideoWidth:Integer;const State:TRemoteCursorState);
    function Visible:Boolean;
  end;
implementation
uses Math,qt5,qtwidgets,qtobjects;
type
  PXcursorImage=^TXcursorImage;
  TXcursorImage=record
    Version,Size,Width,Height,XHot,YHot,Delay:Cardinal;
    Pixels:PByte;
  end;
  TLoadCursor=function(Name,Theme:PChar;Size:Integer):PXcursorImage;cdecl;
  TDestroyCursor=procedure(Image:PXcursorImage);cdecl;
constructor TLinuxCursorControl.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);
  ControlStyle:=ControlStyle-[csOpaque];TabStop:=False;
end;
destructor TLinuxCursorControl.Destroy;
begin if FImage<>nil then QImage_Destroy(QImageH(FImage));FPixels:=nil;inherited Destroy;end;
procedure TLinuxCursorControl.Resize;
begin inherited Resize;UpdateMask;end;
procedure TLinuxCursorControl.UpdateMask;
var Region:QRegionH;Y,X,Start:Integer;R:TRect;
begin
 if not HandleAllocated or (FImageWidth<1) or (FImageHeight<1) or (ClientWidth<1) or (ClientHeight<1) then Exit;
 Region:=QRegion_Create();
 try
  for Y:=0 to FImageHeight-1 do begin
   X:=0;
   while X<FImageWidth do begin
    while (X<FImageWidth) and (FPixels[(Y*FImageWidth+X)*4+3]=0) do Inc(X);
    Start:=X;
    while (X<FImageWidth) and (FPixels[(Y*FImageWidth+X)*4+3]<>0) do Inc(X);
    if X>Start then begin
     R:=Rect(Floor(Start*ClientWidth/FImageWidth),Floor(Y*ClientHeight/FImageHeight),
       Ceil(X*ClientWidth/FImageWidth),Ceil((Y+1)*ClientHeight/FImageHeight));
     QRegion_united(Region,Region,PRect(@R));
    end;
   end;
  end;
  QWidget_setMask(TQtWidget(Handle).Widget,Region);
 finally QRegion_Destroy(Region);end;
end;
procedure TLinuxCursorControl.Paint;
var Painter:QPainterH;R:TRect;
begin
 if FImage=nil then Exit;
 Painter:=TQtDeviceContext(Canvas.Handle).Widget;R:=ClientRect;
 QPainter_save(Painter);
 try
  QPainter_setCompositionMode(Painter,QPainterCompositionMode_SourceOver);
  QPainter_setRenderHint(Painter,QPainterSmoothPixmapTransform,True);
  QPainter_drawImage(Painter,PRect(@R),QImageH(FImage));
 finally QPainter_restore(Painter);end;
end;
procedure TLinuxCursorControl.SetPixels(Pixels:PByte;W,H:Integer);
begin
  if (Pixels=nil) or (W<1) or (H<1) or (W>512) or (H>512) then
    raise Exception.Create('Invalid Linux cursor bitmap');
  if FImage<>nil then begin QImage_Destroy(QImageH(FImage));FImage:=nil;end;
  SetLength(FPixels,W*H*4);Move(Pixels^,FPixels[0],Length(FPixels));
  { Wire pixels are straight-alpha BGRA. Keep the alpha plane all the way
    through Qt instead of the opaque LCL bitmap StretchDraw path. }
  FImage:=QImage_Create(@FPixels[0],W,H,W*4,QImageFormat_ARGB32);
  FImageWidth:=W;FImageHeight:=H;HandleNeeded;UpdateMask;
  Invalidate;
end;
destructor TLinuxRemoteCursorOverlay.Destroy;
begin Hide;FView.Free;if FLibrary<>NilHandle then UnloadLibrary(FLibrary);inherited Destroy;end;
procedure TLinuxRemoteCursorOverlay.Hide;
begin
 FGpuVisible:=False;
 if FView<>nil then begin
  if Assigned(FGpuCursor) and Assigned(FView.Parent) then
   FGpuCursor(TQtWidget(FView.Parent.Handle).Widget,nil,0,0,0,0,0,0);
  FView.Hide;
 end;
end;
function TLinuxRemoteCursorOverlay.Visible:Boolean;
begin Result:=FGpuVisible or ((FView<>nil) and FView.Visible);end;
procedure TLinuxRemoteCursorOverlay.Show(Host:TWinControl;const Dest:TRect;VideoWidth:Integer;const State:TRemoteCursorState);
const Names:array[TRemoteCursorShape]of PChar=('left_ptr','xterm','watch','crosshair','center_ptr',
  'top_left_corner','top_right_corner','sb_h_double_arrow','sb_v_double_arrow','fleur','not-allowed','hand2','left_ptr_watch');
var Scale:Double;W,H,X,Y:Integer;Lib:TLibHandle;Load:TLoadCursor;DestroyImage:TDestroyCursor;
  Native:PXcursorImage;Pixels:TBytes;I,C,A:Integer;
begin
  if not State.Visible or (VideoWidth<=0) or (Dest.Width<=0) then begin Hide;Exit;end;
  if FView=nil then begin
    FView:=TLinuxCursorControl.Create(nil);FView.Visible:=False;
  end;
  FView.Parent:=Host;FView.HandleNeeded;
  QWidget_setAutoFillBackground(TQtWidget(FView.Handle).Widget,False);
  QWidget_setAttribute(TQtWidget(FView.Handle).Widget,QtWA_OpaquePaintEvent,False);
  QWidget_setAttribute(TQtWidget(FView.Handle).Widget,QtWA_TransparentForMouseEvents,True);
  QWidget_setAttribute(TQtWidget(FView.Handle).Widget,QtWA_TranslucentBackground,True);
  if not FImageValid or (FImageID<>State.ImageID) or (FShape<>State.Shape) or
     (FWidth<>State.Width) or (FHeight<>State.Height) then begin
  if (State.ImageWidth>0) and (State.ImageHeight>0) and
     (Length(State.ImagePixels)=State.ImageWidth*State.ImageHeight*4) then
    FView.SetPixels(@State.ImagePixels[0],State.ImageWidth,State.ImageHeight)
  else begin
    Lib:=LoadLibrary('libXcursor.so.1');
    if Lib=NilHandle then raise Exception.Create('The Linux cursor theme runtime is unavailable');
    try
      Pointer(Load):=GetProcedureAddress(Lib,'XcursorLibraryLoadImage');
      Pointer(DestroyImage):=GetProcedureAddress(Lib,'XcursorImageDestroy');
      if not Assigned(Load) or not Assigned(DestroyImage) then raise Exception.Create('Invalid Linux cursor theme runtime');
      Native:=Load(Names[State.Shape],nil,Max(1,State.Width));
      if Native=nil then Native:=Load('left_ptr',nil,Max(1,State.Width));
      if Native=nil then raise Exception.Create('Cannot load the Linux cursor theme');
      try
        if (Native^.Width<1) or (Native^.Width>512) or (Native^.Height<1) or (Native^.Height>512) then
          raise Exception.Create('Invalid Linux theme cursor dimensions');
        SetLength(Pixels,Native^.Width*Native^.Height*4);Move(Native^.Pixels^,Pixels[0],Length(Pixels));
        { Xcursor stores premultiplied ARGB; the shared wire and LCL raw image
          use straight-alpha BGRA on this validated little-endian target. }
        for I:=0 to Length(Pixels) div 4-1 do begin
          A:=Pixels[I*4+3];
          if (A>0) and (A<255) then for C:=0 to 2 do Pixels[I*4+C]:=Min(255,(Integer(Pixels[I*4+C])*255+A div 2) div A);
        end;
        FView.SetPixels(@Pixels[0],Native^.Width,Native^.Height);
      finally DestroyImage(Native);end;
    finally UnloadLibrary(Lib);end;
  end;
  FImageValid:=True;FImageID:=State.ImageID;FShape:=State.Shape;FWidth:=State.Width;FHeight:=State.Height;
  end;
  Scale:=Dest.Width/VideoWidth;W:=Max(1,Round(State.Width*Scale));H:=Max(1,Round(State.Height*Scale));
  X:=Dest.Left+Round(State.NormalizedX*(Dest.Width-1)/65535)-Round(State.HotspotX*Scale);
  Y:=Dest.Top+Round(State.NormalizedY*(Dest.Height-1)/65535)-Round(State.HotspotY*Scale);
  if FLibrary=NilHandle then begin
    FLibrary:=LoadLibrary(ExtractFilePath(ParamStr(0))+'libletsassist_video.so');
    if FLibrary<>NilHandle then Pointer(FGpuCursor):=GetProcedureAddress(FLibrary,'la_linux_present_cursor');
  end;
  if Assigned(FGpuCursor) and
     (FGpuCursor(TQtWidget(Host.Handle).Widget,@FView.FPixels[0],FView.FImageWidth,FView.FImageHeight,X,Y,W,H)=1) then
    begin FGpuVisible:=True;FView.Hide;end
  else begin FGpuVisible:=False; FView.SetBounds(X,Y,W,H);FView.BringToFront;FView.Show;end;
end;
end.
