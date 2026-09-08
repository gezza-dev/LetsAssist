unit LetsAssistWindowGeometry;
{$mode objfpc}{$H+}
interface
uses Types;
function FitWindowBounds(const Bounds, WorkArea: TRect; ChromeWidth,
  ChromeHeight, VideoWidth, VideoHeight: Integer): TRect;
implementation
uses Math;
function FitWindowBounds(const Bounds, WorkArea: TRect; ChromeWidth,
  ChromeHeight, VideoWidth, VideoHeight: Integer): TRect;
var W, H, X, Y, VW, VH: Integer; Scale: Double;
begin
  W := Max(1, Min(Bounds.Right - Bounds.Left, WorkArea.Right - WorkArea.Left));
  H := Max(1, Min(Bounds.Bottom - Bounds.Top, WorkArea.Bottom - WorkArea.Top));
  if (VideoWidth > 0) and (VideoHeight > 0) then
  begin
    VW := Max(1, W - ChromeWidth); VH := Max(1, H - ChromeHeight);
    Scale := Min(VW / VideoWidth, VH / VideoHeight);
    W := Max(1, Round(VideoWidth * Scale)) + ChromeWidth;
    H := Max(1, Round(VideoHeight * Scale)) + ChromeHeight;
  end;
  X := Max(WorkArea.Left, Min(Bounds.Left, WorkArea.Right - W));
  Y := Max(WorkArea.Top, Min(Bounds.Top, WorkArea.Bottom - H));
  Result := Rect(X, Y, X + W, Y + H);
end;
end.
