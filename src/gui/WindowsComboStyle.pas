unit WindowsComboStyle;
{$mode objfpc}{$H+}
interface
uses StdCtrls;
procedure StyleWindowsCombo(Combo: TComboBox; Dark: Boolean);
implementation
uses Classes, Controls, Graphics, Types, Math, Windows, CommCtrl, UxTheme,
  LMessages;
type
  { Keep the standard LFM combo, edit, popup, keyboard and accessibility.
    Only its dark Windows chrome and popup background need an adapter. }
  TComboPainter = class(TComponent)
  private
    FCombo: TComboBox;
    FPrevious: TWndMethod;
    FHandle: HWND;
    FBrush: HBRUSH;
    FDark: Boolean;
    procedure WindowProc(var Msg: TLMessage);
    procedure BindHandle;
    procedure PaintArrow(DC: HDC);
  public
    constructor CreateBound(Combo: TComboBox);
    destructor Destroy; override;
    procedure Apply(Dark: Boolean);
  end;

function ComboSubclass(Window: HWND; Msg: UINT; WParam: WPARAM;
  LParam: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Painter: TComboPainter; DC: HDC;
begin
  Painter := TComboPainter(Pointer(Data));
  if Painter.FDark and (Msg = WM_CTLCOLORLISTBOX) then
  begin
    SetTextColor(HDC(WParam), ColorToRGB(Painter.FCombo.Font.Color));
    SetBkColor(HDC(WParam), ColorToRGB(Painter.FCombo.Color));
    Exit(LRESULT(Painter.FBrush));
  end;
  if Msg = WM_NCDESTROY then
  begin
    RemoveWindowSubclass(Window, SUBCLASSPROC(@ComboSubclass), Id);
    Painter.FHandle := 0;
    Exit(DefSubclassProc(Window, Msg, WParam, LParam));
  end;
  Result := DefSubclassProc(Window, Msg, WParam, LParam);
  if Painter.FDark then
    case Msg of
      WM_PAINT:
        begin
          DC := GetDC(Window);
          try Painter.PaintArrow(DC); finally ReleaseDC(Window, DC); end;
        end;
      WM_PRINT, WM_PRINTCLIENT: Painter.PaintArrow(HDC(WParam));
    end;
end;

constructor TComboPainter.CreateBound(Combo: TComboBox);
begin
  inherited Create(Combo);
  Name := 'LetsAssistComboPainter';
  FCombo := Combo;
  FPrevious := Combo.WindowProc;
  Combo.WindowProc := @WindowProc;
end;

destructor TComboPainter.Destroy;
begin
  if FHandle <> 0 then RemoveWindowSubclass(FHandle, @ComboSubclass, 1);
  FCombo.WindowProc := FPrevious;
  if FBrush <> 0 then DeleteObject(FBrush);
  inherited Destroy;
end;

procedure TComboPainter.BindHandle;
begin
  if not FCombo.HandleAllocated or (FHandle = FCombo.Handle) then Exit;
  FHandle := FCombo.Handle;
  SetWindowSubclass(FHandle, @ComboSubclass, 1, DWORD_PTR(Self));
  if FDark then SetWindowTheme(FHandle, '', '')
  else SetWindowTheme(FHandle, nil, nil);
end;

procedure TComboPainter.Apply(Dark: Boolean);
begin
  FDark := Dark;
  if FBrush <> 0 then DeleteObject(FBrush);
  FBrush := CreateSolidBrush(ColorToRGB(FCombo.Color));
  BindHandle;
  if FHandle <> 0 then
  begin
    if Dark then SetWindowTheme(FHandle, '', '')
    else SetWindowTheme(FHandle, nil, nil);
    RedrawWindow(FHandle, nil, 0, RDW_INVALIDATE or RDW_FRAME or RDW_ALLCHILDREN);
  end;
end;

procedure TComboPainter.WindowProc(var Msg: TLMessage);
begin
  FPrevious(Msg);
  BindHandle;
end;

procedure TComboPainter.PaintArrow(DC: HDC);
var Info: TComboBoxInfo; Canvas: TCanvas; R: TRect;
  X, Y, Size, Saved: Integer; Points: array[0..2] of TPoint;
begin
  if DC = 0 then Exit;
  FillChar(Info, SizeOf(Info), 0); Info.cbSize := SizeOf(Info);
  if not GetComboBoxInfo(FHandle, @Info) then Exit;
  Saved := SaveDC(DC); Canvas := TCanvas.Create;
  try
    Canvas.Handle := DC;
    Canvas.Brush.Color := FCombo.Color;
    R := Info.rcButton;
    Canvas.FillRect(R);
    X := (R.Left + R.Right) div 2; Y := (R.Top + R.Bottom) div 2;
    Size := Max(3, Min(R.Width, R.Height) div 5);
    Points[0] := Types.Point(X-Size, Y-Size div 2);
    Points[1] := Types.Point(X+Size, Y-Size div 2);
    Points[2] := Types.Point(X, Y+Size div 2+1);
    Canvas.Brush.Color := FCombo.Font.Color;
    if not FCombo.Enabled then Canvas.Brush.Color := clGray;
    Canvas.Pen.Color := Canvas.Brush.Color;
    Canvas.Polygon(Points);
  finally
    Canvas.Handle := 0; Canvas.Free; RestoreDC(DC, Saved);
  end;
end;

procedure StyleWindowsCombo(Combo: TComboBox; Dark: Boolean);
var Painter: TComboPainter;
begin
  Painter := TComboPainter(Combo.FindComponent('LetsAssistComboPainter'));
  if Painter = nil then Painter := TComboPainter.CreateBound(Combo);
  Painter.Apply(Dark);
end;
end.
