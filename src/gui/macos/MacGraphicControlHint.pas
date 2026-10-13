unit MacGraphicControlHint;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Classes, Controls, CocoaAll;
type
  TGraphicHintInputAllowed=function:Boolean of object;
  TMacGraphicControlHint=class;
  TGraphicHintOwner=objcclass(NSObject)
    Bridge:TMacGraphicControlHint;
    function view_stringForToolTip_point_userData(View:NSView;Tag:NSToolTipTag;
      Point:NSPoint;Data:Pointer):NSString;override;
    procedure mouseEntered(Event:NSEvent);message 'mouseEntered:';
    procedure mouseExited(Event:NSEvent);message 'mouseExited:';
  end;
  { TPaintBox has no NSView. Register its existing bounds on its parent's
    Cocoa view; preserve the original LFM control and read its Hint on demand.
    AppKit keeps only a weak owner, so this component owns it until removal. }
  TMacGraphicControlHint=class(TComponent)
  private
    FControl:TControl;
    FOwner:TGraphicHintOwner;
    FView:NSView;
    FTag:NSToolTipTag;
    FHoverArea:NSTrackingArea;
    FRegistered,FShowHint:Boolean;
    FRect:NSRect;
    FInputAllowed:TGraphicHintInputAllowed;
    procedure Detach;
    function Text:NSString;
  protected
    procedure Notification(AComponent:TComponent;Operation:TOperation);override;
  public
    constructor CreateBound(AOwner:TComponent;Control:TControl);
    destructor Destroy;override;
    procedure Refresh;
    property InputAllowed:TGraphicHintInputAllowed read FInputAllowed write FInputAllowed;
    {$ifdef LETSASSIST_TEST_ACCESS}
    property NativeRect:NSRect read FRect;
    property NativeTag:NSToolTipTag read FTag;
    property NativeView:NSView read FView;
    property NativeOwner:TGraphicHintOwner read FOwner;
    {$endif}
  end;
implementation
uses Forms, SysUtils, CocoaUtils, Types, Buttons, LMessages;
procedure TGraphicHintOwner.mouseEntered(Event:NSEvent);
begin
  if Assigned(Bridge) and Assigned(Bridge.FInputAllowed) and
    not Bridge.FInputAllowed() then Exit;
  if Assigned(Bridge) and Assigned(Bridge.FControl) then
    Bridge.FControl.Perform(CM_MOUSEENTER,0,0);
end;
procedure TGraphicHintOwner.mouseExited(Event:NSEvent);
begin
  if Assigned(Bridge) and Assigned(Bridge.FControl) and
    not (csDestroying in Bridge.FControl.ComponentState) then
    Bridge.FControl.Perform(CM_MOUSELEAVE,0,0);
end;
function TGraphicHintOwner.view_stringForToolTip_point_userData(View:NSView;
  Tag:NSToolTipTag;Point:NSPoint;Data:Pointer):NSString;
begin
  Result:=nil;
  if Assigned(Bridge) and (View=Bridge.FView) and Bridge.FRegistered and (Tag=Bridge.FTag) then
    Result:=Bridge.Text;
end;
constructor TMacGraphicControlHint.CreateBound(AOwner:TComponent;Control:TControl);
begin
  inherited Create(AOwner);FControl:=Control;
  FControl.FreeNotification(Self);FShowHint:=FControl.ShowHint;
  { Cocoa owns the hover delay and dismissal for this area. Avoid a second LCL
    hint over the same LED; the resource's setting is restored on unbinding. }
  FControl.ShowHint:=False;
  FOwner:=TGraphicHintOwner.alloc.init;FOwner.Bridge:=Self;Refresh;
end;
procedure TMacGraphicControlHint.Detach;
begin
  if Assigned(FView) then begin
    if Assigned(FHoverArea) then begin
      FOwner.mouseExited(nil);FView.removeTrackingArea(FHoverArea);
      FHoverArea.release;FHoverArea:=nil;
    end;
    if FRegistered then FView.removeToolTip(FTag);
    FView.release;FView:=nil;
  end;
  FRegistered:=False;FTag:=0;
end;
destructor TMacGraphicControlHint.Destroy;
begin
  Detach;
  if Assigned(FControl) then begin
    FControl.RemoveFreeNotification(Self);FControl.ShowHint:=FShowHint;
  end;
  if Assigned(FOwner) then begin FOwner.Bridge:=nil;FOwner.release;end;
  inherited Destroy;
end;
procedure TMacGraphicControlHint.Notification(AComponent:TComponent;Operation:TOperation);
begin
  inherited Notification(AComponent,Operation);
  if (Operation=opRemove) and (AComponent=FControl) then begin FControl:=nil;Detach;end;
end;
function TMacGraphicControlHint.Text:NSString;
begin
  Result:=nil;
  if Assigned(FInputAllowed) and not FInputAllowed() then Exit;
  if not Assigned(FControl) or not FShowHint or not Application.ShowHint or
    not FControl.IsVisible or (csDestroying in FControl.ComponentState) then Exit;
  Result:=StrToNSString(GetShortHint(FControl.Hint));
end;
procedure TMacGraphicControlHint.Refresh;
var View:NSView;R:NSRect;P:TPoint;
begin
  if Assigned(FInputAllowed) and not FInputAllowed() then begin Detach;Exit;end;
  if not Assigned(FControl) or not Assigned(FControl.Parent) or
    not FControl.Parent.HandleAllocated or not FControl.IsVisible then begin Detach;Exit;end;
  if FControl is TWinControl then begin
    { Register on the native control itself: its child view covers the parent
      tooltip area, including the graphic labels drawn inside a TPanel. }
    TWinControl(FControl).HandleNeeded;
    View:=NSView(TWinControl(FControl).Handle);P:=Point(0,0);
  end else begin
    View:=NSView(FControl.Parent.Handle);
    P:=FControl.ClientToParent(Point(0,0));
  end;
  R:=NSMakeRect(P.X,P.Y,FControl.Width,FControl.Height);
  if not View.isFlipped then R.origin.y:=View.bounds.size.height-R.origin.y-R.size.height;
  if FRegistered and (View=FView) and NSEqualRects(R,FRect) then Exit;
  Detach;FView:=NSView(View.retain);FRect:=R;
  FTag:=FView.addToolTipRect_owner_userData(FRect,FOwner,nil);FRegistered:=True;
  if FControl is TSpeedButton then begin
    FHoverArea:=NSTrackingArea.alloc.initWithRect_options_owner_userInfo(FRect,
      NSTrackingMouseEnteredAndExited or NSTrackingActiveInActiveApp,FOwner,nil);
    FView.addTrackingArea(FHoverArea);
  end;
end;
end.
