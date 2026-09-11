unit CenteredComboField;

{$mode objfpc}{$H+}

interface

uses Classes, Controls, Graphics, StdCtrls, LMessages, LetsAssistTheme, CenteredEditField;

const
  RECENT_TARGET_DROPDOWN_COUNT = 10;

type
  { The native combo occupies the entire field, including its drop-down button. }
  TCenteredComboField = class(TCustomControl)
  private
    FCombo: TComboBox;
    FUpdatingLayout: Boolean;
    procedure UpdateComboLayout;
    procedure ComboResized(Sender: TObject);
  protected
    procedure SetParent(NewParent: TWinControl); override;
    procedure Paint; override;
    procedure Resize; override;
    procedure FontChanged(Sender: TObject); override;
    procedure DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
      const AXProportion, AYProportion: Double); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    property Combo: TComboBox read FCombo;
  end;

implementation

uses Types, ShellMetrics {$IFDEF WINDOWS}, Windows{$ENDIF};

type
  TFieldComboBox = class(TComboBox)
  private
    {$IFDEF WINDOWS}
    procedure PaintEditPadding(ADC: HDC);
    {$ENDIF}
  protected
    procedure InitializeWnd; override;
    procedure WndProc(var Message: TLMessage); override;
  end;

{$IFDEF WINDOWS}
procedure TFieldComboBox.PaintEditPadding(ADC: HDC);
var
  Info: TComboBoxInfo;
  EditRect, Area: TRect;
  Background: HBRUSH;
  SavedDC, Border: Integer;
begin
  if ADC = 0 then Exit;
  FillChar(Info, SizeOf(Info), 0);
  Info.cbSize := SizeOf(Info);
  if not GetComboBoxInfo(Handle, @Info) or
    not GetWindowRect(Info.hwndItem, EditRect) then Exit;
  MapWindowPoints(0, Handle, EditRect, 2);
  { The themed native combo paints exposed space around the shortened EDIT
    white. Fill only that space, keeping the left border's thickness on all
    sides and leaving the native edit and arrow untouched. }
  Border := Info.rcItem.Left;
  Area := Types.Rect(Border, Border, Info.rcItem.Right, ClientHeight - Border);
  SavedDC := SaveDC(ADC);
  Background := CreateSolidBrush(ColorToRGB(Color));
  try
    ExcludeClipRect(ADC, EditRect.Left, EditRect.Top, EditRect.Right, EditRect.Bottom);
    Windows.FillRect(ADC, Area, Background);
  finally
    DeleteObject(Background);
    RestoreDC(ADC, SavedDC);
  end;
end;
{$ENDIF}

procedure TFieldComboBox.WndProc(var Message: TLMessage);
{$IFDEF WINDOWS}
var DC: HDC;
{$ENDIF}
begin
  inherited WndProc(Message);
  {$IFDEF WINDOWS}
  if Message.Msg = LM_PAINT then
  begin
    DC := TLMPaint(Message).DC;
    if DC <> 0 then PaintEditPadding(DC)
    else
    begin
      DC := GetDC(Handle);
      try PaintEditPadding(DC);
      finally ReleaseDC(Handle, DC); end;
    end;
  end;
  {$ENDIF}
  if ((Message.Msg = LM_SETFONT) or (Message.Msg = LM_SIZE)) and (Parent is TCenteredComboField) then
    TCenteredComboField(Parent).UpdateComboLayout;
end;

procedure TFieldComboBox.InitializeWnd;
begin
  inherited InitializeWnd;
  if Parent is TCenteredComboField then
    TCenteredComboField(Parent).UpdateComboLayout;
end;

constructor TCenteredComboField.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Width := 280;
  Height := SHELL_ENTRY_HEIGHT;
  TabStop := False;
  FCombo := TFieldComboBox.Create(Self);
  FCombo.Parent := Self;
  FCombo.BorderStyle := bsSingle;
  FCombo.AutoSize := False;
  FCombo.Style := csDropDown;
  FCombo.AutoComplete := False;
  FCombo.DropDownCount := RECENT_TARGET_DROPDOWN_COUNT;
  FCombo.Color := THEME_FIELD;
  FCombo.OnResize := @ComboResized;
  UpdateComboLayout;
end;

procedure TCenteredComboField.SetParent(NewParent: TWinControl);
begin
  inherited SetParent(NewParent);
  if Assigned(NewParent) and Assigned(FCombo) then
  begin
    { Match the original direct TEdit: inherit the real parent font and its
      PixelsPerInch first, then select the entry height. Choosing a font on
      this wrapper before parenting froze the inner edit at 96 font PPI. }
    FCombo.ParentFont := True;
    FCombo.Font.Height := CENTERED_FIELD_FONT_HEIGHT;
    UpdateComboLayout;
  end;
