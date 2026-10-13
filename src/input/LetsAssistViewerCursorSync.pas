unit LetsAssistViewerCursorSync;
{$mode objfpc}{$H+}
interface
uses LetsAssistCursorProtocol;
{ ponytail: cursor packets do not identify input origin; retain the Mac echo
  grace and tolerance on both viewers. Add protocol origin/sequence tracking
  if high-latency echoes can no longer be filtered by this grace period. }
function ShouldFollowRemoteCursor(const Current, Previous:TRemoteCursorState;
  PreviousAvailable:Boolean;LocalTick,NowTick:QWord;LocalX,LocalY:Word):Boolean;
implementation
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
