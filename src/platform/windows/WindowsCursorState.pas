unit WindowsCursorState;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistCursorProtocol,
  Windows;

function ReadWindowsCursorState(out AState: TRemoteCursorState): Boolean;
function ReadWindowsCursorStateForRegion(const ARegion: TCaptureRegion;
  out AState: TRemoteCursorState): Boolean;
procedure NormalizeCursorPositionForRegion(const APosition: TPoint;
  const ARegion: TCaptureRegion; out AVisible: Boolean;
  out ANormalizedX, ANormalizedY: Word);
function WindowsCursorHandle(AShape: TRemoteCursorShape): HCURSOR;
function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;
function WindowsCursorMetrics(ACursor: HCURSOR; out AWidth, AHeight,
  AHotspotX, AHotspotY: Integer): Boolean;

implementation

const
  CURSOR_ID_ARROW = 32512;
  CURSOR_ID_IBEAM = 32513;
  CURSOR_ID_WAIT = 32514;
  CURSOR_ID_CROSS = 32515;
  CURSOR_ID_UP = 32516;
  CURSOR_ID_SIZENWSE = 32642;
  CURSOR_ID_SIZENESW = 32643;
  CURSOR_ID_SIZEWE = 32644;
  CURSOR_ID_SIZENS = 32645;
  CURSOR_ID_SIZEALL = 32646;
  CURSOR_ID_NO = 32648;
  CURSOR_ID_HAND = 32649;
  CURSOR_ID_APPSTARTING = 32650;
  CURSOR_SHOWING_FLAG = 1;

function LoadSystemCursor(AIdentifier: PtrUInt): HCURSOR;
begin
  Result := LoadCursor(0, PChar(AIdentifier));
end;

function WindowsCursorHandle(AShape: TRemoteCursorShape): HCURSOR;
var
  Identifier: PtrUInt;
begin
  case AShape of
    rcsIBeam: Identifier := CURSOR_ID_IBEAM;
    rcsWait: Identifier := CURSOR_ID_WAIT;
    rcsCross: Identifier := CURSOR_ID_CROSS;
    rcsUpArrow: Identifier := CURSOR_ID_UP;
    rcsSizeNWSE: Identifier := CURSOR_ID_SIZENWSE;
    rcsSizeNESW: Identifier := CURSOR_ID_SIZENESW;
    rcsSizeWE: Identifier := CURSOR_ID_SIZEWE;
    rcsSizeNS: Identifier := CURSOR_ID_SIZENS;
    rcsSizeAll: Identifier := CURSOR_ID_SIZEALL;
    rcsNo: Identifier := CURSOR_ID_NO;
    rcsHand: Identifier := CURSOR_ID_HAND;
    rcsAppStarting: Identifier := CURSOR_ID_APPSTARTING;
  else
    Identifier := CURSOR_ID_ARROW;
  end;
  Result := LoadSystemCursor(Identifier);
end;

function DetectCursorShape(ACursor: HCURSOR): TRemoteCursorShape;
var
  Shape: TRemoteCursorShape;
begin
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
    if ACursor = WindowsCursorHandle(Shape) then
      Exit(Shape);
  Result := rcsArrow;
end;

function ReadWindowsCursorState(out AState: TRemoteCursorState): Boolean;
begin
  Result := ReadWindowsCursorStateForRegion(CreateCaptureRegion(0, 0,
    GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)), AState);
end;

procedure NormalizeCursorPositionForRegion(const APosition: TPoint;
  const ARegion: TCaptureRegion; out AVisible: Boolean;
  out ANormalizedX, ANormalizedY: Word);
begin
  ValidateCaptureRegion(ARegion);
  AVisible := (APosition.X >= ARegion.Left) and
    (APosition.X < ARegion.Left + Integer(ARegion.Width)) and
    (APosition.Y >= ARegion.Top) and
    (APosition.Y < ARegion.Top + Integer(ARegion.Height));
  ANormalizedX := 0;
  ANormalizedY := 0;
  if (ARegion.Width > 1) and (ARegion.Height > 1) then
  begin
    ANormalizedX := Word(MulDiv(APosition.X - ARegion.Left,
      High(Word), ARegion.Width - 1));
    ANormalizedY := Word(MulDiv(APosition.Y - ARegion.Top,
      High(Word), ARegion.Height - 1));
  end;
end;

function ReadWindowsCursorStateForRegion(const ARegion: TCaptureRegion;
  out AState: TRemoteCursorState): Boolean;
