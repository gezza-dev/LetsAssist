unit LetsAssistTheme;

{$mode objfpc}{$H+}

interface

uses
  Graphics, Classes, StdCtrls, Controls;

type
  TThemeComboBox = class(TComboBox)
  private
    FUpdatingMetrics: Boolean;
    procedure UpdateItemMetrics;
  protected
    procedure FontChanged(Sender: TObject); override;
    procedure InitializeWnd; override;
    procedure ChangeScale(Multiplier, Divider: Integer); override;
    procedure DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
      const AXProportion, AYProportion: Double); override;
  end;

{ The colours the application is painted in, in one place.

  A remote-assistance window is open for as long as somebody needs help, often
  in the evening and often beside the bright rectangle of somebody else's
  desktop. A sheet of white is the wrong thing to sit next to for an hour, and
  it was what this had.

  Dark, and deliberately not black: a very dark grey scatters far less light
  than white while keeping enough contrast for text, and it does not produce
  the halo that pure white text on pure black does. The text is likewise not
  pure white, for the same reason.

  One unit, so that the day this becomes a choice rather than a decision -
  a light scheme for a bright office, the system's own colours on a platform
  that has them - there is one place to change and nothing to hunt for.

  What this cannot reach is worth knowing. Windows draws a themed button
  itself and ignores the colour it is given, so buttons keep the shade the
  system paints them; the same is true of the scroll bars inside a page.
  Setting a colour they will not honour would only produce a window that is
  dark in some places and pale in others by accident rather than by
  intention. }

const
  { The window behind everything. }
  THEME_WINDOW = TColor($1F1B18);
  { A page or a panel sitting on the window. Slightly lighter, so that an
    edge is visible without a line being drawn for it. }
  THEME_SURFACE = TColor($2A2522);
  { The header and the status strip, which frame the page rather than being
    part of it. }
  THEME_CHROME = TColor($171412);
  { Ordinary text. Not white: a lower contrast is easier to sit in front of,
    and this is still far above what is legible. }
  THEME_TEXT = TColor($DCD8D4);
  { Text that is present but not the point - hints, explanations, the status
    line when it has nothing to say. }
  THEME_MUTED = TColor($A09A94);
  { What can be clicked through: the copy link, and anything else that behaves
    like it. }
  THEME_LINK = TColor($E0A868);
  { Where something is typed or read back. }
  THEME_FIELD = TColor($332D29);
  { The nine digits and the password, which are the two things on the home
    page a person actually reads off the screen. }
  THEME_PROMINENT = TColor($F0ECE8);

{ Paints a control and everything under it. Applied after a page is built, so
  that a control added later is not left behind. }
procedure ApplyTheme(AControl: TObject);

implementation

uses
  Windows,
  ExtCtrls,
  Forms;

procedure TThemeComboBox.UpdateItemMetrics;
var
  H: Integer;
  NativeBounds: TRect;
begin
  if FUpdatingMetrics or not HandleAllocated then Exit;
  FUpdatingMetrics := True;
  try
    Canvas.Font.Assign(Font);
    H := Canvas.TextHeight('Ag');
    H := H + (H div 4) + 4;
    if ItemHeight <> H then ItemHeight := H;
    { Reapply both native metrics even when the cached LCL item height is
      unchanged: a recreated handle can have a different selection height. }
    SendMessage(Handle, CB_SETITEMHEIGHT, WPARAM(-1), H);
    SendMessage(Handle, CB_SETITEMHEIGHT, 0, H);
    { CB_SETITEMHEIGHT can resize the native selected field without updating
      the LCL bounds used by sibling anchors. Publish its actual outer height
      so text anchored underneath starts below the visible control. }
    if GetWindowRect(Handle, NativeBounds) then
    begin
      H := NativeBounds.Bottom - NativeBounds.Top;
      Constraints.SetInterfaceConstraints(0, H, 0, H);
      Height := H;
    end;
    InvalidatePreferredSize;
    AdjustSize;
  finally
    FUpdatingMetrics := False;
  end;
