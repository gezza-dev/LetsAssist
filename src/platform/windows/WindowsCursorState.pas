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
function WindowsCursorShape(ACursor: HCURSOR): TRemoteCursorShape;
procedure ReadWindowsCursorImage(ACursor: HCURSOR; var AState: TRemoteCursorState);
function WindowsCursorHotspot(ACursor: HCURSOR; out AX, AY: Integer): Boolean;
function WindowsCursorMetrics(ACursor: HCURSOR; out AWidth, AHeight,
  AHotspotX, AHotspotY: Integer): Boolean;

implementation

uses SysUtils, Math;

procedure ReadWindowsCursorImage(ACursor: HCURSOR; var AState: TRemoteCursorState);
var
  Info: TBitmapInfo;
  ColorDC, MaskDC: HDC;
  ColorBitmap, MaskBitmap, OldColor, OldMask: HGDIOBJ;
  ColorBits, MaskBits: Pointer;
  I, J, Alpha, W, H: Integer;
  Scale: Double;
  Pixels: TBytes;
begin
  if (ACursor = 0) or (AState.Width = 0) or (AState.Height = 0) then Exit;
  Scale := Min(1, REMOTE_CURSOR_MAX_IMAGE_DIMENSION / Max(AState.Width, AState.Height));
  W := Max(1, Round(AState.Width * Scale));
  H := Max(1, Round(AState.Height * Scale));
  ColorDC := CreateCompatibleDC(0); MaskDC := CreateCompatibleDC(0);
  ColorBitmap := 0; MaskBitmap := 0; OldColor := 0; OldMask := 0;
  try
    if (ColorDC = 0) or (MaskDC = 0) then Exit;
    Info := Default(TBitmapInfo);
    Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
    Info.bmiHeader.biWidth := W; Info.bmiHeader.biHeight := -H;
    Info.bmiHeader.biPlanes := 1; Info.bmiHeader.biBitCount := 32;
    ColorBitmap := CreateDIBSection(ColorDC, Info, DIB_RGB_COLORS, ColorBits, 0, 0);
    MaskBitmap := CreateDIBSection(MaskDC, Info, DIB_RGB_COLORS, MaskBits, 0, 0);
    if (ColorBitmap = 0) or (MaskBitmap = 0) then Exit;
    OldColor := SelectObject(ColorDC, ColorBitmap);
    OldMask := SelectObject(MaskDC, MaskBitmap);
    FillChar(ColorBits^, W * H * 4, 0); FillChar(MaskBits^, W * H * 4, 0);
    if not DrawIconEx(ColorDC, 0, 0, ACursor, W, H, 0, 0, DI_NORMAL) or
      not DrawIconEx(MaskDC, 0, 0, ACursor, W, H, 0, 0, DI_MASK) then Exit;
    GdiFlush;
    SetLength(Pixels, W * H * 4); Move(ColorBits^, Pixels[0], Length(Pixels));
    for I := 0 to W * H - 1 do
    begin
      J := I * 4; Alpha := Pixels[J + 3];
      if Alpha = 0 then
      begin
        { Legacy monochrome cursors have an AND/XOR mask, not alpha. Preserve
          opaque black and white pixels, with transparent pixels outside. }
        if (PByte(MaskBits)[J] = 0) or (Pixels[J] <> 0) or
          (Pixels[J + 1] <> 0) or (Pixels[J + 2] <> 0) then Pixels[J + 3] := 255;
      end
      else if Alpha < 255 then
      begin
        Pixels[J] := Min(255, (Integer(Pixels[J]) * 255 + Alpha div 2) div Alpha);
        Pixels[J + 1] := Min(255, (Integer(Pixels[J + 1]) * 255 + Alpha div 2) div Alpha);
        Pixels[J + 2] := Min(255, (Integer(Pixels[J + 2]) * 255 + Alpha div 2) div Alpha);
      end;
    end;
    AState.ImageWidth := W; AState.ImageHeight := H;
    AState.ImageHotspotX := Min(W - 1, Round(AState.HotspotX * Scale));
    AState.ImageHotspotY := Min(H - 1, Round(AState.HotspotY * Scale));
    AState.ImagePixels := Pixels; AState.ImageID := CursorImageFingerprint(AState);
  finally
    if OldColor <> 0 then SelectObject(ColorDC, OldColor);
    if OldMask <> 0 then SelectObject(MaskDC, OldMask);
    if ColorBitmap <> 0 then DeleteObject(ColorBitmap);
    if MaskBitmap <> 0 then DeleteObject(MaskBitmap);
    if ColorDC <> 0 then DeleteDC(ColorDC);
    if MaskDC <> 0 then DeleteDC(MaskDC);
  end;
end;

type
  TCursorResourceInfo = record
    cbSize: DWORD;
    fIcon: BOOL;
    xHotspot, yHotspot: DWORD;
    hbmMask, hbmColor: HBITMAP;
    wResID: WORD;
    szModName, szResName: array[0..MAX_PATH - 1] of WideChar;
  end;

