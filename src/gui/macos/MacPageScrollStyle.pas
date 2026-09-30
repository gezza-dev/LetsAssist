unit MacPageScrollStyle;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Controls, Graphics, Types;
procedure DrawMacPageScrollThumb(Canvas:TCanvas;const Bounds:TRect;Hot:Boolean);
procedure PrepareMacPageScrollInput(Control:TWinControl);
implementation
uses CocoaAll, MacOSAll, CocoaPrivate, CocoaScrollers, CocoaGDIObjects, CocoaConfig, StdCtrls, Forms;
function NativeClass(Object_:id):Pointer;cdecl;external '/usr/lib/libobjc.A.dylib' name 'object_getClass';
function SetNativeClass(Object_:id;Class_:Pointer):Pointer;cdecl;external '/usr/lib/libobjc.A.dylib' name 'object_setClass';
function NativeClassSize(Class_:Pointer):PtrUInt;cdecl;external '/usr/lib/libobjc.A.dylib' name 'class_getInstanceSize';
type
  { No added ivars: preserve the LCL scroll view, document, delegate and bars. }
  TPageMemoScrollView=objcclass(TCocoaScrollView)
    procedure scrollWheel(Event:NSEvent);override;
  end;
procedure TPageMemoScrollView.scrollWheel(Event:NSEvent);
var Target:TObject;Page:TWinControl;PageCallback:ICommonCallback;
begin
  { TCocoaScrollView normally scrolls the memo before notifying LCL. Give
    the enclosing page first refusal until this editor actually has focus.
    Use its callback so a disabled memo does not suppress the page's event. }
  if Assigned(callback) then begin
    Target:=callback.GetTarget;
    if (Target is TMemo) and not TMemo(Target).Focused then begin
      Page:=TMemo(Target).Parent;
      while Assigned(Page) do begin
        if Page is TScrollBox then begin
          PageCallback:=NSObject(Page.Handle).lclGetCallback;
          if Assigned(PageCallback) and PageCallback.scrollWheel(Event) then Exit;
          Break;
        end;
        Page:=Page.Parent;
      end;
    end;
  end;
  inherited scrollWheel(Event);
end;
procedure PrepareMacPageScrollInput(Control:TWinControl);
var View:NSView;Subclass:Pointer;
begin
  Control.HandleNeeded;
  if not (Control is TMemo) then Exit;
  View:=NSView(Control.Handle);
  if View.isKindOfClass(TPageMemoScrollView) then Exit;
  { Restrict the replacement to the exact LCL class with identical storage. }
  if NativeClass(View)<>Pointer(NSClassFromString(NSSTR('TCocoaScrollView'))) then Exit;
  Subclass:=Pointer(NSClassFromString(NSSTR('TPageMemoScrollView')));
  if NativeClassSize(Subclass)<>NativeClassSize(NativeClass(View)) then Exit;
  SetNativeClass(View,Subclass);
end;
procedure DrawMacPageScrollThumb(Canvas:TCanvas;const Bounds:TRect;Hot:Boolean);
var R:NSRect;Scale,Alpha:Double;Context:TCocoaContext;
begin
  { Cocoa ThemeServices does not implement teScrollBar. Reuse the rounded
    knob colour/geometry of LCL's native Cocoa scroller, in logical units. }
  Scale:=Bounds.Width/NSScroller.scrollerWidthForControlSize_scrollerStyle(
    NSRegularControlSize,NSScrollerStyleLegacy);
  R:=NSMakeRect(Bounds.Left,Bounds.Top,Bounds.Width,Bounds.Height);
  R:=NSInsetRect(R,Scale,Scale);
  R.origin.x:=R.origin.x+CocoaConfigScroller.legacy.knob.pos*Scale;
  R.size.width:=R.size.width-CocoaConfigScroller.legacy.knob.shrunkSize*Scale;
  Alpha:=CocoaConfigScroller.legacy.knob.alpha;
  if Hot then Alpha:=1;
  Context:=TCocoaContext(Canvas.Handle);
  NSGraphicsContext.classSaveGraphicsState;
  { The current AppKit context can differ from the LCL canvas context.
    Preserve the latter too, so native fill/path state cannot leak to arrows. }
  CGContextSaveGState(Context.CGContext);
  try
    NSGraphicsContext.setCurrentContext(Context.ctx);
    CocoaConfigScroller.legacy.knob.color().colorWithAlphaComponent(Alpha).setFill;
    NSBezierPath.bezierPathWithRoundedRect_xRadius_yRadius(R,
      CocoaConfigScroller.legacy.knob.radius*Scale,
      CocoaConfigScroller.legacy.knob.radius*Scale).fill;
  finally
    CGContextRestoreGState(Context.CGContext);
    NSGraphicsContext.classRestoreGraphicsState;
  end;
end;
end.
