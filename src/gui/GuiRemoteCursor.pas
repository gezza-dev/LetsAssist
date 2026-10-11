unit GuiRemoteCursor;
{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}
interface
uses Controls, LetsAssistCursorProtocol;
function RemoteCursorToLCL(Shape:TRemoteCursorShape):TCursor;
function RemoteCursorStateToLCL(const State:TRemoteCursorState; Scale:Double=1):TCursor;
implementation
uses Forms, Graphics, IntfGraphics, GraphType, FPImage, Types, Math
{$ifdef darwin}
  , CocoaAll, CocoaCursor
{$endif};

const ReceivedCursorIndex = 31000;
var ReceivedImageID:QWord; ReceivedWidth,ReceivedHeight,ReceivedHotX,ReceivedHotY:Integer;

function RemoteCursorStateToLCL(const State:TRemoteCursorState; Scale:Double):TCursor;
var W,H,HX,HY,X,Y,SX,SY,I:Integer; Pixels:TLazIntfImage;
  Bitmap:TBitmap; Image:TCursorImage; Color:TFPColor; NativeHandle:PtrUInt;
begin
  Result:=RemoteCursorToLCL(State.Shape);
  if (State.ImageID=0) or (Length(State.ImagePixels)<>State.ImageWidth*State.ImageHeight*4) or
    (State.ImageWidth=0) or (State.ImageHeight=0) then Exit;
  W:=EnsureRange(Round(State.Width*Scale),1,REMOTE_CURSOR_MAX_DIMENSION);
  H:=EnsureRange(Round(State.Height*Scale),1,REMOTE_CURSOR_MAX_DIMENSION);
  HX:=EnsureRange(Round(State.HotspotX*Scale),0,W-1);
  HY:=EnsureRange(Round(State.HotspotY*Scale),0,H-1);
  if (ReceivedImageID<>State.ImageID) or (ReceivedWidth<>W) or (ReceivedHeight<>H) or
    (ReceivedHotX<>HX) or (ReceivedHotY<>HY) then
  begin
    Pixels:=TLazIntfImage.Create(0,0,[riqfRGB,riqfAlpha]);
    Bitmap:=TBitmap.Create; Image:=TCursorImage.Create;
    try
      Pixels.SetSize(W,H);
      for Y:=0 to H-1 do for X:=0 to W-1 do
      begin
        SX:=Min(State.ImageWidth-1,X*State.ImageWidth div W);
        SY:=Min(State.ImageHeight-1,Y*State.ImageHeight div H);
        I:=(SY*State.ImageWidth+SX)*4;
        Color.blue:=State.ImagePixels[I]*257; Color.green:=State.ImagePixels[I+1]*257;
        Color.red:=State.ImagePixels[I+2]*257; Color.alpha:=State.ImagePixels[I+3]*257;
        Pixels.Colors[X,Y]:=Color;
      end;
      Bitmap.LoadFromIntfImage(Pixels); Image.Assign(Bitmap); Image.HotSpot:=Point(HX,HY);
      NativeHandle:=Image.ReleaseHandle;
      if NativeHandle=0 then Exit;
      Screen.Cursors[ReceivedCursorIndex]:=NativeHandle;
      ReceivedImageID:=State.ImageID; ReceivedWidth:=W; ReceivedHeight:=H;
      ReceivedHotX:=HX; ReceivedHotY:=HY;
    finally Image.Free; Bitmap.Free; Pixels.Free; end;
  end;
  Result:=ReceivedCursorIndex;
end;

{$ifdef darwin}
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
