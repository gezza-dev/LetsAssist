unit LinuxVideoPresentation;
{$mode objfpc}{$H+}
interface
uses Graphics,LetsAssistVideoDecoderIntf;
procedure LoadLinuxDesktopBitmap(Bitmap:TBitmap;const Frame:TDecodedVideoFrame);
implementation
uses GraphType,IntfGraphics;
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
end.