var
  CursorInfo: TCursorInfo;
  CursorHeight: Integer;
  CursorWidth: Integer;
  HotspotX: Integer;
  HotspotY: Integer;
  InRegion: Boolean;
begin
  AState := Default(TRemoteCursorState);
  CursorInfo := Default(TCursorInfo);
  CursorInfo.cbSize := SizeOf(CursorInfo);
  Result := GetCursorInfo(CursorInfo);
  if not Result then
    Exit;
  NormalizeCursorPositionForRegion(CursorInfo.ptScreenPos, ARegion,
    InRegion, AState.NormalizedX, AState.NormalizedY);
  AState.Visible := ((CursorInfo.flags and CURSOR_SHOWING_FLAG) <> 0) and InRegion;
  AState.Shape := DetectCursorShape(CursorInfo.hCursor);
  if not WindowsCursorMetrics(CursorInfo.hCursor, CursorWidth, CursorHeight,
    HotspotX, HotspotY) then
  begin
    CursorWidth := GetSystemMetrics(SM_CXCURSOR);
    CursorHeight := GetSystemMetrics(SM_CYCURSOR);
    if CursorWidth <= 0 then CursorWidth := 32;
    if CursorHeight <= 0 then CursorHeight := 32;
    HotspotX := 0;
    HotspotY := 0;
  end;
  if CursorWidth > REMOTE_CURSOR_MAX_DIMENSION then
    CursorWidth := REMOTE_CURSOR_MAX_DIMENSION;
  if CursorHeight > REMOTE_CURSOR_MAX_DIMENSION then
    CursorHeight := REMOTE_CURSOR_MAX_DIMENSION;
  if HotspotX < 0 then HotspotX := 0;
  if HotspotY < 0 then HotspotY := 0;
  if HotspotX >= CursorWidth then HotspotX := CursorWidth - 1;
  if HotspotY >= CursorHeight then HotspotY := CursorHeight - 1;
  AState.Width := Word(CursorWidth);
  AState.Height := Word(CursorHeight);
  AState.HotspotX := Word(HotspotX);
  AState.HotspotY := Word(HotspotY);
end;

function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;
var
  IconInfo: TIconInfo;
begin
  AX := 0;
  AY := 0;
  IconInfo := Default(TIconInfo);
  Result := (ACursor <> 0) and GetIconInfo(ACursor, IconInfo);
  if not Result then
    Exit;
  try
    AX := IconInfo.xHotspot;
    AY := IconInfo.yHotspot;
  finally
    if IconInfo.hbmMask <> 0 then
      DeleteObject(IconInfo.hbmMask);
    if IconInfo.hbmColor <> 0 then
      DeleteObject(IconInfo.hbmColor);
  end;
end;

function WindowsCursorMetrics(ACursor: HCURSOR; out AWidth, AHeight,
  AHotspotX, AHotspotY: Integer): Boolean;
var
  BitmapInfo: Windows.TBitmap;
  IconInfo: TIconInfo;
  SourceBitmap: HBITMAP;
begin
  AWidth := 0;
  AHeight := 0;
  AHotspotX := 0;
  AHotspotY := 0;
  BitmapInfo := Default(Windows.TBitmap);
  IconInfo := Default(TIconInfo);
  Result := (ACursor <> 0) and GetIconInfo(ACursor, IconInfo);
  if not Result then
    Exit;
  try
    AHotspotX := IconInfo.xHotspot;
    AHotspotY := IconInfo.yHotspot;
    if IconInfo.hbmColor <> 0 then
      SourceBitmap := IconInfo.hbmColor
    else
      SourceBitmap := IconInfo.hbmMask;
    Result := (SourceBitmap <> 0) and
      (GetObject(SourceBitmap, SizeOf(BitmapInfo), @BitmapInfo) =
      SizeOf(BitmapInfo));
    if not Result then
      Exit;
    AWidth := BitmapInfo.bmWidth;
    AHeight := Abs(BitmapInfo.bmHeight);
    if IconInfo.hbmColor = 0 then
      AHeight := AHeight div 2;
    Result := (AWidth > 0) and (AHeight > 0);
  finally
    if IconInfo.hbmMask <> 0 then
      DeleteObject(IconInfo.hbmMask);
    if IconInfo.hbmColor <> 0 then
      DeleteObject(IconInfo.hbmColor);
  end;
end;

end.
