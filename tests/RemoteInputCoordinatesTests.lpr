program RemoteInputCoordinatesTests;

{$mode objfpc}{$H+}

uses
  LetsAssistRemoteInputCoordinates,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure Run;
var
  DisplayHeight: Integer;
  DisplayLeft: Integer;
  DisplayTop: Integer;
  DisplayWidth: Integer;
  X: Word;
  Y: Word;
begin
  CalculatePreviewDisplayRect(400, 400, 1600, 800, DisplayLeft,
    DisplayTop, DisplayWidth, DisplayHeight);
  Check((DisplayLeft = 0) and (DisplayTop = 100) and
    (DisplayWidth = 400) and (DisplayHeight = 200),
    'Letterbox display rectangle calculation failed');
  CalculatePreviewDisplayRect(400, 200, 800, 1600, DisplayLeft,
    DisplayTop, DisplayWidth, DisplayHeight);
  Check((DisplayLeft = 150) and (DisplayTop = 0) and
    (DisplayWidth = 100) and (DisplayHeight = 200),
    'Pillarbox display rectangle calculation failed');
  Check(NormalizePreviewPoint(400, 400, 1600, 800, 0, 100, X, Y) and
    (X = 0) and (Y = 0), 'Letterbox top-left mapping failed');
  Check(NormalizePreviewPoint(400, 400, 1600, 800, 399, 299, X, Y) and
    (X = 65535) and (Y = 65535), 'Letterbox bottom-right mapping failed');
  Check(not NormalizePreviewPoint(400, 400, 1600, 800, 200, 99, X, Y),
    'Letterbox margin accepted pointer input');
  Check(NormalizePreviewPoint(400, 200, 800, 1600, 150, 0, X, Y) and
    (X = 0) and (Y = 0), 'Pillarbox top-left mapping failed');
  Check(not NormalizePreviewPoint(400, 200, 800, 1600, 149, 100, X, Y),
    'Pillarbox margin accepted pointer input');
  Check(ShouldHideLocalPreviewCursor(True, 400, 400, 1600, 800, 200, 100),
    'Active control did not hide the local cursor over the remote frame');
  Check(not ShouldHideLocalPreviewCursor(True, 400, 400, 1600, 800,
    200, 99), 'Active control hid the local cursor over a letterbox margin');
  Check(not ShouldHideLocalPreviewCursor(False, 400, 400, 1600, 800,
    200, 100), 'Inactive control hid the local cursor over the remote frame');
  Check(not ShouldHideLocalPreviewCursor(True, 0, 0, 0, 0, 0, 0),
    'Missing remote video hid the local cursor');
end;

begin
  try
    Run;
    WriteLn('LetsAssist remote preview coordinate tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