function NativeGetIconInfoExW(AIcon: HICON; var AInfo: TCursorResourceInfo): BOOL;
  stdcall; external 'user32.dll' name 'GetIconInfoExW';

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

function SameCursorBitmap(A, B: HBITMAP): Boolean;
var
  LeftInfo, RightInfo: Windows.TBitmap;
  LeftBits, RightBits: TBytes;
  Count: Integer;
begin
  if (A = 0) or (B = 0) then Exit(A = B);
  Result := False;
  if (GetObject(A, SizeOf(LeftInfo), @LeftInfo) <> SizeOf(LeftInfo)) or
    (GetObject(B, SizeOf(RightInfo), @RightInfo) <> SizeOf(RightInfo)) then Exit;
  if (LeftInfo.bmWidth <> RightInfo.bmWidth) or
    (LeftInfo.bmHeight <> RightInfo.bmHeight) or
    (LeftInfo.bmWidthBytes <> RightInfo.bmWidthBytes) or
    (LeftInfo.bmPlanes <> RightInfo.bmPlanes) or
    (LeftInfo.bmBitsPixel <> RightInfo.bmBitsPixel) then Exit;
  Count := LeftInfo.bmWidthBytes * Abs(LeftInfo.bmHeight);
  if (Count <= 0) or (Count > 4 * 1024 * 1024) then Exit;
  SetLength(LeftBits, Count);
  SetLength(RightBits, Count);
  Result := (GetBitmapBits(A, Count, @LeftBits[0]) = Count) and
    (GetBitmapBits(B, Count, @RightBits[0]) = Count) and
    CompareMem(@LeftBits[0], @RightBits[0], Count);
end;

function WindowsCursorShape(ACursor: HCURSOR): TRemoteCursorShape;
var
  Shape: TRemoteCursorShape;
  Info: TCursorResourceInfo;
  Reference: TIconInfo;
  ModuleName: string;
begin
  if ACursor = 0 then Exit(rcsArrow);
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
    if ACursor = WindowsCursorHandle(Shape) then
      Exit(Shape);
  Result := rcsArrow;
  Info := Default(TCursorResourceInfo);
  Info.cbSize := SizeOf(Info);
  if not NativeGetIconInfoExW(ACursor, Info) then Exit;
  try
    ModuleName := LowerCase(ExtractFileName(UTF8Encode(UnicodeString(PWideChar(@Info.szModName[0])))));
    { Header controls (including Explorer) own their divider cursors. They are
      not IDC_SIZEWE handles, even though they mean horizontal resizing. }
    if (ModuleName = 'comctl32.dll') and (Info.wResID in [106, 107]) then
      Exit(rcsSizeWE);
    if (ModuleName = 'user32') or (ModuleName = 'user32.dll') then
      case Info.wResID of
        CURSOR_ID_ARROW: Exit(rcsArrow);
        CURSOR_ID_IBEAM: Exit(rcsIBeam);
        CURSOR_ID_WAIT: Exit(rcsWait);
        CURSOR_ID_CROSS: Exit(rcsCross);
        CURSOR_ID_UP: Exit(rcsUpArrow);
        CURSOR_ID_SIZENWSE: Exit(rcsSizeNWSE);
        CURSOR_ID_SIZENESW: Exit(rcsSizeNESW);
        CURSOR_ID_SIZEWE: Exit(rcsSizeWE);
        CURSOR_ID_SIZENS: Exit(rcsSizeNS);
        CURSOR_ID_SIZEALL: Exit(rcsSizeAll);
        CURSOR_ID_NO: Exit(rcsNo);
        CURSOR_ID_HAND: Exit(rcsHand);
        CURSOR_ID_APPSTARTING: Exit(rcsAppStarting);
      end;
    { CopyIcon/CopyImage strip resource metadata. Compare exact native pixels
      and hotspots, never infer a resize shape from approximate geometry. }
    for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
    begin
      Reference := Default(TIconInfo);
      if not GetIconInfo(WindowsCursorHandle(Shape), Reference) then Continue;
      try
        if (Info.xHotspot = Reference.xHotspot) and
          (Info.yHotspot = Reference.yHotspot) and
          SameCursorBitmap(Info.hbmMask, Reference.hbmMask) and
          SameCursorBitmap(Info.hbmColor, Reference.hbmColor) then Exit(Shape);
      finally
        if Reference.hbmMask <> 0 then DeleteObject(Reference.hbmMask);
        if Reference.hbmColor <> 0 then DeleteObject(Reference.hbmColor);
      end;
    end;
  finally
    if Info.hbmMask <> 0 then DeleteObject(Info.hbmMask);
    if Info.hbmColor <> 0 then DeleteObject(Info.hbmColor);
  end;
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
  AState.Shape := WindowsCursorShape(CursorInfo.hCursor);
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
  ReadWindowsCursorImage(CursorInfo.hCursor, AState);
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
