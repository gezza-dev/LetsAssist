unit WindowsButtonStyle;
{$mode objfpc}{$H+}
interface
uses StdCtrls, Windows;
procedure StyleWindowsButton(Button: TButton);
procedure RoundedPath(DC: HDC; Left,Top,Right,Bottom,Radius: Double);
implementation
uses Classes, Controls, Graphics, Types, Math, CommCtrl,
  LMessages, GuiButtonPalette;
type
  { Keep standard TButtons in the LFM and their native input/accessibility.
    Custom-draw notifications go to the parent. The LCL hook survives native
    handle recreation and is owned by that parent. }
  TButtonPainter = class(TComponent)
  private
    FParent: TWinControl;
    FPrevious: TWndMethod;
    procedure WindowProc(var Msg: TLMessage);
    procedure Draw(Button: TButton; Data: PNMCustomDraw);
  public
    constructor CreateBound(Parent: TWinControl);
    destructor Destroy; override;
  end;
constructor TButtonPainter.CreateBound(Parent: TWinControl);
begin
  inherited Create(Parent);
  Name := 'LetsAssistButtonPainter';
  FParent := Parent;
  FPrevious := Parent.WindowProc;
  Parent.WindowProc := @WindowProc;
end;
destructor TButtonPainter.Destroy;
begin
  FParent.WindowProc := FPrevious;
  inherited Destroy;
end;
procedure RoundedPath(DC: HDC; Left,Top,Right,Bottom,Radius: Double);
const ArcControl = 0.5522847498307936;
var K: Double;
  procedure Curve(X1,Y1,X2,Y2,X3,Y3: Double);
  var P: array[0..2] of TPoint;
  begin
    P[0]:=Types.Point(Round(X1),Round(Y1));
    P[1]:=Types.Point(Round(X2),Round(Y2));
    P[2]:=Types.Point(Round(X3),Round(Y3));
    PolyBezierTo(DC,P[0],3);
  end;
