unit GuiViewerGeometry;
{$mode objfpc}{$H+}
interface
uses Types;
function InitialViewerBounds(const Work: TRect; ChromeWidth, ChromeHeight,
  VideoWidth, VideoHeight: Integer): TRect;
implementation
uses Math, LetsAssistWindowGeometry;
function InitialViewerBounds(const Work: TRect; ChromeWidth, ChromeHeight,
  VideoWidth, VideoHeight: Integer): TRect;
var Available: TRect; W, H: Integer;
begin
  { Workarea and chrome use the widgetset coordinate system (logical points
    on Cocoa): do not apply DPI or Retina backing scale a second time.
    Reserve 10% above/below and 5% on either side, including window chrome. }
  Available := Work;
  InflateRect(Available, -(Work.Width div 20), -(Work.Height div 10));
  Result := FitWindowBounds(Available, Available, ChromeWidth, ChromeHeight,
    VideoWidth, VideoHeight);
  W := Result.Width; H := Result.Height;
  Result.Left := Work.Left + (Work.Width - W) div 2;
  Result.Top := Work.Top + (Work.Height - H) div 2;
  Result.Right := Result.Left + W;
  Result.Bottom := Result.Top + H;
end;
end.
