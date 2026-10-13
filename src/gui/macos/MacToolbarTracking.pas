unit MacToolbarTracking;
{$mode objfpc}{$H+}{$modeswitch objectivec1}
interface
uses Classes, Controls, ComCtrls, Buttons, CocoaAll;
type
  TToolbarInputAllowed=function:Boolean of object;
  { AppKit tracking for the original, non-native LCL toolbar buttons. No new
    visual controls: keep their normal CM_MOUSEENTER/LEAVE and paint paths. }
  TMacToolbarTracking=class
  private
    FItems:TList;
    FInputAllowed:TToolbarInputAllowed;
    procedure Clear;
    procedure Add(Control:TControl);
  public
    constructor Create(InputAllowed:TToolbarInputAllowed=nil);
    destructor Destroy;override;
    procedure Update(Toolbar:TToolBar;Tab:TSpeedButton);
  end;
implementation
uses LMessages;
type
  TMacToolbarTrackingOwner=objcclass(NSObject)
    Control:TControl;
    View:NSView;
    Area:NSTrackingArea;
    InputAllowed:TToolbarInputAllowed;
    procedure mouseEntered(Event:NSEvent);message 'mouseEntered:';
    procedure mouseExited(Event:NSEvent);message 'mouseExited:';
  end;
procedure TMacToolbarTrackingOwner.mouseEntered(Event:NSEvent);
begin
  if Assigned(InputAllowed) and not InputAllowed() then Exit;
  if Assigned(Control) and Control.Enabled then Control.Perform(CM_MOUSEENTER,0,0);
end;
procedure TMacToolbarTrackingOwner.mouseExited(Event:NSEvent);
begin
  if Assigned(Control) then Control.Perform(CM_MOUSELEAVE,0,0);
end;
constructor TMacToolbarTracking.Create(InputAllowed:TToolbarInputAllowed);
begin inherited Create;FItems:=TList.Create;FInputAllowed:=InputAllowed;end;
procedure TMacToolbarTracking.Clear;
var I:Integer;Item:TMacToolbarTrackingOwner;
begin
  for I:=0 to FItems.Count-1 do begin
    Item:=TMacToolbarTrackingOwner(FItems[I]);
    Item.View.removeTrackingArea(Item.Area);
    Item.mouseExited(nil);Item.Control:=nil;
    Item.Area.release;Item.View.release;Item.release;
  end;
  FItems.Clear;
end;
destructor TMacToolbarTracking.Destroy;
begin Clear;FItems.Free;inherited Destroy;end;
procedure TMacToolbarTracking.Add(Control:TControl);
var Item:TMacToolbarTrackingOwner;R:NSRect;
begin
  if not Assigned(Control.Parent) or not Control.Parent.HandleAllocated or
    not Control.IsControlVisible then Exit;
  Item:=TMacToolbarTrackingOwner.alloc.init;
  Item.Control:=Control;Item.View:=NSView(Control.Parent.Handle);
  Item.InputAllowed:=FInputAllowed;
  Item.View.retain;
  R:=NSMakeRect(Control.Left,Control.Top,Control.Width,Control.Height);
  if not Item.View.isFlipped then
    R.origin.y:=Item.View.bounds.size.height-R.origin.y-R.size.height;
  Item.Area:=NSTrackingArea.alloc.initWithRect_options_owner_userInfo(R,
    NSTrackingMouseEnteredAndExited or NSTrackingActiveInKeyWindow,Item,nil);
  Item.View.addTrackingArea(Item.Area);FItems.Add(Item);
end;
procedure TMacToolbarTracking.Update(Toolbar:TToolBar;Tab:TSpeedButton);
var I:Integer;
begin
  Clear;
  for I:=0 to Toolbar.ButtonCount-1 do Add(Toolbar.Buttons[I]);
  Add(Tab);
end;
end.
