unit WindowsBannerLabel;
{$mode objfpc}{$H+}
interface
uses Classes, StdCtrls, LMessages;
procedure StyleWindowsBannerLabel(LabelControl:TLabel);
implementation
uses Windows, WindowsBannerText, Graphics, Controls, Types;
type
  TBannerPainter=class(TComponent)
  private
    FLabel:TLabel;
    FOriginal:TWndMethod;
    procedure WindowProc(var Message:TLMessage);
  public
    constructor CreateBound(LabelControl:TLabel);
    destructor Destroy;override;
  end;
constructor TBannerPainter.CreateBound(LabelControl:TLabel);
begin
  inherited Create(LabelControl);Name:='LetsAssistBannerPainter';FLabel:=LabelControl;
  FOriginal:=FLabel.WindowProc;FLabel.WindowProc:=@WindowProc;
end;
destructor TBannerPainter.Destroy;
begin FLabel.WindowProc:=FOriginal;inherited Destroy;end;
procedure TBannerPainter.WindowProc(var Message:TLMessage);
var B:Graphics.TBitmap;Font:HFONT;Bounds:TRect;
begin
  if (Message.Msg=LM_PAINT) and (Message.WParam<>0) and
    (FLabel.Width>0) and (FLabel.Height>0) then begin
    B:=Graphics.TBitmap.Create;
    try
      B.SetSize(FLabel.Width,FLabel.Height);B.Canvas.Font.Assign(FLabel.Font);
      B.Canvas.Brush.Color:=FLabel.Parent.Color;Bounds:=Types.Rect(0,0,B.Width,B.Height);
      B.Canvas.FillRect(Bounds);
      { A memory DC keeps the graphic control's viewport and clipping outside
        GDI+. Blit the finished pixels through the original LCL paint DC. }
      Font:=SelectObject(B.Canvas.Handle,FLabel.Font.Handle);
      try
        if DrawBannerText(B.Canvas.Handle,UTF8Decode(FLabel.Caption),Bounds,
          ColorToRGB(FLabel.Font.Color)) then begin
          BitBlt(HDC(Message.WParam),0,0,B.Width,B.Height,B.Canvas.Handle,0,0,SRCCOPY);
          Message.Result:=0;Exit;
        end;
      finally SelectObject(B.Canvas.Handle,Font);end;
    finally B.Free;end;
  end;
  FOriginal(Message);
end;
procedure StyleWindowsBannerLabel(LabelControl:TLabel);
begin
  if not Assigned(LabelControl.FindComponent('LetsAssistBannerPainter')) then
    TBannerPainter.CreateBound(LabelControl);
end;
end.
