unit GuiButtonPalette;
{$mode objfpc}{$H+}
interface
uses Graphics;
const
  BUTTON_TEXT = clWhite;
  BUTTON_NORMAL: TColor = $BD731F;
  BUTTON_HOVER: TColor = $D28A32;
  BUTTON_PRESSED: TColor = $995914;
  BUTTON_DISABLED: TColor = $A38F78;
  BUTTON_CORNER_RADIUS_RATIO = 0.15;
  BUTTON_FOCUS_RADIUS_RATIO = 0.65;
  BUTTON_FOCUS_INSET_RATIO = 1/16;
function ButtonFillColor(Enabled, Pressed: Boolean; Hovered: Boolean = False): TColor;
implementation
function ButtonFillColor(Enabled, Pressed: Boolean; Hovered: Boolean): TColor;
begin
  if not Enabled then Result := BUTTON_DISABLED
  else if Pressed then Result := BUTTON_PRESSED
  else if Hovered then Result := BUTTON_HOVER
  else Result := BUTTON_NORMAL;
end;
end.
