unit FileTransferIcons;
{$mode objfpc}{$H+}
interface
uses SysUtils, Controls;
function FileIconKey(const Path:string; Directory,Drive,Link:Boolean):string;
function AddFileIcon(Images:TImageList;const Key:string):Integer;
procedure SetFileActionGlyph(Button:TControl;const Kind:string);
implementation
uses Graphics, Types, Math, Buttons, IntfGraphics, FPImage, GraphType {$ifdef windows},Windows,ShellApi{$endif};
function FileActionBitmap(const Kind:string;S:Integer):Graphics.TBitmap;
const Samples=4;
var B:Graphics.TBitmap;Pixels:TLazIntfImage;X,Y,SX,SY,N,I,Count:Integer;
  Lines:array[0..15] of record X1,Y1,X2,Y2:Double;end;
  Color:TFPColor;Radius,DX,DY,T,PX,PY,EX,EY:Double;Hit:Boolean;
  procedure Line(X1,Y1,X2,Y2:Integer);
  begin
    Lines[Count].X1:=X1*S/24;Lines[Count].Y1:=Y1*S/24;
    Lines[Count].X2:=X2*S/24;Lines[Count].Y2:=Y2*S/24;Inc(Count);
  end;
begin
  Count:=0;
  if Kind='home' then begin
    Line(2,11,12,2);Line(12,2,22,11);Line(5,9,5,21);Line(5,21,19,21);Line(19,21,19,9);
    Line(10,21,10,14);Line(10,14,14,14);Line(14,14,14,21);
  end else if Kind='up' then begin Line(12,21,12,3);Line(12,3,4,11);Line(12,3,20,11);end
  else if Kind='new' then begin
    Line(2,19,2,4);Line(2,4,10,4);Line(10,4,13,7);Line(13,7,21,7);Line(21,7,21,11);Line(2,19,11,19);
    Line(17,12,17,22);Line(12,17,22,17);
  end else begin
    Line(4,6,20,6);Line(9,3,15,3);Line(6,7,7,21);Line(7,21,17,21);Line(17,21,18,7);
    Line(10,10,10,18);Line(14,10,14,18);
  end;
  { Rasterize the shared line geometry into straight RGBA. Anti-aliased pixels
    retain the icon color; coverage belongs in alpha, never in a magenta key
    color which leaks into Cocoa's partially covered stroke edges. }
  Pixels:=TLazIntfImage.Create(S,S,[riqfRGB,riqfAlpha]);B:=Graphics.TBitmap.Create;
  try
    { Brighter blue, retaining the original 210-degree hue. }
    Color:=TColorToFPColor($EC9B4A);Radius:=Max(1,S div 12)/2;
    for Y:=0 to S-1 do for X:=0 to S-1 do begin
      N:=0;
      for SY:=0 to Samples-1 do for SX:=0 to Samples-1 do begin
        PX:=X+(SX+0.5)/Samples;PY:=Y+(SY+0.5)/Samples;Hit:=False;
        for I:=0 to Count-1 do begin
          DX:=Lines[I].X2-Lines[I].X1;DY:=Lines[I].Y2-Lines[I].Y1;
          T:=EnsureRange(((PX-Lines[I].X1)*DX+(PY-Lines[I].Y1)*DY)/(DX*DX+DY*DY),0.0,1.0);
          EX:=PX-Lines[I].X1-T*DX;EY:=PY-Lines[I].Y1-T*DY;
          if EX*EX+EY*EY<=Radius*Radius then begin Hit:=True;Break;end;
        end;
        if Hit then Inc(N);
      end;
      Color.Alpha:=N*65535 div (Samples*Samples);Pixels.Colors[X,Y]:=Color;
    end;
    B.LoadFromIntfImage(Pixels);Result:=B;B:=nil;
  finally B.Free;Pixels.Free;end;
end;
procedure SetFileActionGlyph(Button:TControl;const Kind:string);
var B:Graphics.TBitmap;
begin
  if not (Button is TSpeedButton) then Exit;
  B:=FileActionBitmap(Kind,Max(20,20*Button.Font.PixelsPerInch div 96));
  try TSpeedButton(Button).Glyph.Assign(B);finally B.Free;end;
end;
function FileIconKey(const Path:string; Directory,Drive,Link:Boolean):string;
begin
  if Drive then Exit('@drive');
  Result:=LowerCase(ExtractFileExt(Path));
  if Link or (Result='.lnk') or (Result='.url') or (Result='.webloc') then Exit('@link');
  if Directory then Exit('@folder');
  if (Result='') or (Length(Result)>32) then Result:='@file';
end;
function AddFileIcon(Images:TImageList;const Key:string):Integer;
var B:Graphics.TBitmap;S:Integer;
  {$ifdef windows}Info:TSHFileInfoW;Icon:Graphics.TIcon;Path:UnicodeString;Attributes,Flags:DWORD;{$endif}
  function P(Value:Integer):Integer;
  begin Result:=Value*S div 16;end;
  procedure Box(L,T,R,Bottom:Integer;Color:TColor);
  begin B.Canvas.Brush.Color:=Color;B.Canvas.Pen.Color:=Color;
    B.Canvas.Rectangle(P(L),P(T),P(R),P(Bottom));end;
begin
  if Key='@parent' then begin
    B:=FileActionBitmap('up',Max(16,Images.Width));
    try Result:=Images.Add(B,nil);finally B.Free;end;
    Exit;
  end;
  {$ifdef windows}
  { Resolve associations by extension only. Never open a peer-supplied path
    or extract icons from remote executables/network shares on the UI thread. }
  if Key<>'@drive' then begin
    Path:=UTF8Decode('file'+Key);Attributes:=FILE_ATTRIBUTE_NORMAL;
    Flags:=SHGFI_ICON or SHGFI_USEFILEATTRIBUTES;
    if Images.Width<=16 then Flags:=Flags or SHGFI_SMALLICON;
    if Key='@folder' then begin Path:='folder';Attributes:=FILE_ATTRIBUTE_DIRECTORY;end;
    if Key='@file' then Path:='file';
    if Key='@link' then begin Path:='file.lnk';Flags:=Flags or SHGFI_LINKOVERLAY;end;
    Info:=Default(TSHFileInfoW);
    if SHGetFileInfoW(PWideChar(Path),Attributes,Info,SizeOf(Info),Flags)<>0 then begin
      Icon:=Graphics.TIcon.Create;
      try Icon.Handle:=Info.hIcon;Result:=Images.AddIcon(Icon);finally Icon.Free;end;
      Exit;
    end;
  end;
  {$endif}
  { Portable type icons where shell associations are unavailable. }
  B:=Graphics.TBitmap.Create;
  try
    S:=Max(16,Images.Width);B.SetSize(S,S);
    B.Canvas.Brush.Color:=clFuchsia;B.Canvas.FillRect(Types.Rect(0,0,S,S));
    if Key='@drive' then begin
      Box(1,4,15,13,$808080);Box(2,5,14,10,$D8D8D8);Box(11,11,13,12,$70C070);
    end else if Key='@folder' then begin
      Box(1,3,7,6,$60B0E0);Box(1,5,15,14,$60C8F0);Box(2,7,14,13,$80DCF8);
    end else begin
      Box(3,1,13,15,$D8D8D8);Box(4,2,12,14,clWhite);
      if (Key='.png') or (Key='.jpg') or (Key='.jpeg') or (Key='.gif') or (Key='.bmp') then begin
        Box(5,6,11,12,$70B070);Box(8,4,10,6,$50C0F0);
      end else if (Key='.zip') or (Key='.7z') or (Key='.rar') or (Key='.gz') then
        Box(7,2,9,14,$808080)
      else if (Key='.exe') or (Key='.app') or (Key='.dll') then begin
        Box(5,4,12,12,$D08040);Box(6,6,11,11,$F0C080);
      end else begin Box(5,5,11,6,$A08060);Box(5,8,11,9,$A08060);Box(5,11,10,12,$A08060);end;
      if Key='@link' then begin Box(1,10,8,15,clWhite);Box(2,11,7,12,$B05010);Box(6,11,7,14,$B05010);end;
    end;
    Result:=Images.AddMasked(B,clFuchsia);
  finally B.Free;end;
end;
end.
