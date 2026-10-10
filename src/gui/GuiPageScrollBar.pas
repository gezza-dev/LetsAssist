unit GuiPageScrollBar;
{$mode objfpc}{$H+}
interface
uses Classes, Controls, Forms, ExtCtrls, Graphics, Types;
procedure DrawPageScrollThumb(Canvas:TCanvas;const R:TRect;BackgroundColor:TColor;
  Horizontal,Hot,Pressed:Boolean);
type
  { Binds standard designer controls without populating a native scroll range. }
  TPageScrollBar = class(TComponent)
  private
    FPage: TScrollBox;
    FContent: TControl;
    FPosition, FRange: Integer;
    FBar: TPaintBox;
    FTimer: TTimer;
    FDragging, FHot: Boolean;
    FGrab, FRepeat, FRepeatTicks, FWheel: Integer;
    FLastRange, FLastPosition, FLastHeight: Integer;
    FLastColor: TColor;
    procedure UpdateRange;
    procedure SetPosition(Value: Integer);
    property ScrollPosition: Integer read FPosition write SetPosition;
    function Maximum: Integer;
    function Thumb: TRect;
    procedure Paint(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure Down(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure Move(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure Up(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure Leave(Sender: TObject);
    procedure Wheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint; var Handled: Boolean);
    procedure Key(Sender: TObject; var KeyCode: Word; Shift: TShiftState);
    procedure Step;
    {$IFDEF DARWIN}
    procedure BindInputs(Control:TWinControl;Bind:Boolean);
    procedure InputWheel(Sender:TObject;Shift:TShiftState;WheelDelta:Integer;
      MousePos:TPoint;var Handled:Boolean);
    {$ENDIF}
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor CreateBound(AOwner: TComponent; APage: TScrollBox; ABar: TPaintBox);
    destructor Destroy; override;
  end;
implementation
uses Math, Themes, LCLType, LCLIntf, IntfGraphics, FPImage
  {$IFDEF DARWIN}, StdCtrls, MacPageScrollStyle{$ENDIF};
{$IFDEF DARWIN}
type TWheelControl=class(TControl);
{$ENDIF}

constructor TPageScrollBar.CreateBound(AOwner: TComponent; APage: TScrollBox; ABar: TPaintBox);
begin
  inherited Create(AOwner);
  FPage := APage; FBar := ABar;
  FContent := FPage.Controls[0];
  FContent.FreeNotification(Self);
  FPage.FreeNotification(Self); FBar.FreeNotification(Self);
  FPage.AutoScroll := False;
  FPage.VertScrollBar.Visible := False;
  FPage.OnMouseWheel := @Wheel; FPage.OnKeyDown := @Key;
  {$IFDEF DARWIN}BindInputs(FPage,True);{$ENDIF}
  FBar.OnPaint := @Paint; FBar.OnMouseDown := @Down;
  FBar.OnMouseMove := @Move; FBar.OnMouseUp := @Up;
  FBar.OnMouseLeave := @Leave; FBar.OnMouseWheel := @Wheel;
  FLastRange := -1;
  FTimer := TTimer.Create(Self); FTimer.Interval := 50;
  FTimer.OnTimer := @Tick;
end;

destructor TPageScrollBar.Destroy;
begin
  if Assigned(FTimer) then FTimer.Enabled := False;
  {$IFDEF DARWIN}if Assigned(FPage) then BindInputs(FPage,False);{$ENDIF}
  if Assigned(FPage) then begin FPage.OnMouseWheel := nil; FPage.OnKeyDown := nil; end;
  if Assigned(FBar) then begin
    FBar.OnPaint := nil; FBar.OnMouseDown := nil; FBar.OnMouseMove := nil;
    FBar.OnMouseUp := nil; FBar.OnMouseLeave := nil; FBar.OnMouseWheel := nil;
  end;
  inherited Destroy;
end;

procedure TPageScrollBar.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if Operation = opRemove then begin
    if AComponent = FPage then FPage := nil;
    if AComponent = FContent then FContent := nil;
    if AComponent = FBar then FBar := nil;
  end;
end;

function TPageScrollBar.Maximum: Integer;
begin Result := Max(0, FRange - FPage.ClientHeight); end;

procedure TPageScrollBar.UpdateRange;
begin
  FRange := Max(FPage.ClientHeight, FContent.Height +
    Max(FBar.Width,FContent.BorderSpacing.Bottom));
  ScrollPosition := ScrollPosition;
end;

procedure TPageScrollBar.SetPosition(Value: Integer);
begin
  FPosition := EnsureRange(Value,0,Maximum);
  { Move the LFM content panel directly. TControlScrollBar.Position/Range call
    SetScrollInfo on Windows even with Visible=False, recreating a native bar. }
  FContent.Top := -FPosition;
end;

function TPageScrollBar.Thumb: TRect;
var Track, H, Y: Integer;
begin
  Track := Max(0, FBar.Height - 2 * FBar.Width);
  H := Min(Track, Max(FBar.Width, MulDiv(Track, FPage.ClientHeight,
    Max(1, FRange))));
  Y := FBar.Width + MulDiv(Track - H, ScrollPosition, Max(1, Maximum));
  Result := Rect(0, Y, FBar.Width, Y + H);
end;

procedure TPageScrollBar.Paint(Sender: TObject);
var R: TRect; C, D: Integer;
begin
  if not Assigned(FPage) or not Assigned(FBar) or not Assigned(FContent) then Exit;
  FBar.Canvas.Brush.Color := FPage.Color;
  FBar.Canvas.FillRect(FBar.ClientRect);
  if Maximum = 0 then Exit;
  R := Thumb;
  DrawPageScrollThumb(FBar.Canvas,R,FPage.Color,False,FHot,FDragging);
  C := FBar.Width div 2; D := Max(2, FBar.Width div 5);
  FBar.Canvas.Pen.Color := FPage.Font.Color;
  FBar.Canvas.Brush.Color := FPage.Font.Color;
  FBar.Canvas.Polygon([Point(C-D,C+1), Point(C+D,C+1), Point(C,C-D+1)]);
  C := FBar.Height - FBar.Width div 2;
  FBar.Canvas.Polygon([Point(FBar.Width div 2-D,C-1), Point(FBar.Width div 2+D,C-1),
    Point(FBar.Width div 2,C+D-1)]);
end;

procedure DrawPageScrollThumb(Canvas:TCanvas;const R:TRect;BackgroundColor:TColor;
  Horizontal,Hot,Pressed:Boolean);
var Part: TThemedScrollBar; X, Y: Integer; Image: TBitmap;
  Pixels: TLazIntfImage; Pixel, Background, Face, Edge: TFPColor;
begin
  if (R.Width<=0) or (R.Height<=0) then Exit;
  {$IFDEF DARWIN}
  DrawMacPageScrollThumb(Canvas,R,Hot or Pressed);
  {$ELSE}
  Part := tsThumbBtnVertNormal;
  if Pressed then Part := tsThumbBtnVertPressed else if Hot then Part := tsThumbBtnVertHot;
  if Horizontal then begin
    Part:=tsThumbBtnHorzNormal;
    if Pressed then Part:=tsThumbBtnHorzPressed else if Hot then Part:=tsThumbBtnHorzHot;
  end;
  { Keep the platform's thumb renderer/colors; only the track is page-colored. }
  Image := TBitmap.Create;
  try
    Image.PixelFormat := pf24bit;
    Image.SetSize(Max(1,R.Width),Max(1,R.Height));
    Image.Canvas.Brush.Color := clBtnFace;
    Image.Canvas.FillRect(Rect(0,0,Image.Width,Image.Height));
    ThemeServices.DrawElement(Image.Canvas.Handle, ThemeServices.GetElementDetails(Part),
      Rect(0,0,Image.Width,Image.Height));
    { Some system themes include track-colored margins inside the thumb part.
      Make those margins transparent without recoloring the actual thumb. }
    if ThemeServices.ThemesEnabled then begin
      Pixels := Image.CreateIntfImage;
      try
        Background := TColorToFPColor(ColorToRGB(BackgroundColor));
        Face := TColorToFPColor(ColorToRGB(clBtnFace));
        Edge := Pixels.Colors[0,0];
        for Y := 0 to Pixels.Height-1 do
          for X := 0 to Pixels.Width-1 do begin
            Pixel := Pixels.Colors[X,Y];
            if ((Pixel.Red = Face.Red) and (Pixel.Green = Face.Green) and (Pixel.Blue = Face.Blue)) or
              ((Pixel.Red = Edge.Red) and (Pixel.Green = Edge.Green) and (Pixel.Blue = Edge.Blue)) then
              Pixels.Colors[X,Y] := Background;
          end;
        Image.LoadFromIntfImage(Pixels);
      finally Pixels.Free; end;
    end;
    Canvas.Draw(R.Left,R.Top,Image);
  finally Image.Free; end;
  {$ENDIF}
end;

{$IFDEF DARWIN}
procedure TPageScrollBar.BindInputs(Control:TWinControl;Bind:Boolean);
var I:Integer;Child:TControl;
begin
  for I:=0 to Control.ControlCount-1 do begin
    Child:=Control.Controls[I];
    if (Child is TCustomEdit) or (Child is TComboBox) then begin
      if Bind then begin
        PrepareMacPageScrollInput(TWinControl(Child));
        TWheelControl(Child).OnMouseWheel:=@InputWheel;
      end else TWheelControl(Child).OnMouseWheel:=nil;
    end;
    if Child is TWinControl then BindInputs(TWinControl(Child),Bind);
  end;
end;
procedure TPageScrollBar.InputWheel(Sender:TObject;Shift:TShiftState;WheelDelta:Integer;
  MousePos:TPoint;var Handled:Boolean);
begin
  if not TWinControl(Sender).Focused then
    Wheel(Sender,Shift,WheelDelta,MousePos,Handled);
end;
{$ENDIF}

procedure TPageScrollBar.Tick(Sender: TObject);
begin
  if not Assigned(FPage) or not Assigned(FBar) or not Assigned(FContent) then Exit;
  if not FPage.IsVisible then begin FDragging := False; FRepeat := 0; Exit; end;
  UpdateRange;
  FBar.Visible := Maximum > 0;
  if (GetCaptureControl <> FBar) then begin FDragging := False; FRepeat := 0; end;
  if FRepeat <> 0 then begin
    Inc(FRepeatTicks);
    if FRepeatTicks >= 8 then Step;
  end;
  if (FLastRange <> FRange) or
    (FLastPosition <> ScrollPosition) or
    (FLastHeight <> FPage.ClientHeight) or (FLastColor <> FPage.Color) then begin
    FLastRange := FRange; FLastPosition := ScrollPosition;
    FLastHeight := FPage.ClientHeight; FLastColor := FPage.Color;
    FBar.Invalidate;
  end;
end;

procedure TPageScrollBar.Step;
var Delta, Y: Integer; R: TRect;
begin
  Delta := Max(1, FPage.VertScrollBar.Increment);
  if Abs(FRepeat) = 2 then begin
    Delta := FPage.ClientHeight;
    Y := FBar.ScreenToClient(Mouse.CursorPos).Y; R := Thumb;
    if ((FRepeat < 0) and (Y >= R.Top)) or ((FRepeat > 0) and (Y < R.Bottom)) then Exit;
  end;
  ScrollPosition := EnsureRange(ScrollPosition + Sign(FRepeat)*Delta, 0, Maximum);
  FBar.Invalidate;
end;

procedure TPageScrollBar.Down(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var R: TRect;
begin
  if (Button <> mbLeft) or (Maximum = 0) then Exit;
  SetCaptureControl(FBar);
  if FPage.CanFocus then FPage.SetFocus;
  R := Thumb; FGrab := Y-R.Top;
  FDragging := PtInRect(R, Point(X,Y));
  if not FDragging then begin
    if Y < FBar.Width then FRepeat := -1
    else if Y >= FBar.Height-FBar.Width then FRepeat := 1
    else if Y < R.Top then FRepeat := -2 else FRepeat := 2;
    FRepeatTicks := 0; Step;
  end;
  FBar.Invalidate;
end;

procedure TPageScrollBar.Move(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var R: TRect; Travel: Integer;
begin
  R := Thumb;
  FHot := PtInRect(R, Point(X,Y));
  if FDragging and (GetCaptureControl = FBar) then begin
    Travel := FBar.Height-2*FBar.Width-R.Height;
    ScrollPosition := EnsureRange(MulDiv(Y-FGrab-FBar.Width, Maximum, Max(1,Travel)),0,Maximum);
  end;
  FBar.Invalidate;
end;

procedure TPageScrollBar.Up(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  FDragging := False; FRepeat := 0; SetCaptureControl(nil); FBar.Invalidate;
end;

procedure TPageScrollBar.Leave(Sender: TObject);
begin FHot := False; FBar.Invalidate; end;

procedure TPageScrollBar.Wheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint; var Handled: Boolean);
var Steps: Integer;
begin
  FWheel := FWheel + WheelDelta; Steps := FWheel div 120; FWheel := FWheel mod 120;
  ScrollPosition := EnsureRange(ScrollPosition -
    Steps * 3 * Max(1,FPage.VertScrollBar.Increment),0,Maximum);
  FBar.Invalidate; Handled := True;
end;

procedure TPageScrollBar.Key(Sender: TObject; var KeyCode: Word; Shift: TShiftState);
var Position: Integer;
begin
  if Shift <> [] then Exit;
  Position := ScrollPosition;
  case KeyCode of
    VK_UP: Dec(Position,FPage.VertScrollBar.Increment);
    VK_DOWN: Inc(Position,FPage.VertScrollBar.Increment);
    VK_PRIOR: Dec(Position,FPage.ClientHeight);
    VK_NEXT: Inc(Position,FPage.ClientHeight);
    VK_HOME: Position := 0;
    VK_END: Position := Maximum;
    else Exit;
  end;
  ScrollPosition := EnsureRange(Position,0,Maximum);
  FBar.Invalidate; KeyCode := 0;
end;
end.
