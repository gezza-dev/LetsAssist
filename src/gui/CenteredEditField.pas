unit CenteredEditField;

{$mode objfpc}{$H+}

interface

uses Classes, Controls, Graphics, StdCtrls;

const
  CENTERED_FIELD_FONT_HEIGHT = -19;

type
  { Keep a native single-line edit at its preferred text height, centered in
    the larger visual field. Windows otherwise top-aligns text in tall edits. }
  TCenteredEditField = class(TCustomControl)
  private
    FEdit: TEdit;
    FUpdatingLayout: Boolean;
    procedure UpdateEditLayout;
    procedure EditResized(Sender: TObject);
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
    property Edit: TEdit read FEdit;
  end;

implementation

uses LetsAssistTheme, ShellMetrics;

constructor TCenteredEditField.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Width := 280;
  Height := SHELL_ENTRY_HEIGHT;
  TabStop := False;
  FEdit := TEdit.Create(Self);
  FEdit.Parent := Self;
  FEdit.BorderStyle := bsNone;
  FEdit.AutoSize := True;
  FEdit.Alignment := taCenter;
  FEdit.Color := THEME_FIELD;
  FEdit.OnResize := @EditResized;
  UpdateEditLayout;
end;

procedure TCenteredEditField.SetParent(NewParent: TWinControl);
begin
  inherited SetParent(NewParent);
  if Assigned(NewParent) and Assigned(FEdit) then
  begin
    { Match the original direct TEdit: inherit the real parent font and its
      PixelsPerInch first, then select the entry height. Choosing a font on
      this wrapper before parenting froze the inner edit at 96 font PPI. }
    FEdit.ParentFont := True;
    FEdit.Font.Height := CENTERED_FIELD_FONT_HEIGHT;
    UpdateEditLayout;
  end;
end;

procedure TCenteredEditField.UpdateEditLayout;
var W, H, Inset: Integer;
begin
  if FUpdatingLayout or not Assigned(FEdit) then Exit;
  FUpdatingLayout := True;
  try
    W := 0;
    H := 0;
    FEdit.GetPreferredSize(W, H);
    if H <= 0 then H := FEdit.Height;
    Inset := 8;
    FEdit.SetBounds(Inset, (ClientHeight - H) div 2,
      ClientWidth - 2 * Inset, H);
  finally
    FUpdatingLayout := False;
  end;
end;

procedure TCenteredEditField.EditResized(Sender: TObject);
begin
  UpdateEditLayout;
end;

procedure TCenteredEditField.Resize;
begin
  inherited Resize;
  UpdateEditLayout;
end;

procedure TCenteredEditField.FontChanged(Sender: TObject);
begin
  inherited FontChanged(Sender);
  UpdateEditLayout;
end;

procedure TCenteredEditField.DoAutoAdjustLayout(
  const AMode: TLayoutAdjustmentPolicy;
  const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  UpdateEditLayout;
end;

procedure TCenteredEditField.Paint;
begin
  Canvas.Brush.Color := THEME_FIELD;
  Canvas.Pen.Color := clGray;
  Canvas.Rectangle(ClientRect);
end;

procedure TCenteredEditField.MouseDown(Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button = mbLeft) and FEdit.CanFocus then FEdit.SetFocus;
end;

end.