end;

procedure TCenteredComboField.UpdateComboLayout;
{$IFDEF WINDOWS}
var
  NativeBounds: TRect;
  Info: TComboBoxInfo;
  TextMetrics: TTextMetric;
  DC: HDC;
  PreviousFont: HGDIOBJ;
  EditHeight: Integer;
  EditStyle: PtrInt;
  SelectionHeight, Delta: Integer;
{$ENDIF}
begin
  if FUpdatingLayout or not Assigned(FCombo) then Exit;
  FUpdatingLayout := True;
  try
    {$IFDEF WINDOWS}
    if FCombo.HandleAllocated then
    begin
      { Win32 derives the closed combo height from its selection item, ignoring
        ordinary height requests. Measure its actual chrome instead of assuming
        a fixed border thickness at every DPI. Popup rows keep their font size. }
      if GetWindowRect(FCombo.Handle, NativeBounds) then
      begin
        Delta := ClientHeight - (NativeBounds.Bottom - NativeBounds.Top);
        SelectionHeight := SendMessage(FCombo.Handle, CB_GETITEMHEIGHT,
          WPARAM(-1), 0) + Delta;
        if (Delta <> 0) and (SelectionHeight > 0) then
          SendMessage(FCombo.Handle, CB_SETITEMHEIGHT, WPARAM(-1), SelectionHeight);
      end;
      FCombo.Constraints.SetInterfaceConstraints(0, ClientHeight, 0, ClientHeight);
    end;
    {$ENDIF}
    FCombo.SetBounds(0, 0, ClientWidth, ClientHeight);
    {$IFDEF WINDOWS}
    if FCombo.HandleAllocated then
    begin
      { A tall selection item also stretches the embedded single-line EDIT,
        whose text stays top-aligned. Keep that edit at one text line and
        center it independently of the full-height combo and arrow button. }
      FillChar(Info, SizeOf(Info), 0);
      Info.cbSize := SizeOf(Info);
      if GetComboBoxInfo(FCombo.Handle, @Info) and (Info.hwndItem <> 0) then
      begin
        { The combo has no LCL Alignment property; center its native edit
          without changing the dropdown list or replacing the editable field. }
        EditStyle := GetWindowLongPtr(Info.hwndItem, GWL_STYLE);
        if (EditStyle and (ES_CENTER or ES_RIGHT)) <> ES_CENTER then
        begin
          SetWindowLongPtr(Info.hwndItem, GWL_STYLE,
            (EditStyle and not PtrInt(ES_CENTER or ES_RIGHT)) or ES_CENTER);
          SetWindowPos(Info.hwndItem, 0, 0, 0, 0, 0,
            SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
          Windows.InvalidateRect(Info.hwndItem, nil, True);
        end;
        DC := GetDC(Info.hwndItem);
        if DC <> 0 then
        try
          PreviousFont := SelectObject(DC, SendMessage(Info.hwndItem, WM_GETFONT, 0, 0));
          try
            if GetTextMetrics(DC, TextMetrics) then
            begin
              EditHeight := TextMetrics.tmHeight;
              SetWindowPos(Info.hwndItem, 0, Info.rcItem.Left,
                (ClientHeight - EditHeight) div 2,
                Info.rcItem.Right - Info.rcItem.Left, EditHeight,
                SWP_NOZORDER or SWP_NOACTIVATE);
            end;
          finally
            SelectObject(DC, PreviousFont);
          end;
        finally
          ReleaseDC(Info.hwndItem, DC);
        end;
      end;
    end;
    {$ENDIF}
  finally
    FUpdatingLayout := False;
  end;
end;

procedure TCenteredComboField.ComboResized(Sender: TObject);
begin
  UpdateComboLayout;
end;

procedure TCenteredComboField.Resize;
begin
  inherited Resize;
  UpdateComboLayout;
end;

procedure TCenteredComboField.FontChanged(Sender: TObject);
begin
  inherited FontChanged(Sender);
  UpdateComboLayout;
end;

procedure TCenteredComboField.DoAutoAdjustLayout(
  const AMode: TLayoutAdjustmentPolicy;
  const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  UpdateComboLayout;
end;

procedure TCenteredComboField.Paint;
begin
  Canvas.Brush.Color := THEME_FIELD;
  Canvas.Pen.Color := clGray;
  Canvas.Rectangle(ClientRect);
end;

procedure TCenteredComboField.MouseDown(Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button = mbLeft) and FCombo.CanFocus then FCombo.SetFocus;
end;

end.