end;

procedure TThemeComboBox.FontChanged(Sender: TObject);
begin
  inherited FontChanged(Sender);
  UpdateItemMetrics;
end;

procedure TThemeComboBox.InitializeWnd;
begin
  inherited InitializeWnd;
  UpdateItemMetrics;
end;

procedure TThemeComboBox.ChangeScale(Multiplier, Divider: Integer);
begin
  inherited ChangeScale(Multiplier, Divider);
  UpdateItemMetrics;
end;

procedure TThemeComboBox.DoAutoAdjustLayout(
  const AMode: TLayoutAdjustmentPolicy;
  const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  UpdateItemMetrics;
end;

procedure ApplyTheme(AControl: TObject);
var
  Chosen: Integer;
  Container: TWinControl;
  Index: Integer;
begin
  { Ordered from the most specific to the least: a TEdit is a TWinControl and
    would otherwise be painted as a panel. }
  if AControl is TEdit then
  begin
    TEdit(AControl).Color := THEME_FIELD;
    TEdit(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TMemo then
  begin
    TMemo(AControl).Color := THEME_FIELD;
    TMemo(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TListBox then
  begin
    TListBox(AControl).Color := THEME_SURFACE;
    TListBox(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TComboBox then
  begin
    { Drawn by this application rather than by the system.

      A themed drop-down list is painted by Windows, which ignores the colour
      it is given exactly as a button does - and a white rectangle in the
      middle of a dark page is the one thing this whole unit exists to remove.
      Owner-draw hands the painting to the LCL, which uses the control's own
      colour and font. The selected index is put back afterwards: changing the
      style recreates the handle. }
    if TComboBox(AControl).Style = csDropDownList then
    begin
      Chosen := TComboBox(AControl).ItemIndex;
      TComboBox(AControl).Style := csOwnerDrawFixed;
      TComboBox(AControl).ItemIndex := Chosen;
    end;
    TComboBox(AControl).Color := THEME_FIELD;
    TComboBox(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TCheckBox then
    TCheckBox(AControl).Font.Color := THEME_TEXT
  else if AControl is TLabel then
  begin
    { Everything except a label already painted in one of this unit's own
      colours, which is how a deliberate one - the copy link - keeps what it
      was given.

      Written the other way round at first, as "only a label still set to
      clWindowText", and the LCL does not leave them all at that value: the
      page titles came out black on a dark panel, which is invisible rather
      than merely wrong. Naming what to keep is safer than trying to name
      everything to change. }
    if (TLabel(AControl).Font.Color <> THEME_LINK) and
      (TLabel(AControl).Font.Color <> THEME_MUTED) then
      TLabel(AControl).Font.Color := THEME_TEXT;
  end
  else if AControl is TScrollBox then
  begin
    TScrollBox(AControl).Color := THEME_SURFACE;
    TScrollBox(AControl).ParentColor := False;
  end
  else if AControl is TPanel then
  begin
    { A panel that was already given the chrome colour keeps it: the header
      and the status strip are meant to be darker than the page. }
    if TPanel(AControl).Color <> THEME_CHROME then
      TPanel(AControl).Color := THEME_SURFACE;
    TPanel(AControl).Font.Color := THEME_TEXT;
    TPanel(AControl).ParentColor := False;
  end
  else if AControl is TCustomForm then
  begin
    TCustomForm(AControl).Color := THEME_WINDOW;
    TCustomForm(AControl).Font.Color := THEME_TEXT;
  end;

  if AControl is TWinControl then
  begin
    Container := TWinControl(AControl);
    for Index := 0 to Container.ControlCount - 1 do
      ApplyTheme(Container.Controls[Index]);
  end;
end;

initialization
  Classes.RegisterClass(TThemeComboBox);
end.
