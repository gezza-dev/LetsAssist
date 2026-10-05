unit MacVideoPresentation;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Graphics, LetsAssistVideoDecoderIntf;
procedure TagMacDesktopBitmap(Bitmap:TBitmap);

procedure LoadMacDesktopBitmap(Bitmap:TBitmap;const Frame:TDecodedVideoFrame);

implementation
uses SysUtils,CocoaAll,CocoaGDIObjects,LCLType;

{$linkframework Accelerate}
type
  TVImageBuffer=record
    Data:Pointer;
    Height,Width,RowBytes:SizeUInt;
  end;
  PVImageBuffer=^TVImageBuffer;
  TMacDesktopBitmap=class(TCocoaBitmap)
  private
    FStorage:Pointer;
  public
    constructor Create(const Frame:TDecodedVideoFrame);
    destructor Destroy;override;
  end;
function vImagePermuteChannels_ARGB8888(Source,Dest:PVImageBuffer;
  Map:PByte;Flags:Cardinal):PtrInt;cdecl;external;
constructor TMacDesktopBitmap.Create(const Frame:TDecodedVideoFrame);
const Map:array[0..3] of Byte=(2,1,0,3);
var Source,Dest:TVImageBuffer;
begin
  { Decoded SDR desktops are opaque BGRA. Cocoa needs RGBA; Accelerate performs
    this byte permutation without LCL's scalar loop. The native bitmap borrows
    owned storage, which stays alive until after its NSImageRep is destroyed. }
  GetMem(FStorage,Length(Frame.Pixels));
  Source.Data:=@Frame.Pixels[0];Source.Width:=Frame.Width;
  Source.Height:=Frame.Height;Source.RowBytes:=Frame.Stride;
  Dest:=Source;Dest.Data:=FStorage;
  if vImagePermuteChannels_ARGB8888(@Source,@Dest,@Map[0],0)<>0 then
    raise EVideoDecoder.Create('Cocoa desktop channel conversion failed');
  inherited Create(Frame.Width,Frame.Height,32,32,cbaDWord,cbtRGBA,FStorage,False);
end;
destructor TMacDesktopBitmap.Destroy;
begin
  inherited Destroy;
  FreeMem(FStorage);
end;
procedure LoadMacDesktopBitmap(Bitmap:TBitmap;const Frame:TDecodedVideoFrame);
var Native:TMacDesktopBitmap;
begin
  ValidateDecodedVideoFrame(Frame);
  if (Length(Frame.Pixels)=0) or (Frame.Stride<>Frame.Width*4) then
    raise EVideoDecoder.Create('Display requires packed BGRA pixels');
  Native:=TMacDesktopBitmap.Create(Frame);
  Bitmap.Handle:=HBitmap(Native); { TBitmap owns the Cocoa object from here. }
  TagMacDesktopBitmap(Bitmap);
end;

procedure TagMacDesktopBitmap(Bitmap:TBitmap);
var Native:TCocoaBitmap;
begin
  { Decoded SDR desktop RGB is sRGB, not the Mac display's device RGB.
    Keep its samples unchanged and let ColorSync perform display conversion. }
  Native:=TCocoaBitmap(Bitmap.Handle);
  Native.ImageRep.setProperty_withValue(NSImageColorSyncProfileData,
    NSColorSpace.sRGBColorSpace.ICCProfileData);
end;
end.
