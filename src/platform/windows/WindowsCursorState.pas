unit WindowsCursorState;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCursorProtocol,
  Windows;

function ReadWindowsCursorState(out AState: TRemoteCursorState): Boolean;
function WindowsCursorHandle(AShape: TRemoteCursorShape): HCURSOR;
function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;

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
var
  CursorInfo: TCursorInfo;
  Height: Integer;
  Width: Integer;
begin
  AState := Default(TRemoteCursorState);
  CursorInfo := Default(TCursorInfo);
  CursorInfo.cbSize := SizeOf(CursorInfo);
  Result := GetCursorInfo(CursorInfo);
  if not Result then
    Exit;
  Width := GetSystemMetrics(SM_CXSCREEN);
  Height := GetSystemMetrics(SM_CYSCREEN);
  AState.Visible := ((CursorInfo.flags and CURSOR_SHOWING_FLAG) <> 0) and
    (CursorInfo.ptScreenPos.X >= 0) and (CursorInfo.ptScreenPos.X < Width) and
    (CursorInfo.ptScreenPos.Y >= 0) and (CursorInfo.ptScreenPos.Y < Height);
  if (Width > 1) and (Height > 1) then
  begin
    AState.NormalizedX := Word(MulDiv(CursorInfo.ptScreenPos.X,
      High(Word), Width - 1));
    AState.NormalizedY := Word(MulDiv(CursorInfo.ptScreenPos.Y,
      High(Word), Height - 1));
  end;
  AState.Shape := DetectCursorShape(CursorInfo.hCursor);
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

end.
