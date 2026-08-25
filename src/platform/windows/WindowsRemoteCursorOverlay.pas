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
    FHandle: HWND;
    FVisible: Boolean;
    FTargetRegion: TCaptureRegion;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Hide;
    procedure Show(const AState: TRemoteCursorState);
    procedure SetTargetRegion(const ARegion: TCaptureRegion);
    property CaptureExcluded: Boolean read FCaptureExcluded;
    property Visible: Boolean read FVisible;
  end;

procedure CalculateRemoteCursorOverlayPosition(const AState: TRemoteCursorState;
  AScreenWidth, AScreenHeight, AHotspotX, AHotspotY: Integer;
  out AX, AY: Integer);

implementation

uses
  WindowsCursorState;

const
  OVERLAY_COLOR_KEY: COLORREF = $00030201;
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
  ExtendedStyle := WINDOWS_WS_EX_LAYERED or WINDOWS_WS_EX_NOACTIVATE or
    WINDOWS_WS_EX_TOOLWINDOW or WINDOWS_WS_EX_TOPMOST or
    WINDOWS_WS_EX_TRANSPARENT;
  FHandle := CreateWindowEx(ExtendedStyle, 'STATIC', nil, WS_POPUP,
    0, 0, 1, 1, 0, 0, HInstance, nil);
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
  if (FHandle <> 0) and FVisible then
    ShowWindow(FHandle, SW_HIDE);
  FVisible := False;
end;

procedure TWindowsRemoteCursorOverlay.SetTargetRegion(
  const ARegion: TCaptureRegion);
begin
  ValidateCaptureRegion(ARegion);
  FTargetRegion := ARegion;
  Hide;
end;

procedure TWindowsRemoteCursorOverlay.Show(const AState: TRemoteCursorState);
var
  Brush: HBRUSH;
  CursorHandle: HCURSOR;
  Height: Integer;
  HotspotX: Integer;
  HotspotY: Integer;
  PositionX: Integer;
  PositionY: Integer;
  ScreenHeight: Integer;
  ScreenWidth: Integer;
  WindowDc: HDC;
  WindowRect: TRect;
  Width: Integer;
begin
  if FHandle = 0 then
    Exit;
  if not AState.Visible then
  begin
    Hide;
    Exit;
  end;
  CursorHandle := WindowsCursorHandle(AState.Shape);
  if not WindowsCursorHotspot(CursorHandle, HotspotX, HotspotY) then
  begin
    HotspotX := 0;
    HotspotY := 0;
  end;
  ScreenWidth := FTargetRegion.Width;
  ScreenHeight := FTargetRegion.Height;
  Width := GetSystemMetrics(SM_CXCURSOR);
  Height := GetSystemMetrics(SM_CYCURSOR);
  if Width < 32 then Width := 32;
  if Height < 32 then Height := 32;
  CalculateRemoteCursorOverlayPosition(AState, ScreenWidth, ScreenHeight,
    HotspotX, HotspotY, PositionX, PositionY);
  Inc(PositionX, FTargetRegion.Left);
  Inc(PositionY, FTargetRegion.Top);
  SetWindowPos(FHandle, HWND_TOPMOST, PositionX, PositionY, Width, Height,
    SWP_NOACTIVATE or SWP_SHOWWINDOW);
  WindowDc := GetDC(FHandle);
  if WindowDc <> 0 then
  begin
    Brush := CreateSolidBrush(OVERLAY_COLOR_KEY);
    try
      WindowRect.Left := 0;
      WindowRect.Top := 0;
      WindowRect.Right := Width;
      WindowRect.Bottom := Height;
      FillRect(WindowDc, WindowRect, Brush);
      DrawIconEx(WindowDc, 0, 0, CursorHandle, 0, 0, 0, 0, DI_NORMAL);
    finally
      DeleteObject(Brush);
      ReleaseDC(FHandle, WindowDc);
    end;
  end;
  FVisible := True;
end;

end.
