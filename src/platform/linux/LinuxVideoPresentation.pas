unit LinuxVideoPresentation;
{$mode objfpc}{$H+}
interface
uses Graphics,Types,LetsAssistVideoDecoderIntf;
type
 TLinuxDesktopBitmap=class(TBitmap)
 protected
  procedure Draw(DestCanvas:TCanvas;const DestRect:TRect);override;
 end;
procedure LoadLinuxDesktopBitmap(Bitmap:TBitmap;const Frame:TDecodedVideoFrame);
procedure LoadLinuxDesktopPicture(Picture:TPicture;const Frame:TDecodedVideoFrame);
implementation
uses GraphType,IntfGraphics,qt5,qtobjects;
procedure TLinuxDesktopBitmap.Draw(DestCanvas:TCanvas;const DestRect:TRect);
var Painter:QPainterH;Source:TRect;
begin
 if (Width=0) or (Height=0) then Exit;
 Source:=Rect(0,0,Width,Height);
 Painter:=TQtDeviceContext(DestCanvas.Handle).Widget;
 QPainter_save(Painter);
 try
  { Qt5 LCL StretchMaskBlt first scales a bitmap to logical dimensions using
    FastTransformation, then Qt applies the device scale. That discards text
    strokes even at physical 1:1. Let QPainter apply the complete transform
    once, honoring the destination clip and device pixel ratio. }
  QPainter_setRenderHint(Painter,QPainterSmoothPixmapTransform,True);
  QPainter_drawImage(Painter,PRect(@DestRect),TQtImage(Handle).Handle,PRect(@Source),QtAutoColor);
 finally QPainter_restore(Painter);end;
end;
procedure LoadLinuxDesktopBitmap(Bitmap:TBitmap;const Frame:TDecodedVideoFrame);
var Raw:TRawImage;Image:TLazIntfImage;
begin
  ValidateDecodedVideoFrame(Frame);
  if (Length(Frame.Pixels)=0) or (Frame.Stride<>Frame.Width*4) then
    raise EVideoDecoder.Create('Linux bitmap presentation requires packed BGRA pixels');
  Raw.Init;Raw.Description.Init_BPP32_B8G8R8_BIO_TTB(Frame.Width,Frame.Height);
  Raw.Data:=@Frame.Pixels[0];Raw.DataSize:=Length(Frame.Pixels);
  Image:=TLazIntfImage.Create(Raw,False);
  try Bitmap.LoadFromIntfImage(Image);finally Image.Free;end;
end;
procedure LoadLinuxDesktopPicture(Picture:TPicture;const Frame:TDecodedVideoFrame);
var Bitmap:TLinuxDesktopBitmap;
begin
 if Picture.Graphic is TLinuxDesktopBitmap then
  LoadLinuxDesktopBitmap(TBitmap(Picture.Graphic),Frame)
 else begin
  Bitmap:=TLinuxDesktopBitmap.Create;
  try LoadLinuxDesktopBitmap(Bitmap,Frame);Picture.Graphic:=Bitmap;
  finally Bitmap.Free;end;
 end;
end;
end.