begin
  { Equal circular radii, as with Cocoa's rounded NSBezierPath. Construct a
    filled path instead of GDI RoundRect's inclusive stroked pixel outline. }
  Radius:=Math.Min(Radius,Math.Min(Right-Left,Bottom-Top)/2);
  K:=Radius*ArcControl;
  BeginPath(DC);
  MoveToEx(DC,Round(Left+Radius),Round(Top),nil);
  LineTo(DC,Round(Right-Radius),Round(Top));
  Curve(Right-Radius+K,Top,Right,Top+Radius-K,Right,Top+Radius);
  LineTo(DC,Round(Right),Round(Bottom-Radius));
  Curve(Right,Bottom-Radius+K,Right-Radius+K,Bottom,Right-Radius,Bottom);
  LineTo(DC,Round(Left+Radius),Round(Bottom));
  Curve(Left+Radius-K,Bottom,Left,Bottom-Radius+K,Left,Bottom-Radius);
  LineTo(DC,Round(Left),Round(Top+Radius));
  Curve(Left,Top+Radius-K,Left+Radius-K,Top,Left+Radius,Top);
  CloseFigure(DC);
  EndPath(DC);
end;
procedure TButtonPainter.Draw(Button: TButton; Data: PNMCustomDraw);
const Samples = 4;
var Canvas: TCanvas; Surface: Graphics.TBitmap;
  R: TRect; Saved, W, H: Integer; Radius,Inset: Double;
  Flags: Cardinal; Text: UnicodeString;
begin
  Saved := SaveDC(Data^.hdc);
  Canvas := TCanvas.Create;
  Surface := Graphics.TBitmap.Create;
  try
    Canvas.Handle := Data^.hdc;
    R := Data^.rc;
    W := R.Right-R.Left;H := R.Bottom-R.Top;
    if (W <= 0) or (H <= 0) then Exit;
    { GDI RoundRect has hard pixel edges. Render only the background and focus
      outline at 4x resolution, then filter down to the native button size.
      Text is drawn afterwards at native resolution so it stays sharp. }
    Surface.PixelFormat := pf24bit;
    Surface.SetSize(W*Samples,H*Samples);
    Surface.Canvas.Brush.Color := FParent.Color;
    Surface.Canvas.FillRect(0,0,Surface.Width,Surface.Height);
    Surface.Canvas.Brush.Color := ButtonFillColor(Button.Enabled,
      (Data^.uItemState and CDIS_SELECTED) <> 0,
      Button.MouseInClient);
    SelectObject(Surface.Canvas.Handle,Surface.Canvas.Brush.Handle);
    Radius := H*BUTTON_CORNER_RADIUS_RATIO*Samples;
    RoundedPath(Surface.Canvas.Handle,0,0,Surface.Width,Surface.Height,Radius);
    FillPath(Surface.Canvas.Handle);
    if Button.Enabled and ((Data^.uItemState and CDIS_FOCUS) <> 0) and
      ((SendMessage(Button.Handle,WM_QUERYUISTATE,0,0) and UISF_HIDEFOCUS) = 0) then
    begin
      Inset := H*Samples*BUTTON_FOCUS_INSET_RATIO;
      Surface.Canvas.Brush.Style := bsClear;
      Surface.Canvas.Pen.Color := BUTTON_TEXT;
      Surface.Canvas.Pen.Width := Samples;
      SelectObject(Surface.Canvas.Handle,Surface.Canvas.Pen.Handle);
      RoundedPath(Surface.Canvas.Handle,Inset,Inset,Surface.Width-Inset,
        Surface.Height-Inset,Radius*BUTTON_FOCUS_RADIUS_RATIO);
      StrokePath(Surface.Canvas.Handle);
    end;
    SetStretchBltMode(Data^.hdc,HALFTONE);
    SetBrushOrgEx(Data^.hdc,0,0,nil);
    StretchBlt(Data^.hdc,R.Left,R.Top,W,H,Surface.Canvas.Handle,
      0,0,Surface.Width,Surface.Height,SRCCOPY);
    Canvas.Font.Assign(Button.Font);
    Canvas.Font.Color := BUTTON_TEXT;
    Canvas.Brush.Style := bsClear;
    SelectObject(Data^.hdc,Button.Font.Handle);
    SetTextColor(Data^.hdc,ColorToRGB(BUTTON_TEXT));
    SetBkMode(Data^.hdc, TRANSPARENT);
    Flags := DT_CENTER or DT_VCENTER or DT_SINGLELINE;
    if (SendMessage(Button.Handle,WM_QUERYUISTATE,0,0) and UISF_HIDEACCEL) <> 0 then
      Flags := Flags or DT_HIDEPREFIX;
    Text := UTF8Decode(Button.Caption);
    Windows.DrawTextW(Canvas.Handle,PWideChar(Text),Length(Text),R,Flags);
  finally
    Surface.Free;
    Canvas.Handle := 0;
    Canvas.Free;
    RestoreDC(Data^.hdc,Saved);
  end;
end;
procedure TButtonPainter.WindowProc(var Msg: TLMessage);
var Data: PNMCustomDraw; Button: TWinControl;
begin
  { LCL sends these through the parent for the original standard control.
    Native custom draw does not reliably mark buttons with CDIS_HOT. }
  if (Msg.Msg in [CM_MOUSEENTER, CM_MOUSELEAVE]) and (Msg.LParam<>0) then
  begin
    Button:=TWinControl(Pointer(Msg.LParam));
    if (Button is TButton) and (Button.Parent=FParent) then Button.Invalidate;
  end;
  if (Msg.Msg = LM_NOTIFY) and (TLMNotify(Msg).NMHdr <> nil) and
    (TLMNotify(Msg).NMHdr^.code = NM_CUSTOMDRAW) then
  begin
    Data := PNMCustomDraw(TLMNotify(Msg).NMHdr);
    Button := FindControl(Data^.hdr.hwndFrom);
    if (Button is TButton) and (Button.Parent = FParent) and
      (Data^.dwDrawStage = CDDS_PREPAINT) then
    begin
      Draw(TButton(Button),Data);
      Msg.Result := CDRF_SKIPDEFAULT;
      Exit;
    end;
  end;
  FPrevious(Msg);
end;
procedure StyleWindowsButton(Button: TButton);
begin
  Button.Color := BUTTON_NORMAL;
  Button.Font.Color := BUTTON_TEXT;
  Button.Font.Name := 'Segoe UI Semibold';
  if Assigned(Button.Parent) and
    not Assigned(Button.Parent.FindComponent('LetsAssistButtonPainter')) then
    TButtonPainter.CreateBound(Button.Parent);
end;
end.
