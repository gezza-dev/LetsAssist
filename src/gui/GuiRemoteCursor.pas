unit GuiRemoteCursor;
{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
interface
uses Controls, LetsAssistCursorProtocol;
function RemoteCursorToLCL(Shape:TRemoteCursorShape):TCursor;
implementation
{$ifdef darwin}
uses Forms, CocoaAll, CocoaCursor;
type
  TNativeFrameCursor = objccategory external(NSCursor)
    class function supportsSelector(Selector: SEL): ObjCBOOL;
      message 'respondsToSelector:';
    class function frameResizeCursorFromPosition_inDirections(Position,
      Directions: NSUInteger): NSCursor;
      message 'frameResizeCursorFromPosition:inDirections:';
  end;
var
  NativeResizeInitialized: array[rcsSizeNWSE..rcsSizeNS] of Boolean;

procedure UseNativeResizeCursor(Shape: TRemoteCursorShape; Cursor: TCursor);
var
  Position: NSUInteger;
  Native: NSCursor;
begin
  if not (Shape in [rcsSizeNWSE..rcsSizeNS]) then Exit;
  if NativeResizeInitialized[Shape] then Exit;
  NativeResizeInitialized[Shape] := True;
  { Public since macOS 15. Older systems keep Lazarus's existing fallback.
    Edge bits in NSCursorFrameResizePosition: top=1, left=2, right=8. }
  if not NSCursor.supportsSelector(ObjCSelector(
    'frameResizeCursorFromPosition:inDirections:')) then Exit;
  case Shape of
    rcsSizeNWSE: Position := 1 or 2;
    rcsSizeNESW: Position := 1 or 8;
    rcsSizeWE: Position := 2;
    else Position := 1;
  end;
  Native := NSCursor.frameResizeCursorFromPosition_inDirections(Position, 3);
  if Native <> nil then
    Screen.Cursors[Cursor] := PtrUInt(TCocoaCursor.CreateFromCustomCursor(
      NSCursor(Native.retain)));
end;
{$endif}

function RemoteCursorToLCL(Shape:TRemoteCursorShape):TCursor;
begin
  case Shape of
    rcsIBeam: Result:=crIBeam;
    rcsWait: Result:=crHourGlass;
    rcsCross: Result:=crCross;
    rcsUpArrow: Result:=crUpArrow;
    rcsSizeNWSE: Result:=crSizeNWSE;
    rcsSizeNESW: Result:=crSizeNESW;
    rcsSizeWE: Result:=crSizeWE;
    rcsSizeNS: Result:=crSizeNS;
    rcsSizeAll: Result:=crSize;
    rcsNo: Result:=crNo;
    rcsHand: Result:=crHandPoint;
    rcsAppStarting: Result:=crAppStart;
    else Result:=crArrow;
  end;
  {$ifdef darwin}UseNativeResizeCursor(Shape, Result);{$endif}
end;
end.
