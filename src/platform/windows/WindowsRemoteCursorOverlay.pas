unit WindowsRemoteCursorOverlay;

{$mode objfpc}{$H+}

interface

uses
  LetsAssistCaptureIntf,
  LetsAssistCursorProtocol,
  SysUtils,
  Windows;

type
  EWindowsRemoteCursorOverlay = class(Exception);

  TWindowsRemoteCursorOverlay = class
  private
    FCaptureExcluded: Boolean;
    FCursorHandle: HCURSOR;
    FCursorShape: TRemoteCursorShape;
    FOriginalImage: Boolean;
    FHandle: HWND;
    FVisible: Boolean;
    FTargetRegion: TCaptureRegion;
    procedure PaintWindow(ADC: HDC);
  public
    constructor Create;
    destructor Destroy; override;
    procedure Hide;
    procedure Show(const AState: TRemoteCursorState; ANativeCursor: HCURSOR = 0);
    procedure SetTargetRegion(const ARegion: TCaptureRegion);
    property CaptureExcluded: Boolean read FCaptureExcluded;
    property Handle: HWND read FHandle;
    property Visible: Boolean read FVisible;
  end;

procedure CalculateRemoteCursorOverlayPosition(const AState: TRemoteCursorState;
  AScreenWidth, AScreenHeight, AHotspotX, AHotspotY: Integer;
  out AX, AY: Integer);
function PaintRemoteCursorOverlaySurface(ADC: HDC; AWidth,
  AHeight: Integer; ACursor: HCURSOR;
  AShape: TRemoteCursorShape): Boolean;
function RemoteCursorOverlayColorKey: COLORREF;

implementation

uses
  WindowsCursorState,
  WindowsOverlayPlacement;

const
  OVERLAY_COLOR_KEY: COLORREF = $00030201;
  OVERLAY_WINDOW_CLASS = 'LetsAssistRemoteCursorOverlay';
  WINDOWS_LWA_COLORKEY = $00000001;
  WINDOWS_WDA_EXCLUDEFROMCAPTURE = $00000011;
  WINDOWS_WS_EX_LAYERED = $00080000;
  WINDOWS_WS_EX_NOACTIVATE = $08000000;
  WINDOWS_WS_EX_TOOLWINDOW = $00000080;
  WINDOWS_WS_EX_TOPMOST = $00000008;
  WINDOWS_WS_EX_TRANSPARENT = $00000020;

