program LinuxVideoScalingTests;
{$mode objfpc}{$H+}
uses cthreads,Interfaces,Forms,Graphics,IntfGraphics,SysUtils,Types,qt5,qtobjects,
 LinuxVideoPresentation,LetsAssistVideoDecoderIntf;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
function Gray(X,Y,Shift:Integer):Integer;
begin if ((X+Shift) mod 7=1) or (Y mod 6=1) then Result:=35 else Result:=225;end;
var Picture:TPicture;Target:TBitmap;Frame:TDecodedVideoFrame;Image:TLazIntfImage;
 Painter:QPainterH;X,Y,O,V,Shift,N,DX,DY,Errors,Expected:Integer;Scale:Double;
 Clipped,Inside:Boolean;Clip:TRect;
begin
 try
 Application.Initialize;Picture:=TPicture.Create;Target:=TBitmap.Create;
 try
  for Shift:=0 to 1 do begin
   Frame:=Default(TDecodedVideoFrame);Frame.Width:=600;Frame.Height:=360;Frame.Stride:=2400;
   SetLength(Frame.Pixels,Frame.Stride*Frame.Height);
   for Y:=0 to 359 do for X:=0 to 599 do begin
    V:=Gray(X,Y,Shift);O:=Y*Frame.Stride+X*4;
    Frame.Pixels[O]:=V;Frame.Pixels[O+1]:=V;Frame.Pixels[O+2]:=V;Frame.Pixels[O+3]:=255;
   end;
   LoadLinuxDesktopPicture(Picture,Frame);ClearDecodedVideoFrame(Frame);
   Check(Picture.Bitmap is TLinuxDesktopBitmap,'TPicture lost the Linux video drawing implementation');
   for N:=0 to 3 do begin
    case N of 0:Scale:=1;1:Scale:=1.25;2:Scale:=1.5;else Scale:=2;end;
    DX:=Round(12*Scale);DY:=Round(8*Scale);
    for Clipped:=False to True do begin
     Target.SetSize(600+2*DX,360+2*DY);
     Target.Canvas.Brush.Color:=clFuchsia;Target.Canvas.FillRect(0,0,Target.Width,Target.Height);
     Target.Canvas.AntialiasingMode:=amOn;
     Painter:=TQtDeviceContext(Target.Canvas.Handle).Widget;QPainter_save(Painter);
     try
      QPainter_scale(Painter,Scale,Scale);QPainter_translate(Painter,12,8);
      Clip:=Rect(24,24,Round(600/Scale)-24,Round(360/Scale)-24);
      if Clipped then QPainter_setClipRect(Painter,Clip.Left,Clip.Top,Clip.Width,Clip.Height,QtReplaceClip);
      { Every logical rectangle maps to exactly 600x360 physical pixels.
        A HiDPI painter must preserve all original strokes at physical 1:1. }
      Target.Canvas.StretchDraw(Rect(0,0,Round(600/Scale),Round(360/Scale)),Picture.Graphic);
     finally QPainter_restore(Painter);end;
     Image:=Target.CreateIntfImage;Errors:=0;
     try
      for Y:=0 to Image.Height-1 do for X:=0 to Image.Width-1 do begin
       Inside:=(X>=DX) and (X<DX+600) and (Y>=DY) and (Y<DY+360);
       if Clipped then Inside:=Inside and (X>=DX+Round(Clip.Left*Scale)) and
        (X<DX+Round(Clip.Right*Scale)) and (Y>=DY+Round(Clip.Top*Scale)) and
        (Y<DY+Round(Clip.Bottom*Scale));
       if Inside then Expected:=Gray(X-DX,Y-DY,Shift) else Expected:=255;
       if Abs((Image.Colors[X,Y].Red shr 8)-Expected)>1 then Inc(Errors);
      end;
     finally Image.Free;end;
     WriteLn('CPU text scale=',Scale:0:2,' shift=',Shift,' clipped=',Clipped,' mismatched=',Errors);
     Check(Errors=0,'HiDPI software video lost text pixels or escaped its clip');
    end;
   end;
  end;
  WriteLn('PASS CPU video scaling: physical 1:1 at 100/125/150/200%, translated/clipped drawing, repeated frames and independent pixel lifetime');
 finally Picture.Free;Target.Free;end;
 except on E:Exception do begin WriteLn(StdErr,'FAIL CPU video scaling: ',E.ClassName,': ',E.Message);Halt(1);end;end;
end.
