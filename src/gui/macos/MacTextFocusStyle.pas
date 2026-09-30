unit MacTextFocusStyle;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Controls;
procedure StyleMacTextFocus(Control:TWinControl);
implementation
uses Classes, Forms, ExtCtrls, StdCtrls, Graphics, CocoaAll, CocoaUtils, LetsAssistTheme;
type
  { Native decoration only: no replacement editor, LCL control or tab stop. }
  TThinFocusView=objcclass(NSView)
    FocusedBorder,RestingBorder:Boolean;
    CornerColor:TColor;
    procedure drawRect(R:NSRect);override;
    function hitTest(P:NSPoint):NSView;override;
  end;
  TMacTextFocus=class(TComponent)
  private
    FControl:TWinControl;
    FBorder:TThinFocusView;
    procedure Refresh;
    procedure Idle(Sender:TObject;var Done:Boolean);
    procedure FocusChanged(Sender:TObject;Control:TControl);
  public
    constructor Create(AOwner:TComponent);override;
    destructor Destroy;override;
  end;
procedure TThinFocusView.drawRect(R:NSRect);
var Path,Corners:NSBezierPath;
begin
  { AppKit coordinates are logical points, including on Retina displays.
    Insetting half the stroke keeps the full one-point line inside the field. }
  Path:=NSBezierPath.bezierPathWithRoundedRect_xRadius_yRadius(
    NSInsetRect(bounds,0.5,0.5),FIELD_CORNER_RADIUS,FIELD_CORNER_RADIUS);
  if RestingBorder then begin
    { Only cover the pixels outside the rounded field, never its editor.
      The underlying LFM panel retains the shared field background. }
    Corners:=NSBezierPath.bezierPathWithRect(bounds);
    Corners.appendBezierPath(Path);Corners.setWindingRule(NSEvenOddWindingRule);
    TCocoaColorUtil.toColor(ColorToRGB(CornerColor)).setFill;Corners.fill;
  end;
  if FocusedBorder then
    NSColor.colorWithCalibratedRed_green_blue_alpha(0.12,0.45,0.74,1).setStroke
  else TCocoaColorUtil.toColor(ColorToRGB(THEME_FIELD_BORDER)).setStroke;
  Path.setLineWidth(1);Path.stroke;
end;
function TThinFocusView.hitTest(P:NSPoint):NSView;
begin Result:=nil;end;
constructor TMacTextFocus.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);FControl:=TWinControl(AOwner);
  FBorder:=TThinFocusView.alloc.initWithFrame(NSMakeRect(0,0,0,0));
  FBorder.setHidden(True);
  Screen.AddHandlerActiveControlChanged(@FocusChanged);
  Application.AddOnIdleHandler(@Idle);
  Refresh;
end;
destructor TMacTextFocus.Destroy;
begin
  Application.RemoveOnIdleHandler(@Idle);
  Screen.RemoveHandlerActiveControlChanged(@FocusChanged);
  FBorder.removeFromSuperview;FBorder.release;
  inherited Destroy;
end;
procedure TMacTextFocus.Refresh;
var Host:NSView;R:NSRect;Visible,Focused,Resting:Boolean;Corner:TColor;
begin
  if not FControl.HandleAllocated or (csDestroying in FControl.ComponentState) then begin
    FBorder.setHidden(True);Exit;
  end;
  Resting:=False;Corner:=clNone;
  Host:=NSView(FControl.Handle);
  Host.setFocusRingType(NSFocusRingTypeNone);
  if (FControl is TMemo) and (TMemo(FControl).BorderStyle<>bsNone) then begin
    { Use the same decoration on the existing native memo, without a second
      AppKit bezel or focus ring. Editor, scrollbars and LFM bounds stay native. }
    if NSScrollView(Host).borderType<>NSNoBorder then
      NSScrollView(Host).setBorderType(NSNoBorder);
    NSScrollView(Host).documentView.setFocusRingType(NSFocusRingTypeNone);
    Resting:=True;
    if Assigned(FControl.Parent) then Corner:=FControl.Parent.Color;
  end else
  { The original forms center borderless editors in full-height field
    panels. Decorate that existing field, rather than the shorter editor. }
  if (FControl.Parent is TPanel) and
    (TPanel(FControl.Parent).BevelOuter<>bvNone) and
    FControl.Parent.HandleAllocated then begin
    Host:=NSView(FControl.Parent.Handle);
    Resting:=True;
    if Assigned(FControl.Parent.Parent) then Corner:=FControl.Parent.Parent.Color;
  end;
  if FBorder.superview<>Host then begin
    FBorder.removeFromSuperview;Host.addSubview(FBorder);
  end;
  R:=Host.bounds;
  if not NSEqualRects(FBorder.frame,R) then FBorder.setFrame(R);
  Focused:=FControl.Focused and FControl.Enabled and
    Assigned(Host.window) and Host.window.isKeyWindow;
  if (FBorder.FocusedBorder<>Focused) or (FBorder.RestingBorder<>Resting) or
    (FBorder.CornerColor<>Corner) then begin
    FBorder.FocusedBorder:=Focused;FBorder.RestingBorder:=Resting;
    FBorder.CornerColor:=Corner;FBorder.setNeedsDisplayInRect(FBorder.bounds);
  end;
  Visible:=FControl.IsVisible and (Focused or Resting);
  if FBorder.isHidden=Visible then FBorder.setHidden(not Visible);
end;
procedure TMacTextFocus.Idle(Sender:TObject;var Done:Boolean);
begin Refresh;end;
procedure TMacTextFocus.FocusChanged(Sender:TObject;Control:TControl);
begin Refresh;end;
procedure StyleMacTextFocus(Control:TWinControl);
var I:Integer;
begin
  for I:=0 to Control.ComponentCount-1 do
    if Control.Components[I] is TMacTextFocus then begin
      TMacTextFocus(Control.Components[I]).Refresh;Exit;
    end;
  TMacTextFocus.Create(Control);
end;
end.
