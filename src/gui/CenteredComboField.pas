unit CenteredComboField;

{$mode objfpc}{$H+}

interface

uses Classes, Controls, Graphics, StdCtrls, LetsAssistTheme, CenteredEditField;

const
  RECENT_TARGET_DROPDOWN_COUNT = 10;

type
  { Keep a native single-line edit at its preferred text height, centered in
    the larger visual field. Windows otherwise top-aligns text in tall edits. }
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

uses ShellMetrics;

constructor TCenteredComboField.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Width := 280;
  Height := SHELL_ENTRY_HEIGHT;
  TabStop := False;
  FCombo := TComboBox.Create(Self);
  FCombo.Parent := Self;
  FCombo.BorderStyle := bsNone;
  FCombo.AutoSize := True;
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
var W, H, Inset: Integer;
begin
  if FUpdatingLayout or not Assigned(FCombo) then Exit;
  FUpdatingLayout := True;
  try
    W := 0;
    H := 0;
    FCombo.GetPreferredSize(W, H);
    if H <= 0 then H := FCombo.Height;
    Inset := 2;
    FCombo.SetBounds(Inset, (ClientHeight - H) div 2,
      ClientWidth - 2 * Inset, H);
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
