unit MacRemoteCursorPresentation;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Classes, Controls, ExtCtrls, Types, CocoaAll, LetsAssistCursorProtocol;
type
  { Native, non-interactive decoration of the original video control. }
  TMacCursorView=objcclass(NSView)
    CursorImage:NSImage;
    procedure drawRect(R:NSRect);override;
    function hitTest(P:NSPoint):NSView;override;
  end;
  TMacRemoteCursorOverlay=class
  private FView:TMacCursorView;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Hide;
    procedure Show(Host:TWinControl;const Dest:TRect;VideoWidth:Integer;
      const State:TRemoteCursorState);
    function Visible:Boolean;
  end;
implementation
uses Math, Forms, CocoaCursor, GuiRemoteCursor;
function NativeCursor(const State:TRemoteCursorState;Scale:Double):NSCursor;
var Handle:PtrUInt;
begin
  { Prefer the assisted peer's actual pixels. Older peers send only a shape. }
  Handle:=Screen.Cursors[RemoteCursorStateToLCL(State,Scale)];
  if Handle<>0 then Result:=TCocoaCursor(Handle).Cursor
  else Result:=NSCursor.arrowCursor;
end;
procedure TMacCursorView.drawRect(R:NSRect);
begin
  if Assigned(CursorImage) then
    CursorImage.drawInRect_fromRect_operation_fraction(bounds,NSMakeRect(0,0,0,0),NSCompositeSourceOver,1);
end;
function TMacCursorView.hitTest(P:NSPoint):NSView;
begin Result:=nil;end;
constructor TMacRemoteCursorOverlay.Create;
begin
  inherited Create;
  FView:=TMacCursorView.alloc.initWithFrame(NSMakeRect(0,0,1,1));
  FView.setHidden(True);
end;
destructor TMacRemoteCursorOverlay.Destroy;
begin FView.removeFromSuperview;FView.release;inherited Destroy;end;
procedure TMacRemoteCursorOverlay.Hide;
begin FView.setHidden(True);end;
function TMacRemoteCursorOverlay.Visible:Boolean;
begin Result:=not FView.isHidden;end;
procedure TMacRemoteCursorOverlay.Show(Host:TWinControl;const Dest:TRect;
  VideoWidth:Integer;const State:TRemoteCursorState);
var Native:NSView;R:NSRect;Scale:Double;W,H,X,Y:Integer;C:NSCursor;
begin
  if not Host.HandleAllocated or (VideoWidth<=0) or not State.Visible then begin Hide;Exit;end;
  Native:=NSView(Host.Handle);
  if FView.superview<>Native then FView.removeFromSuperview;
  { A view-only cursor must also remain visible over the local Session monitor.
    This decoration's hitTest returns nil, so its z-order never consumes input. }
  Native.addSubview_positioned_relativeTo(FView,NSWindowAbove,nil);
  Scale:=(Dest.Right-Dest.Left)/VideoWidth;
  W:=Max(1,Round(State.Width*Scale));H:=Max(1,Round(State.Height*Scale));
  X:=Dest.Left+Round(State.NormalizedX*(Dest.Right-Dest.Left-1)/65535)-Round(State.HotspotX*Scale);
  Y:=Dest.Top+Round(State.NormalizedY*(Dest.Bottom-Dest.Top-1)/65535)-Round(State.HotspotY*Scale);
  if not Native.isFlipped then Y:=Round(Native.bounds.size.height)-Y-H;
  R:=NSMakeRect(X,Y,W,H);FView.setFrame(R);
  C:=NativeCursor(State,Scale);FView.CursorImage:=C.image;
  FView.setNeedsDisplay_(True);FView.setHidden(False);
end;
end.
