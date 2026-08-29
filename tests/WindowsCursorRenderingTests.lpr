program WindowsCursorRenderingTests;

{$mode objfpc}{$H+}

uses
  Interfaces,
  Graphics,
  LetsAssistCursorProtocol,
  SysUtils,
  Types,
  Windows,
  WindowsCursorBitmapRenderer;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure FillBitmap(ABitmap: Graphics.TBitmap; AColor: TColor);
var
  Bounds: TRect;
begin
  ABitmap.SetSize(160, 160);
  ABitmap.PixelFormat := pf24bit;
  Bounds := Types.Rect(0, 0, ABitmap.Width, ABitmap.Height);
  ABitmap.Canvas.Brush.Color := AColor;
  ABitmap.Canvas.Brush.Style := bsSolid;
  ABitmap.Canvas.FillRect(Bounds);
end;

function CountChangedPixels(ABitmap: Graphics.TBitmap;
  ABackground: COLORREF): Integer;
var
  X: Integer;
  Y: Integer;
begin
  Result := 0;
  for Y := 0 to ABitmap.Height - 1 do
    for X := 0 to ABitmap.Width - 1 do
      if GetPixel(ABitmap.Canvas.Handle, X, Y) <> ABackground then
        Inc(Result);
end;

procedure CheckShapeOnBackground(AShape: TRemoteCursorShape;
  AColor: TColor; ABackground: COLORREF);
var
  SourceBitmap: Graphics.TBitmap;
  TargetBitmap: Graphics.TBitmap;
  ChangedPixels: Integer;
  CursorHeight: Integer;
  CursorWidth: Integer;
  MaximumChangedPixels: Integer;
  State: TRemoteCursorState;
begin
  SourceBitmap := Graphics.TBitmap.Create;
  TargetBitmap := Graphics.TBitmap.Create;
  try
    FillBitmap(SourceBitmap, AColor);
    CopyBitmapToOpaqueCursorTarget(SourceBitmap, TargetBitmap);
    State := Default(TRemoteCursorState);
    State.Visible := True;
    State.NormalizedX := High(Word) div 2;
    State.NormalizedY := High(Word) div 2;
    State.Shape := AShape;
    State.Width := 32;
    State.Height := 32;
    State.HotspotX := 1;
    State.HotspotY := 1;
    DrawRemoteCursorOnBitmap(TargetBitmap, State);
    Check(TargetBitmap.PixelFormat = pf24bit,
      'Cursor target retained an alpha channel');
    Check(GetPixel(TargetBitmap.Canvas.Handle, 0, 0) = ABackground, Format(
      'Opaque conversion changed the background: expected %.8x, found %.8x',
      [ABackground, GetPixel(TargetBitmap.Canvas.Handle, 0, 0)]));
    ChangedPixels := CountChangedPixels(TargetBitmap, ABackground);
    Check(ChangedPixels > 0, 'Cursor was not rendered');
    CursorWidth := GetSystemMetrics(SM_CXCURSOR);
    CursorHeight := GetSystemMetrics(SM_CYCURSOR);
    if CursorWidth < 32 then CursorWidth := 32;
    if CursorHeight < 32 then CursorHeight := 32;
    MaximumChangedPixels := CursorWidth * CursorHeight * 3 div 4;
    Check(ChangedPixels < MaximumChangedPixels, Format(
      'Cursor rendering changed a rectangular background area: shape %d, pixels %d of %d',
      [Ord(AShape), ChangedPixels, CursorWidth * CursorHeight]));
  finally
    TargetBitmap.Free;
    SourceBitmap.Free;
  end;
end;

procedure Run;
var
  Shape: TRemoteCursorShape;
begin
  for Shape := Low(TRemoteCursorShape) to High(TRemoteCursorShape) do
  begin
    CheckShapeOnBackground(Shape, clWhite, RGB(255, 255, 255));
    CheckShapeOnBackground(Shape, clBlack, RGB(0, 0, 0));
  end;
  WriteLn('LetsAssist opaque Windows cursor rendering tests: OK');
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