function NativeSetLayeredWindowAttributes(AWindow: HWND; AColorKey: COLORREF;
  AAlpha: Byte; AFlags: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'SetLayeredWindowAttributes';
function NativeSetWindowDisplayAffinity(AWindow: HWND;
  AAffinity: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'SetWindowDisplayAffinity';

function RemoteCursorOverlayColorKey: COLORREF;
begin
  Result := OVERLAY_COLOR_KEY;
end;

procedure MakeIBeamHighContrast(ADC: HDC; AWidth, AHeight: Integer);
var
  CursorPixels: array of Boolean;
  DeltaX: Integer;
  DeltaY: Integer;
  PixelIndex: Integer;
  X: Integer;
  Y: Integer;
begin
  SetLength(CursorPixels, AWidth * AHeight);
  for Y := 0 to AHeight - 1 do
    for X := 0 to AWidth - 1 do
    begin
      PixelIndex := (Y * AWidth) + X;
      CursorPixels[PixelIndex] :=
        GetPixel(ADC, X, Y) <> OVERLAY_COLOR_KEY;
    end;
  for Y := 0 to AHeight - 1 do
    for X := 0 to AWidth - 1 do
      if CursorPixels[(Y * AWidth) + X] then
        for DeltaY := -1 to 1 do
          for DeltaX := -1 to 1 do
            if (X + DeltaX >= 0) and (X + DeltaX < AWidth) and
              (Y + DeltaY >= 0) and (Y + DeltaY < AHeight) and
              not CursorPixels[((Y + DeltaY) * AWidth) + X + DeltaX] then
              SetPixel(ADC, X + DeltaX, Y + DeltaY, RGB(255, 255, 255));
  for Y := 0 to AHeight - 1 do
    for X := 0 to AWidth - 1 do
      if CursorPixels[(Y * AWidth) + X] then
        SetPixel(ADC, X, Y, RGB(0, 0, 0));
end;

function PaintRemoteCursorOverlaySurface(ADC: HDC; AWidth,
  AHeight: Integer; ACursor: HCURSOR;
  AShape: TRemoteCursorShape): Boolean;
var
  Brush: HBRUSH;
  WindowRect: TRect;
begin
  Result := False;
  if (ADC = 0) or (AWidth <= 0) or (AHeight <= 0) or (ACursor = 0) then
    Exit;
  Brush := CreateSolidBrush(OVERLAY_COLOR_KEY);
  if Brush = 0 then
    Exit;
  try
    WindowRect.Left := 0;
    WindowRect.Top := 0;
    WindowRect.Right := AWidth;
    WindowRect.Bottom := AHeight;
    if FillRect(ADC, WindowRect, Brush) = 0 then
      Exit;
    Result := DrawIconEx(ADC, 0, 0, ACursor, AWidth, AHeight,
      0, 0, DI_NORMAL);
    if Result and (AShape = rcsIBeam) then
      MakeIBeamHighContrast(ADC, AWidth, AHeight);
  finally
    DeleteObject(Brush);
  end;
end;

function RemoteCursorOverlayWindowProc(AWindow: HWND; AMessage: UINT;
  AWParam: WPARAM; ALParam: LPARAM): LRESULT; stdcall;
var
  CreateInfo: PCreateStruct;
  Overlay: TWindowsRemoteCursorOverlay;
  PaintInfo: TPaintStruct;
  WindowDc: HDC;
begin
  if AMessage = WM_NCCREATE then
  begin
    CreateInfo := PCreateStruct(Pointer(ALParam));
    SetWindowLongPtr(AWindow, GWLP_USERDATA,
      LONG_PTR(CreateInfo^.lpCreateParams));
  end;
  Overlay := TWindowsRemoteCursorOverlay(
    Pointer(GetWindowLongPtr(AWindow, GWLP_USERDATA)));
  case AMessage of
    WM_ERASEBKGND:
      Exit(1);
    WM_PAINT:
      begin
        WindowDc := BeginPaint(AWindow, PaintInfo);
        try
          if Assigned(Overlay) then
            Overlay.PaintWindow(WindowDc);
        finally
          EndPaint(AWindow, PaintInfo);
        end;
        Exit(0);
      end;
    WM_NCDESTROY:
      SetWindowLongPtr(AWindow, GWLP_USERDATA, 0);
  end;
  Result := DefWindowProc(AWindow, AMessage, AWParam, ALParam);
end;

procedure RegisterRemoteCursorOverlayWindowClass;
var
  ErrorCode: DWORD;
  WindowClass: TWndClassEx;
begin
  WindowClass := Default(TWndClassEx);
  WindowClass.cbSize := SizeOf(WindowClass);
  WindowClass.lpfnWndProc := @RemoteCursorOverlayWindowProc;
  WindowClass.hInstance := HInstance;
  WindowClass.lpszClassName := OVERLAY_WINDOW_CLASS;
  if RegisterClassEx(WindowClass) <> 0 then
    Exit;
  ErrorCode := GetLastError;
  if ErrorCode <> ERROR_CLASS_ALREADY_EXISTS then
    raise EWindowsRemoteCursorOverlay.CreateFmt(
      'Remote cursor overlay class registration failed: %s',
      [SysErrorMessage(ErrorCode)]);
end;

procedure CalculateRemoteCursorOverlayPosition(const AState: TRemoteCursorState;
  AScreenWidth, AScreenHeight, AHotspotX, AHotspotY: Integer;
  out AX, AY: Integer);
begin
  if (AScreenWidth <= 1) or (AScreenHeight <= 1) then
    raise EArgumentOutOfRangeException.Create('Screen dimensions are invalid');
  AX := MulDiv(AState.NormalizedX, AScreenWidth - 1, High(Word)) - AHotspotX;
  AY := MulDiv(AState.NormalizedY, AScreenHeight - 1, High(Word)) - AHotspotY;
end;

constructor TWindowsRemoteCursorOverlay.Create;
var
  ExtendedStyle: DWORD;
begin
  inherited Create;
  RegisterRemoteCursorOverlayWindowClass;
  ExtendedStyle := WINDOWS_WS_EX_LAYERED or WINDOWS_WS_EX_NOACTIVATE or
    WINDOWS_WS_EX_TOOLWINDOW or WINDOWS_WS_EX_TOPMOST or
    WINDOWS_WS_EX_TRANSPARENT;
  FHandle := CreateWindowEx(ExtendedStyle, OVERLAY_WINDOW_CLASS, nil, WS_POPUP,
    0, 0, 1, 1, 0, 0, HInstance, Self);
  if FHandle = 0 then
    raise EWindowsRemoteCursorOverlay.CreateFmt(
      'Remote cursor overlay creation failed: %s', [SysErrorMessage(GetLastError)]);
  if not NativeSetLayeredWindowAttributes(FHandle, OVERLAY_COLOR_KEY, 255,
    WINDOWS_LWA_COLORKEY) then
  begin
    DestroyWindow(FHandle);
    FHandle := 0;
    raise EWindowsRemoteCursorOverlay.CreateFmt(
      'Remote cursor overlay transparency failed: %s',
      [SysErrorMessage(GetLastError)]);
  end;
  FCaptureExcluded := NativeSetWindowDisplayAffinity(FHandle,
    WINDOWS_WDA_EXCLUDEFROMCAPTURE);
  FTargetRegion := CreateCaptureRegion(0, 0, GetSystemMetrics(SM_CXSCREEN),
    GetSystemMetrics(SM_CYSCREEN));
end;

destructor TWindowsRemoteCursorOverlay.Destroy;
begin
  if FHandle <> 0 then
  begin
    ShowWindow(FHandle, SW_HIDE);
    DestroyWindow(FHandle);
    FHandle := 0;
  end;
  inherited Destroy;
end;

procedure TWindowsRemoteCursorOverlay.Hide;
begin
  if (FHandle <> 0) and IsWindowVisible(FHandle) then
    ShowWindow(FHandle, SW_HIDE);
  FVisible := False;
end;

procedure TWindowsRemoteCursorOverlay.PaintWindow(ADC: HDC);
var
  WindowRect: TRect;
  Shape:TRemoteCursorShape;
begin
  if (ADC = 0) or not GetClientRect(FHandle, WindowRect) then
    Exit;
  Shape:=FCursorShape;
  if FOriginalImage then Shape:=rcsArrow; { Do not recolor assisted artwork. }
  PaintRemoteCursorOverlaySurface(ADC, WindowRect.Right - WindowRect.Left,
    WindowRect.Bottom - WindowRect.Top, FCursorHandle, Shape);
end;

procedure TWindowsRemoteCursorOverlay.SetTargetRegion(
  const ARegion: TCaptureRegion);
begin
  ValidateCaptureRegion(ARegion);
  if (FTargetRegion.Left = ARegion.Left) and
    (FTargetRegion.Top = ARegion.Top) and
    (FTargetRegion.Width = ARegion.Width) and
    (FTargetRegion.Height = ARegion.Height) then
    Exit;
  FTargetRegion := ARegion;
  Hide;
end;

procedure TWindowsRemoteCursorOverlay.Show(const AState: TRemoteCursorState; ANativeCursor: HCURSOR);
var
  CursorHandle: HCURSOR;
  Height: Integer;
  HotspotX: Integer;
  HotspotY: Integer;
  NeedsRedraw: Boolean;
  PositionX: Integer;
  PositionY: Integer;
  ScreenHeight: Integer;
  ScreenWidth: Integer;
  Width: Integer;
  Bounds: TRect;
begin
  if FHandle = 0 then
    Exit;
  if not AState.Visible then
  begin
    Hide;
    Exit;
  end;
  CursorHandle := ANativeCursor;
  if CursorHandle = 0 then CursorHandle := WindowsCursorHandle(AState.Shape);
  if CursorHandle = 0 then
  begin
    Hide;
    Exit;
  end;
  HotspotX := AState.HotspotX;
  HotspotY := AState.HotspotY;
  ScreenWidth := FTargetRegion.Width;
  ScreenHeight := FTargetRegion.Height;
  Width := AState.Width;
  Height := AState.Height;
  CalculateRemoteCursorOverlayPosition(AState, ScreenWidth, ScreenHeight,
    HotspotX, HotspotY, PositionX, PositionY);
  Inc(PositionX, FTargetRegion.Left);
  Inc(PositionY, FTargetRegion.Top);
  Bounds := Default(TRect);
  GetWindowRect(FHandle, Bounds);
  NeedsRedraw := not IsWindowVisible(FHandle) or
    (Bounds.Right - Bounds.Left <> Width) or
    (Bounds.Bottom - Bounds.Top <> Height) or (FCursorHandle <> CursorHandle) or
    (FCursorShape <> AState.Shape) or
    (FOriginalImage<>((ANativeCursor<>0) and (AState.ImageID<>0)));
  FCursorHandle := CursorHandle;
  FCursorShape := AState.Shape;
  FOriginalImage:=(ANativeCursor<>0) and (AState.ImageID<>0);
  if not ShowOverlayAt(FHandle, PositionX, PositionY, Width, Height) then Exit;
  if NeedsRedraw then
    RedrawWindow(FHandle, nil, 0, RDW_INVALIDATE or RDW_UPDATENOW or
      RDW_NOERASE);
  FVisible := IsWindowVisible(FHandle);
end;

end.
