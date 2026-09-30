unit WindowsTextHintStyle;
{$mode objfpc}{$H+}
interface
uses Controls, Graphics;
procedure StyleWindowsTextHint(Control: TWinControl; Dark: Boolean; Color: TColor);
implementation
uses Classes, StdCtrls, Types, Windows, CommCtrl, LMessages;
type
  { Windows exposes cue-banner text, but no per-control cue color. Paint only
    that text in dark mode; keep the native edit, caret and actual value. }
  TTextHintPainter = class(TComponent)
  private
    FControl: TWinControl;
    FPrevious: TWndMethod;
    FEdit: HWND;
    FDark: Boolean;
    FColor: TColor;
    procedure WindowProc(var Msg: TLMessage);
    procedure BindHandle;
    procedure PaintHint(DC: HDC);
  public
    constructor CreateBound(Control: TWinControl);
    destructor Destroy; override;
    procedure Apply(Dark: Boolean; Color: TColor);
  end;

function HintSubclass(Window: HWND; Msg: UINT; WParam: WPARAM;
  LParam: LPARAM; Id: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Painter: TTextHintPainter; DC: HDC;
begin
  Painter := TTextHintPainter(Pointer(Data));
  if Msg=WM_NCDESTROY then
  begin
    RemoveWindowSubclass(Window,SUBCLASSPROC(@HintSubclass),Id);
    Painter.FEdit:=0;
    Exit(DefSubclassProc(Window,Msg,WParam,LParam));
  end;
  Result:=DefSubclassProc(Window,Msg,WParam,LParam);
  if Painter.FDark then
    case Msg of
      WM_PAINT:
        begin
          DC:=GetDC(Window);
          try Painter.PaintHint(DC);finally ReleaseDC(Window,DC);end;
        end;
      WM_PRINT,WM_PRINTCLIENT: Painter.PaintHint(HDC(WParam));
    end;
end;

constructor TTextHintPainter.CreateBound(Control: TWinControl);
begin
  inherited Create(Control);
  Name:='LetsAssistTextHintPainter';
  FControl:=Control;FPrevious:=Control.WindowProc;
  Control.WindowProc:=@WindowProc;
end;

destructor TTextHintPainter.Destroy;
begin
  if FEdit<>0 then RemoveWindowSubclass(FEdit,@HintSubclass,1);
  FControl.WindowProc:=FPrevious;
  inherited Destroy;
end;

procedure TTextHintPainter.BindHandle;
var Edit: HWND; Info: TComboBoxInfo;
begin
  if not FControl.HandleAllocated then Exit;
  Edit:=FControl.Handle;
  if FControl is TComboBox then
  begin
    if not (TComboBox(FControl).Style in [csDropDown,csSimple]) then Exit;
    FillChar(Info,SizeOf(Info),0);Info.cbSize:=SizeOf(Info);
    if not GetComboBoxInfo(Edit,@Info) then Exit;
    Edit:=Info.hwndItem;
  end;
  if (Edit=0) or (Edit=FEdit) then Exit;
  FEdit:=Edit;
  SetWindowSubclass(FEdit,@HintSubclass,1,DWORD_PTR(Self));
end;

procedure TTextHintPainter.Apply(Dark: Boolean; Color: TColor);
begin
  FDark:=Dark;FColor:=Color;BindHandle;
  if FEdit<>0 then InvalidateRect(FEdit,nil,True);
end;

procedure TTextHintPainter.WindowProc(var Msg: TLMessage);
begin
  FPrevious(Msg);BindHandle;
end;

procedure TTextHintPainter.PaintHint(DC: HDC);
var Text: UnicodeString; Canvas: TCanvas; R: TRect;
  Flags: UINT; Style: PtrInt; Saved: Integer;
begin
  if (DC=0) or (GetWindowTextLengthW(FEdit)<>0) then Exit;
  if FControl is TEdit then Text:=UTF8Decode(TEdit(FControl).TextHint)
  else Text:=UTF8Decode(TComboBox(FControl).TextHint);
  if Text='' then Exit;
  Saved:=SaveDC(DC);Canvas:=TCanvas.Create;
  try
    Canvas.Handle:=DC;
    SendMessage(FEdit,EM_GETRECT,0,LPARAM(@R));
    Canvas.Brush.Color:=FControl.Color;
    Canvas.FillRect(R);
    SelectObject(DC,SendMessage(FEdit,WM_GETFONT,0,0));
    SetTextColor(DC,ColorToRGB(FColor));SetBkMode(DC,TRANSPARENT);
    Flags:=DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS;
    Style:=GetWindowLongPtr(FEdit,GWL_STYLE);
    if (Style and ES_CENTER)<>0 then Flags:=Flags or DT_CENTER
    else if (Style and ES_RIGHT)<>0 then Flags:=Flags or DT_RIGHT;
    if (GetWindowLongPtr(FEdit,GWL_EXSTYLE) and WS_EX_RTLREADING)<>0 then
      Flags:=Flags or DT_RTLREADING;
    DrawTextW(DC,PWideChar(Text),Length(Text),R,Flags);
  finally Canvas.Handle:=0;Canvas.Free;RestoreDC(DC,Saved);end;
end;

procedure StyleWindowsTextHint(Control: TWinControl; Dark: Boolean; Color: TColor);
var Painter: TTextHintPainter;
begin
  Painter:=TTextHintPainter(Control.FindComponent('LetsAssistTextHintPainter'));
  if Painter=nil then Painter:=TTextHintPainter.CreateBound(Control);
  Painter.Apply(Dark,Color);
end;
end.
