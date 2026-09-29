unit GuiButtonPalette;
{$mode objfpc}{$H+}
interface
uses Graphics;
const
  BUTTON_TEXT = clWhite;
  BUTTON_NORMAL: TColor = $BD731F;
  BUTTON_PRESSED: TColor = $995914;
  BUTTON_DISABLED: TColor = $A38F78;
  BUTTON_CORNER_RADIUS_RATIO = 0.15;
  BUTTON_FOCUS_RADIUS_RATIO = 0.65;
  BUTTON_FOCUS_INSET_RATIO = 1/16;
function ButtonFillColor(Enabled, Pressed: Boolean): TColor;
implementation
function ButtonFillColor(Enabled, Pressed: Boolean): TColor;
begin
  if not Enabled then Result := BUTTON_DISABLED
  else if Pressed then Result := BUTTON_PRESSED
  else Result := BUTTON_NORMAL;
end;
end.
