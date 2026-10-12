unit WindowsBannerText;
{$mode objfpc}{$H+}
interface
uses Windows;
function DrawBannerText(DC:HDC;const Text:UnicodeString;const Bounds:TRect;
  Color:COLORREF):Boolean;
function MeasureBannerText(DC:HDC;const Text:UnicodeString;MaxWidth:Integer;
  out Size:TSize):Boolean;
implementation
uses Math, Types;
{$push}{$packrecords c}
type
  TStartupInput=record
    Version:DWORD;
    DebugCallback:Pointer;
    SuppressThread,SuppressCodecs:BOOL;
  end;
  TFloatRect=record X,Y,Width,Height:Single;end;
{$pop}
function GdiplusStartup(out Token:ULONG_PTR;const Input:TStartupInput;Output:Pointer):Integer;stdcall;external 'gdiplus.dll';
procedure GdiplusShutdown(Token:ULONG_PTR);stdcall;external 'gdiplus.dll';
function GdipCreateFromHDC(DC:HDC;out Graphics:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipDeleteGraphics(Graphics:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipSetTextRenderingHint(Graphics:Pointer;Hint:Integer):Integer;stdcall;external 'gdiplus.dll';
function GdipCreateFontFromDC(DC:HDC;out Font:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipDeleteFont(Font:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipCreateStringFormat(Flags:Integer;Language:WORD;out Format:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipSetStringFormatAlign(Format:Pointer;Align:Integer):Integer;stdcall;external 'gdiplus.dll';
function GdipSetStringFormatLineAlign(Format:Pointer;Align:Integer):Integer;stdcall;external 'gdiplus.dll';
function GdipDeleteStringFormat(Format:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipCreateSolidFill(Color:DWORD;out Brush:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipDeleteBrush(Brush:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipDrawString(Graphics:Pointer;Text:PWideChar;Length:Integer;Font:Pointer;
  const Bounds:TFloatRect;Format,Brush:Pointer):Integer;stdcall;external 'gdiplus.dll';
function GdipMeasureString(Graphics:Pointer;Text:PWideChar;Length:Integer;Font:Pointer;
  const Bounds:TFloatRect;Format:Pointer;out Measured:TFloatRect;
  Fitted,Lines:Pointer):Integer;stdcall;external 'gdiplus.dll';
var Token:ULONG_PTR;

{ UI thread only. Use the installed Windows renderer and the selected DPI-scaled
  font, with grayscale grid fitting rather than colored subpixels or rescaling. }
function Render(DC:HDC;const Text:UnicodeString;const Bounds:TRect;
  Color:COLORREF;Measure:Boolean;out Size:TSize):Boolean;
var Input:TStartupInput;Graphics,Font,Format,Brush:Pointer;Area,Measured:TFloatRect;
begin
  Result:=False;Size:=Default(TSize);
  if (DC=0) or (Bounds.Right<=Bounds.Left) or (Bounds.Bottom<=Bounds.Top) then Exit;
  if Token=0 then begin
    Input:=Default(TStartupInput);Input.Version:=1;
    if GdiplusStartup(Token,Input,nil)<>0 then Exit;
  end;
  Graphics:=nil;Font:=nil;Format:=nil;Brush:=nil;
  try
    if (GdipCreateFromHDC(DC,Graphics)<>0) or
      (GdipSetTextRenderingHint(Graphics,3)<>0) or { AntiAliasGridFit }
      (GdipCreateFontFromDC(DC,Font)<>0) or
      (GdipCreateStringFormat(0,0,Format)<>0) or
      (GdipSetStringFormatAlign(Format,1)<>0) then Exit;
    Area.X:=Bounds.Left;Area.Y:=Bounds.Top;
    Area.Width:=Bounds.Right-Bounds.Left;Area.Height:=Bounds.Bottom-Bounds.Top;
    if Measure then begin
      if GdipMeasureString(Graphics,PWideChar(Text),Length(Text),Font,Area,Format,
        Measured,nil,nil)<>0 then Exit;
      Size.cx:=Ceil(Measured.Width);Size.cy:=Ceil(Measured.Height);Result:=True;
    end else begin
      if (GdipSetStringFormatLineAlign(Format,1)<>0) or
        (GdipCreateSolidFill($FF000000 or (GetRValue(Color) shl 16) or
          (GetGValue(Color) shl 8) or GetBValue(Color),Brush)<>0) then Exit;
      Result:=GdipDrawString(Graphics,PWideChar(Text),Length(Text),Font,Area,Format,Brush)=0;
    end;
  finally
    if Brush<>nil then GdipDeleteBrush(Brush);
    if Format<>nil then GdipDeleteStringFormat(Format);
    if Font<>nil then GdipDeleteFont(Font);
    if Graphics<>nil then GdipDeleteGraphics(Graphics);
  end;
end;
function DrawBannerText(DC:HDC;const Text:UnicodeString;const Bounds:TRect;
  Color:COLORREF):Boolean;
var Size:TSize;
begin Result:=Render(DC,Text,Bounds,Color,False,Size);end;
function MeasureBannerText(DC:HDC;const Text:UnicodeString;MaxWidth:Integer;
  out Size:TSize):Boolean;
var Bounds:TRect;
begin Bounds:=Types.Rect(0,0,MaxWidth,100000);Result:=Render(DC,Text,Bounds,0,True,Size);end;
finalization
  if Token<>0 then GdiplusShutdown(Token);
end.
