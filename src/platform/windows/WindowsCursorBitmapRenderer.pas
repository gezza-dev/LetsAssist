unit WindowsCursorBitmapRenderer;

{$mode objfpc}{$H+}

interface

uses
  Graphics,
  LetsAssistCursorProtocol;

procedure CopyBitmapToOpaqueCursorTarget(ASource,
  ADestination: Graphics.TBitmap);
procedure DrawRemoteCursorOnBitmap(ABitmap: Graphics.TBitmap;
  const AState: TRemoteCursorState);

implementation

uses
  SysUtils,
  Windows,
  WindowsCursorState;

procedure CopyBitmapToOpaqueCursorTarget(ASource,
  ADestination: Graphics.TBitmap);
begin
  if (ASource = nil) or (ADestination = nil) then
    raise EArgumentNilException.Create('Cursor source or target is not assigned');
  if (ASource.Width <= 0) or (ASource.Height <= 0) then
    raise EArgumentOutOfRangeException.Create(
      'Cursor source bitmap dimensions are invalid');
  ADestination.PixelFormat := pf24bit;
  ADestination.SetSize(ASource.Width, ASource.Height);
  ADestination.Canvas.Draw(0, 0, ASource);
end;

procedure DrawRemoteCursorOnBitmap(ABitmap: Graphics.TBitmap;
  const AState: TRemoteCursorState);
var
  CursorHandle: HCURSOR;
  CursorX: Integer;
  CursorY: Integer;
  HotspotX: Integer;
  HotspotY: Integer;
begin
  if ABitmap = nil then
    raise EArgumentNilException.Create('Cursor target bitmap is not assigned');
  if (ABitmap.Width <= 0) or (ABitmap.Height <= 0) or
    (ABitmap.PixelFormat <> pf24bit) then
    raise EArgumentOutOfRangeException.Create(
      'Cursor target bitmap must be a nonempty opaque 24-bit bitmap');
  if not AState.Visible then
    Exit;
  CursorHandle := WindowsCursorHandle(AState.Shape);
  if CursorHandle = 0 then
    raise Exception.Create('Windows system cursor is unavailable');
  CursorX := MulDiv(AState.NormalizedX, ABitmap.Width - 1, High(Word));
  CursorY := MulDiv(AState.NormalizedY, ABitmap.Height - 1, High(Word));
  if not WindowsCursorHotspot(CursorHandle, HotspotX, HotspotY) then
  begin
    HotspotX := 0;
    HotspotY := 0;
  end;
  if not DrawIconEx(ABitmap.Canvas.Handle, CursorX - HotspotX,
    CursorY - HotspotY, CursorHandle, 0, 0, 0, 0, DI_NORMAL) then
    raise Exception.CreateFmt('Windows cursor rendering failed: %s',
      [SysErrorMessage(GetLastError)]);
end;

end.
