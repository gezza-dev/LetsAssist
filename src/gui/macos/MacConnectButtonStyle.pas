unit MacConnectButtonStyle;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses StdCtrls, Controls;
procedure StyleMacConnectButton(Button:TButton);
procedure StyleMacSettingsButtons(Root:TWinControl);
implementation
uses CocoaAll, CocoaButtons, Graphics, GuiButtonPalette;
type
  TConnectButtonCell=objcclass(NSButtonCell)
    procedure drawWithFrame_inView(R:NSRect;View:NSView);override;
  end;
procedure TConnectButtonCell.drawWithFrame_inView(R:NSRect;View:NSView);
var Path:NSBezierPath;Fill:NSColor;Attrs:NSMutableDictionary;S:NSSize;
    Text:NSString;Inset,Radius:Double;FillColor:TColor;
begin
  Radius:=R.size.height*BUTTON_CORNER_RADIUS_RATIO;
  FillColor:=ButtonFillColor(isEnabled,isHighlighted);
  Fill:=NSColor.colorWithCalibratedRed_green_blue_alpha(
    Red(FillColor)/255.0,Green(FillColor)/255.0,Blue(FillColor)/255.0,1);
  Fill.setFill;
  Path:=NSBezierPath.bezierPathWithRoundedRect_xRadius_yRadius(R,Radius,Radius);
  Path.fill;
  if showsFirstResponder then begin
    Inset:=R.size.height*BUTTON_FOCUS_INSET_RATIO;
    NSColor.whiteColor.setStroke;
    Path:=NSBezierPath.bezierPathWithRoundedRect_xRadius_yRadius(
      NSInsetRect(R,Inset,Inset),Radius*BUTTON_FOCUS_RADIUS_RATIO,
      Radius*BUTTON_FOCUS_RADIUS_RATIO);
    Path.setLineWidth(1);Path.stroke;
  end;
  Attrs:=NSMutableDictionary.alloc.init;
  try
    Attrs.setObject_forKey(font,NSFontAttributeName);
    Attrs.setObject_forKey(NSColor.whiteColor,NSForegroundColorAttributeName);
    Text:=title;S:=Text.sizeWithAttributes(Attrs);
    Text.drawAtPoint_withAttributes(NSMakePoint(R.origin.x+(R.size.width-S.width)/2,
      R.origin.y+(R.size.height-S.height)/2),Attrs);
  finally Attrs.release;end;
end;
procedure StyleMacConnectButton(Button:TButton);
var Native:TCocoaButton;Cell:TConnectButtonCell;Old:NSButtonCell;
begin
  if not Button.HandleAllocated then Exit;
  Native:=TCocoaButton(Button.Handle);
  if not Native.cell.isKindOfClass(TConnectButtonCell) then begin
    Old:=NSButtonCell(Native.cell);
    Cell:=TConnectButtonCell.alloc.initTextCell(Old.title);
    Cell.setButtonType(NSMomentaryPushInButton);
    Cell.setTarget(Old.target);Cell.setAction(Old.action);
    Cell.setKeyEquivalentModifierMask(Old.keyEquivalentModifierMask);
    Cell.setBezelStyle(NSRegularSquareBezelStyle);
    Cell.setKeyEquivalent(Old.keyEquivalent);
    Cell.setEnabled(Button.Enabled);
    Native.setCell(Cell);Cell.release;
  end;
  Native.smallHeight:=0;Native.miniHeight:=0;
  Native.adjustFontToControlSize:=False;
  Native.setFont(NSFont.systemFontOfSize(Abs(Button.Font.Height)));
  Native.lclSetFrame(Button.BoundsRect);
  Native.setNeedsDisplay;
end;
procedure StyleMacSettingsButtons(Root:TWinControl);
var I:Integer;Control:TControl;
begin
  { Keep the original LFM bounds and LCL DPI scaling. Only replace Cocoa's
    fixed-height bezel, using the same painter as MainForm.Connect. }
  for I:=0 to Root.ControlCount-1 do begin
    Control:=Root.Controls[I];
    if Control is TButton then begin
      TButton(Control).HandleNeeded;
      StyleMacConnectButton(TButton(Control));
    end else if Control is TWinControl then
      StyleMacSettingsButtons(TWinControl(Control));
  end;
end;
end.
