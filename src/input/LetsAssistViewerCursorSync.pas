unit LetsAssistViewerCursorSync;
{$mode objfpc}{$H+}
interface
uses Types, LetsAssistCursorProtocol;
{ ponytail: cursor packets do not identify input origin; retain the Mac echo
  grace and tolerance on both viewers. Add protocol origin/sequence tracking
  if high-latency echoes can no longer be filtered by this grace period. }
function ShouldFollowRemoteCursor(const Current, Previous:TRemoteCursorState;
  PreviousAvailable:Boolean;LocalTick,NowTick:QWord;LocalX,LocalY:Word):Boolean;
function ViewerPointInVideo(const P:TPoint;const Video,Toolbar,Tab,Monitor:TRect;
  ToolbarVisible,TabVisible,MonitorVisible,IncludeLocalOverlays:Boolean):Boolean;
implementation
function ViewerPointInVideo(const P:TPoint;const Video,Toolbar,Tab,Monitor:TRect;
  ToolbarVisible,TabVisible,MonitorVisible,IncludeLocalOverlays:Boolean):Boolean;
begin
  Result:=(Video.Width>1) and (Video.Height>1) and PtInRect(Video,P) and
    (IncludeLocalOverlays or not ((ToolbarVisible and PtInRect(Toolbar,P)) or
      (TabVisible and PtInRect(Tab,P)) or (MonitorVisible and PtInRect(Monitor,P))));
end;
function ShouldFollowRemoteCursor(const Current, Previous:TRemoteCursorState;
  PreviousAvailable:Boolean;LocalTick,NowTick:QWord;LocalX,LocalY:Word):Boolean;
begin
  Result:=PreviousAvailable and Current.Visible and
    ((Current.NormalizedX<>Previous.NormalizedX) or
     (Current.NormalizedY<>Previous.NormalizedY)) and
    ((LocalTick=0) or ((NowTick>=LocalTick) and (NowTick-LocalTick>=300))) and
    ((LocalTick=0) or (Abs(Integer(Current.NormalizedX)-LocalX)>64) or
     (Abs(Integer(Current.NormalizedY)-LocalY)>64));
end;
end.
