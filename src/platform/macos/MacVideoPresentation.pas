unit MacVideoPresentation;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Graphics;
procedure TagMacDesktopBitmap(Bitmap:TBitmap);
implementation
uses CocoaAll,CocoaGDIObjects;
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
