program WindowsCursorStateTests;

{$mode objfpc}{$H+}

uses
  LetsAssistCaptureIntf,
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
  CursorPosition: TPoint;
  Visible: Boolean;
  Shape: TRemoteCursorShape;
  State: TRemoteCursorState;
  NormalizedX: Word;
  NormalizedY: Word;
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
  CursorPosition.X := -1;
  CursorPosition.Y := 1079;
  NormalizeCursorPositionForRegion(CursorPosition,
    CreateCaptureRegion(-1920, 0, 1920, 1080), Visible,
    NormalizedX, NormalizedY);
  Check(Visible and (NormalizedX = High(Word)) and
    (NormalizedY = High(Word)),
    'Negative-coordinate monitor cursor mapping failed');
  CursorPosition.X := 0;
  NormalizeCursorPositionForRegion(CursorPosition,
    CreateCaptureRegion(-1920, 0, 1920, 1080), Visible,
    NormalizedX, NormalizedY);
  Check(not Visible, 'Cursor outside selected monitor was reported visible');
  CalculateSessionIndicatorPosition(1920, 360, 8, PositionX, PositionY);
  Check((PositionX = 780) and (PositionY = 8),
    'Session indicator centering failed');
  WriteLn('LetsAssist Windows remote cursor mapping tests: OK');
end.
