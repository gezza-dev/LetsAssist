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

procedure CheckOverlaySurface(AShape: TRemoteCursorShape);
var
  Background: COLORREF;
  Bitmap: HBITMAP;
  ChangedPixels: Integer;
  BlackPixels: Integer;
  MemoryDc: HDC;
  OldBitmap: HGDIOBJ;
  ScreenDc: HDC;
  Width: Integer;
  Height: Integer;
  X: Integer;
  Y: Integer;
  WhitePixels: Integer;
begin
  Width := GetSystemMetrics(SM_CXCURSOR);
  Height := GetSystemMetrics(SM_CYCURSOR);
  if Width < 32 then Width := 32;
  if Height < 32 then Height := 32;
  ScreenDc := GetDC(0);
  Check(ScreenDc <> 0, 'Screen device context could not be acquired');
  try
    MemoryDc := CreateCompatibleDC(ScreenDc);
    Check(MemoryDc <> 0, 'Cursor surface device context could not be created');
    try
      Bitmap := CreateCompatibleBitmap(ScreenDc, Width, Height);
      Check(Bitmap <> 0, 'Cursor surface bitmap could not be created');
      OldBitmap := SelectObject(MemoryDc, Bitmap);
      try
        Check(PaintRemoteCursorOverlaySurface(MemoryDc, Width, Height,
          WindowsCursorHandle(AShape), AShape),
          'Windows cursor overlay surface could not be painted');
        Background := RemoteCursorOverlayColorKey;
        ChangedPixels := 0;
        BlackPixels := 0;
        WhitePixels := 0;
        for Y := 0 to Height - 1 do
          for X := 0 to Width - 1 do
          begin
            if GetPixel(MemoryDc, X, Y) <> Background then
              Inc(ChangedPixels);
            if GetPixel(MemoryDc, X, Y) = RGB(0, 0, 0) then
              Inc(BlackPixels);
            if GetPixel(MemoryDc, X, Y) = RGB(255, 255, 255) then
              Inc(WhitePixels);
          end;
        Check(ChangedPixels > 0,
          'Windows cursor overlay surface contains no visible cursor pixels');
        Check(ChangedPixels < (Width * Height * 3) div 4,
          'Windows cursor overlay surface contains an opaque cursor rectangle');
        if AShape = rcsIBeam then
        begin
          Check(BlackPixels > 0,
            'Assisted-screen I-beam has no dark pixels for light backgrounds');
          Check(WhitePixels > 0,
            'Assisted-screen I-beam has no light outline for dark backgrounds');
        end;
      finally
        SelectObject(MemoryDc, OldBitmap);
        DeleteObject(Bitmap);
      end;
    finally
      DeleteDC(MemoryDc);
    end;
  finally
    ReleaseDC(0, ScreenDc);
  end;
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
    CheckOverlaySurface(Shape);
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
