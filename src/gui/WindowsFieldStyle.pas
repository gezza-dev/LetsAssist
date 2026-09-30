unit WindowsFieldStyle;
{$mode objfpc}{$H+}
interface
uses Controls;
procedure StyleWindowsField(Control: TWinControl);
implementation
uses Classes, Forms, ExtCtrls, StdCtrls, Graphics, Types, Math, Windows,
  CommCtrl, LMessages, LetsAssistTheme, WindowsButtonStyle;
type
  { Decorate the existing field panel or native control. No added editor,
    window region or hit target: input and scrollbars remain native. }
  TFieldBorder = class(TComponent)
  private
    FTarget: TWinControl;
    FPrevious: TWndMethod;
    FHandle: HWND;
    FFocused: Boolean;
    FPPI: Integer;
    procedure WindowProc(var Msg: TLMessage);
    procedure BindHandle;
    procedure Idle(Sender: TObject; var Done: Boolean);
    procedure Draw(DC: HDC; ClientOnly: Boolean = False);
  public
    constructor CreateBound(Target: TWinControl);
    destructor Destroy; override;
    procedure Refresh;
  end;

function BorderSubclass(Window: HWND; Msg: UINT; WParam: WPARAM;
  LParam: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Border: TFieldBorder; DC: HDC;
begin
  Border:=TFieldBorder(Pointer(Data));
  if Msg=WM_NCDESTROY then
  begin
    RemoveWindowSubclass(Window,SUBCLASSPROC(@BorderSubclass),Id);
    Border.FHandle:=0;
    Exit(DefSubclassProc(Window,Msg,WParam,LParam));
  end;
  Result:=DefSubclassProc(Window,Msg,WParam,LParam);
  case Msg of
    WM_PAINT,WM_NCPAINT:
      begin
        if (Msg=WM_PAINT) and (WParam<>0) then Border.Draw(HDC(WParam),True)
        else begin
          DC:=GetWindowDC(Window);
          try Border.Draw(DC);finally ReleaseDC(Window,DC);end;
        end;
      end;
    WM_PRINT: Border.Draw(HDC(WParam));
    WM_PRINTCLIENT: Border.Draw(HDC(WParam),True);
  end;
end;

constructor TFieldBorder.CreateBound(Target: TWinControl);
begin
  inherited Create(Target);
  Name:='LetsAssistFieldBorder';FTarget:=Target;
  FPrevious:=Target.WindowProc;Target.WindowProc:=@WindowProc;
  Application.AddOnIdleHandler(@Idle);
  Refresh;
end;

destructor TFieldBorder.Destroy;
begin
  Application.RemoveOnIdleHandler(@Idle);
  if FHandle<>0 then RemoveWindowSubclass(FHandle,@BorderSubclass,1);
  FTarget.WindowProc:=FPrevious;
  inherited Destroy;
end;

procedure TFieldBorder.BindHandle;
begin
  if not FTarget.HandleAllocated or (FTarget.Handle=FHandle) then Exit;
  FHandle:=FTarget.Handle;
  SetWindowSubclass(FHandle,@BorderSubclass,1,DWORD_PTR(Self));
end;

procedure TFieldBorder.WindowProc(var Msg: TLMessage);
begin
  FPrevious(Msg);BindHandle;
end;

procedure TFieldBorder.Refresh;
var Form: TCustomForm; Focus: HWND; Active: Boolean; PPI: Integer;
begin
  if csDestroying in FTarget.ComponentState then Exit;
  BindHandle;
  if FTarget is TPanel then TPanel(FTarget).BevelColor:=FTarget.Color;
  Form:=GetParentForm(FTarget);PPI:=96;
  if Assigned(Form) then PPI:=Form.PixelsPerInch;
  Focus:=GetFocus;
  Active:=(FHandle<>0) and ((Focus=FHandle) or IsChild(FHandle,Focus)) and
    Assigned(Form) and (GetForegroundWindow=Form.Handle);
  if (Active<>FFocused) or (PPI<>FPPI) then
  begin
    FFocused:=Active;FPPI:=PPI;
    if FHandle<>0 then RedrawWindow(FHandle,nil,0,RDW_INVALIDATE or RDW_FRAME);
  end;
end;

procedure TFieldBorder.Idle(Sender: TObject; var Done: Boolean);
begin Refresh;end;

procedure TFieldBorder.Draw(DC: HDC; ClientOnly: Boolean);
const Samples=4;
var Bounds: TRect; Origin,ClipOrigin: TPoint; W,H,Stroke,Erase,Tile,I,Saved: Integer;
  Radius: Double; Border,Outside: TColor; Canvas: TCanvas; Interior: HRGN;
  Surface: Graphics.TBitmap; Corners: array[0..3] of TPoint;
begin
  if (DC=0) or not GetWindowRect(FHandle,Bounds) then Exit;
  W:=Bounds.Width;H:=Bounds.Height;
  if (W<8) or (H<8) then Exit;
  Origin:=Types.Point(0,0);ClientToScreen(FHandle,Origin);
  Stroke:=Max(1,Round(FPPI/96));
  Erase:=Max(Stroke,Max(Origin.X-Bounds.Left,Origin.Y-Bounds.Top));
  if FTarget is TComboBox then Erase:=Max(Erase,2);
  Radius:=FIELD_CORNER_RADIUS*FPPI/96;
  Tile:=Min(Min(W,H) div 2,Ceil(Radius)+Erase+1);
  Border:=THEME_FIELD_BORDER;
  if FFocused then Border:=FIELD_FOCUS_COLOR;
  Outside:=FTarget.Color;
  if Assigned(FTarget.Parent) then Outside:=FTarget.Parent.Color;
  if (FTarget is TComboBox) and (FTarget.Parent is TPanel) and
    (Pos('Field',FTarget.Parent.Name)>0) and Assigned(FTarget.Parent.Parent) then
    Outside:=FTarget.Parent.Parent.Color;
  Saved:=SaveDC(DC);Canvas:=TCanvas.Create;Surface:=Graphics.TBitmap.Create;
  try
    if ClientOnly then OffsetViewportOrgEx(DC,Bounds.Left-Origin.X,Bounds.Top-Origin.Y,nil);
    Canvas.Handle:=DC;
    { Erase the old square edge only; never repaint the editor or scrollbar. }
    Canvas.Brush.Color:=FTarget.Color;
    Canvas.FillRect(0,0,W,Erase);Canvas.FillRect(0,H-Erase,W,H);
    Canvas.FillRect(0,Erase,Erase,H-Erase);Canvas.FillRect(W-Erase,Erase,W,H-Erase);
    Canvas.Brush.Color:=Border;
    Canvas.FillRect(0,0,W,Stroke);Canvas.FillRect(0,H-Stroke,W,H);
    Canvas.FillRect(0,Stroke,Stroke,H-Stroke);Canvas.FillRect(W-Stroke,Stroke,W,H-Stroke);
    Interior:=CreateRoundRectRgn(Stroke+1,Stroke+1,W-Stroke,H-Stroke,
      Max(0,Round(2*(Radius-Stroke-1))),Max(0,Round(2*(Radius-Stroke-1))));
    ClipOrigin:=Types.Point(0,0);LPtoDP(DC,ClipOrigin,1);
    OffsetRgn(Interior,ClipOrigin.X,ClipOrigin.Y);
    try ExtSelectClipRgn(DC,Interior,RGN_DIFF);finally DeleteObject(Interior);end;
    { Filter four tiny corner tiles, not a supersampled copy of a large memo. }
    Surface.PixelFormat:=pf24bit;Surface.SetSize(Tile*Samples,Tile*Samples);
    Corners[0]:=Types.Point(0,0);Corners[1]:=Types.Point(W-Tile,0);
    Corners[2]:=Types.Point(0,H-Tile);Corners[3]:=Types.Point(W-Tile,H-Tile);
    SetStretchBltMode(DC,HALFTONE);SetBrushOrgEx(DC,0,0,nil);
    for I:=0 to 3 do
    begin
      SetViewportOrgEx(Surface.Canvas.Handle,0,0,nil);
      Surface.Canvas.Brush.Color:=Outside;
      Surface.Canvas.FillRect(0,0,Surface.Width,Surface.Height);
      SetViewportOrgEx(Surface.Canvas.Handle,-Corners[I].X*Samples,-Corners[I].Y*Samples,nil);
      Surface.Canvas.Brush.Color:=Border;
      SelectObject(Surface.Canvas.Handle,Surface.Canvas.Brush.Handle);
      RoundedPath(Surface.Canvas.Handle,0,0,W*Samples,H*Samples,Radius*Samples);
      FillPath(Surface.Canvas.Handle);
      Surface.Canvas.Brush.Color:=FTarget.Color;
      SelectObject(Surface.Canvas.Handle,Surface.Canvas.Brush.Handle);
      RoundedPath(Surface.Canvas.Handle,Stroke*Samples,Stroke*Samples,
        (W-Stroke)*Samples,(H-Stroke)*Samples,Math.Max(0,Radius-Stroke)*Samples);
      FillPath(Surface.Canvas.Handle);
      SetViewportOrgEx(Surface.Canvas.Handle,0,0,nil);
      StretchBlt(DC,Corners[I].X,Corners[I].Y,Tile,Tile,Surface.Canvas.Handle,
        0,0,Surface.Width,Surface.Height,SRCCOPY);
    end;
  finally
    Surface.Free;Canvas.Handle:=0;Canvas.Free;RestoreDC(DC,Saved);
  end;
end;

procedure StyleWindowsField(Control: TWinControl);
var Target: TWinControl; Border: TFieldBorder;
begin
  Target:=Control;
  if not (Control is TComboBox) and (Control.Parent is TPanel) and
    (Pos('Field',Control.Parent.Name)>0) then
    Target:=Control.Parent
  else if (Control is TEdit) and (TEdit(Control).BorderStyle=bsNone) then Exit;
  if (Control is TMemo) and (TMemo(Control).BorderStyle=bsNone) then Exit;
  Border:=TFieldBorder(Target.FindComponent('LetsAssistFieldBorder'));
  if Border=nil then Border:=TFieldBorder.CreateBound(Target);
  Border.Refresh;
end;
end.
