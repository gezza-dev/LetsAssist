program WindowsCursorStateTests;

{$mode objfpc}{$H+}

uses
  LetsAssistCursorProtocol,
  SysUtils,
  Windows,
  WindowsCursorState,
  WindowsRemoteCursorOverlay,
  WindowsSessionIndicator;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

var
  CursorHandle: HCURSOR;
  HotspotX: Integer;
  HotspotY: Integer;
  PositionX: Integer;
  PositionY: Integer;
  Shape: TRemoteCursorShape;
  State: TRemoteCursorState;
begin
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
  begin
    CursorHandle := WindowsCursorHandle(Shape);
    Check(CursorHandle <> 0, 'Windows system cursor could not be loaded');
    Check(WindowsCursorHotspot(CursorHandle, HotspotX, HotspotY),
      'Windows system cursor hotspot could not be read');
    Check((HotspotX >= 0) and (HotspotY >= 0),
      'Windows system cursor hotspot is invalid');
  end;
  State := Default(TRemoteCursorState);
  State.NormalizedX := High(Word);
  State.NormalizedY := High(Word);
  CalculateRemoteCursorOverlayPosition(State, 1920, 1080, 3, 5,
    PositionX, PositionY);
  Check((PositionX = 1916) and (PositionY = 1074),
    'Remote cursor overlay bottom-right mapping failed');
  State.NormalizedX := 0;
  State.NormalizedY := 0;
  CalculateRemoteCursorOverlayPosition(State, 1920, 1080, 3, 5,
    PositionX, PositionY);
  Check((PositionX = -3) and (PositionY = -5),
    'Remote cursor overlay top-left hotspot mapping failed');
  CalculateSessionIndicatorPosition(1920, 360, 8, PositionX, PositionY);
  Check((PositionX = 780) and (PositionY = 8),
    'Session indicator centering failed');
  WriteLn('LetsAssist Windows remote cursor mapping tests: OK');
end.
