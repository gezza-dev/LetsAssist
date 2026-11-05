unit LinuxRemoteCursorPresentation;
{$mode objfpc}{$H+}{$packrecords c}
interface
uses Classes,Controls,Graphics,Types,LetsAssistCursorProtocol;
type
  TLinuxCursorControl=class(TCustomControl)
  private FBitmap:TBitmap;
  protected procedure Paint;override;
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
    procedure SetPixels(Pixels:PByte;W,H:Integer);
  end;
  TLinuxRemoteCursorOverlay=class
  private
    FView:TLinuxCursorControl;FImageValid:Boolean;
    FImageID:QWord;FShape:TRemoteCursorShape;FWidth,FHeight:Word;
  public
    destructor Destroy;override;
    procedure Hide;
    procedure Show(Host:TWinControl;const Dest:TRect;VideoWidth:Integer;const State:TRemoteCursorState);
    function Visible:Boolean;
  end;
implementation
uses Math,SysUtils,Dynlibs,GraphType,IntfGraphics,qt5,qtwidgets;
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
  inherited Create(AOwner);FBitmap:=TBitmap.Create;
  ControlStyle:=ControlStyle-[csOpaque];TabStop:=False;
end;
destructor TLinuxCursorControl.Destroy;
begin FBitmap.Free;inherited Destroy;end;
procedure TLinuxCursorControl.Paint;
begin Canvas.StretchDraw(ClientRect,FBitmap);end;
procedure TLinuxCursorControl.SetPixels(Pixels:PByte;W,H:Integer);
var Raw:TRawImage;Image:TLazIntfImage;
begin
  if (Pixels=nil) or (W<1) or (H<1) or (W>512) or (H>512) then
    raise Exception.Create('Invalid Linux cursor bitmap');
  Raw.Init;Raw.Description.Init_BPP32_B8G8R8A8_BIO_TTB(W,H);Raw.Data:=Pixels;Raw.DataSize:=W*H*4;
  Image:=TLazIntfImage.Create(Raw,False);
  try FBitmap.LoadFromIntfImage(Image);finally Image.Free;end;
  Invalidate;
end;
destructor TLinuxRemoteCursorOverlay.Destroy;
begin FView.Free;inherited Destroy;end;
procedure TLinuxRemoteCursorOverlay.Hide;
begin if FView<>nil then FView.Hide;end;
function TLinuxRemoteCursorOverlay.Visible:Boolean;
begin Result:=(FView<>nil) and FView.Visible;end;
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
  FView.SetBounds(X,Y,W,H);FView.BringToFront;FView.Show;
end;
end.
