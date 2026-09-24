unit GuiStatusLed;
{$mode objfpc}{$H+}
interface
uses Classes, ExtCtrls, Graphics;
type
  TSmoothStatusLed = class(TComponent)
  private
    FBox: TPaintBox;
    FBitmap: TBitmap;
    FColor, FCachedColor, FCachedBackground: TColor;
    FValid: Boolean;
    procedure Paint(Sender: TObject);
    procedure SetColor(Value: TColor);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor CreateBound(AOwner: TComponent; Box: TPaintBox);
    destructor Destroy; override;
    property Color: TColor read FColor write SetColor;
  end;
procedure UpdateConnectionLed(Box:TPaintBox;Painter:TSmoothStatusLed;
  Available:Boolean;const ReadyHint,UnavailableHint:string);
implementation
uses Controls, Math;
procedure UpdateConnectionLed(Box:TPaintBox;Painter:TSmoothStatusLed;
  Available:Boolean;const ReadyHint,UnavailableHint:string);
begin
  if Available then begin Painter.Color:=TColor($63BD48);Box.Hint:=ReadyHint;end
  else begin Painter.Color:=TColor($4757D9);Box.Hint:=UnavailableHint;end;
end;
constructor TSmoothStatusLed.CreateBound(AOwner: TComponent; Box: TPaintBox);
begin
  inherited Create(AOwner);
  FBitmap := TBitmap.Create;
  FColor := TColor($4757D9);
  FBox := Box;
  FBox.FreeNotification(Self);
  FBox.OnPaint := @Paint;
end;
destructor TSmoothStatusLed.Destroy;
begin
  if Assigned(FBox) then FBox.OnPaint := nil;
  FBitmap.Free;
  inherited Destroy;
end;
procedure TSmoothStatusLed.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if (Operation = opRemove) and (AComponent = FBox) then FBox := nil;
end;
procedure TSmoothStatusLed.SetColor(Value: TColor);
begin
  if FColor = Value then Exit;
  FColor := Value;
  if Assigned(FBox) then FBox.Invalidate;
end;
procedure TSmoothStatusLed.Paint(Sender: TObject);
const Samples = 8; TotalSamples = Samples * Samples;
var Background, Foreground: TColor;
  X, Y, SX, SY, Coverage, R, G, B: Integer;
  DX, DY, Radius: Double;
begin
  if not Assigned(FBox) or (FBox.Width <= 0) or (FBox.Height <= 0) then Exit;
  Background := ColorToRGB(TPanel(FBox.Parent).Color);
  Foreground := ColorToRGB(FColor);
  if not FValid or (FBitmap.Width <> FBox.Width) or
    (FBitmap.Height <> FBox.Height) or (FCachedColor <> Foreground) or
    (FCachedBackground <> Background) then
  begin
    FBitmap.SetSize(FBox.Width, FBox.Height);
    Radius := Min(FBox.Width, FBox.Height) / 2;
    { Subpixel coverage softens the edge at every DPI. Cache the result:
      ordinary repaints require only a bitmap copy, with no animation timer. }
    for Y := 0 to FBitmap.Height - 1 do
      for X := 0 to FBitmap.Width - 1 do
      begin
        Coverage := 0;
        for SY := 0 to Samples - 1 do
          for SX := 0 to Samples - 1 do
          begin
            DX := X + (SX + 0.5) / Samples - FBox.Width / 2;
            DY := Y + (SY + 0.5) / Samples - FBox.Height / 2;
            if DX * DX + DY * DY <= Radius * Radius then Inc(Coverage);
          end;
        R := (Red(Foreground) * Coverage + Red(Background) * (TotalSamples - Coverage) + TotalSamples div 2) div TotalSamples;
        G := (Green(Foreground) * Coverage + Green(Background) * (TotalSamples - Coverage) + TotalSamples div 2) div TotalSamples;
        B := (Blue(Foreground) * Coverage + Blue(Background) * (TotalSamples - Coverage) + TotalSamples div 2) div TotalSamples;
        FBitmap.Canvas.Pixels[X, Y] := RGBToColor(R, G, B);
      end;
    FCachedColor := Foreground;
    FCachedBackground := Background;
    FValid := True;
  end;
  FBox.Canvas.Draw(0, 0, FBitmap);
end;
end.
