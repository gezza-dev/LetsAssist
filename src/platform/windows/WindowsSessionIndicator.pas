unit WindowsSessionIndicator;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Windows;

type
  EWindowsSessionIndicator = class(Exception);

  TWindowsSessionIndicator = class
  private
    FCaptureExcluded: Boolean;
    FControlActive: Boolean;
    FHandle: HWND;
    FVisible: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Hide;
    procedure Show(AControlActive: Boolean);
    property CaptureExcluded: Boolean read FCaptureExcluded;
    { The window itself, so a test can ask Windows whether it is on screen
      rather than asking this object whether it believes it is. The strip has
      outlived a session more than once, and Visible below is exactly the
      belief that would be wrong in that case. }
    property Handle: HWND read FHandle;
    property Visible: Boolean read FVisible;
  end;

procedure CalculateSessionIndicatorPosition(AScreenWidth, AIndicatorWidth,
  ATopMargin: Integer; out AX, AY: Integer);

implementation

const
  INDICATOR_HEIGHT = 28;
  INDICATOR_TOP_MARGIN = 8;
  INDICATOR_WIDTH = 360;
  WINDOWS_LWA_ALPHA = $00000002;
  WINDOWS_SS_CENTER = $00000001;
  WINDOWS_SS_CENTERIMAGE = $00000200;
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

procedure CalculateSessionIndicatorPosition(AScreenWidth, AIndicatorWidth,
  ATopMargin: Integer; out AX, AY: Integer);
begin
  if (AScreenWidth <= 0) or (AIndicatorWidth <= 0) or
    (AIndicatorWidth > AScreenWidth) or (ATopMargin < 0) then
    raise EArgumentOutOfRangeException.Create(
      'Session indicator dimensions are invalid');
  AX := (AScreenWidth - AIndicatorWidth) div 2;
  AY := ATopMargin;
end;

constructor TWindowsSessionIndicator.Create;
var
  ExtendedStyle: DWORD;
  Style: DWORD;
begin
  inherited Create;
  ExtendedStyle := WINDOWS_WS_EX_LAYERED or WINDOWS_WS_EX_NOACTIVATE or
    WINDOWS_WS_EX_TOOLWINDOW or WINDOWS_WS_EX_TOPMOST or
    WINDOWS_WS_EX_TRANSPARENT;
  Style := WS_POPUP or WS_BORDER or WINDOWS_SS_CENTER or
    WINDOWS_SS_CENTERIMAGE;
  FHandle := CreateWindowEx(ExtendedStyle, 'STATIC',
    'LetsAssist session active', Style, 0, 0, INDICATOR_WIDTH,
    INDICATOR_HEIGHT, 0, 0, HInstance, nil);
  if FHandle = 0 then
    raise EWindowsSessionIndicator.CreateFmt(
      'Session indicator creation failed: %s', [SysErrorMessage(GetLastError)]);
  if not NativeSetLayeredWindowAttributes(FHandle, 0, 230,
    WINDOWS_LWA_ALPHA) then
  begin
    DestroyWindow(FHandle);
    FHandle := 0;
    raise EWindowsSessionIndicator.CreateFmt(
      'Session indicator transparency failed: %s',
      [SysErrorMessage(GetLastError)]);
  end;
  SendMessage(FHandle, WM_SETFONT, WPARAM(GetStockObject(DEFAULT_GUI_FONT)), 1);
  FCaptureExcluded := NativeSetWindowDisplayAffinity(FHandle,
    WINDOWS_WDA_EXCLUDEFROMCAPTURE);
end;

destructor TWindowsSessionIndicator.Destroy;
begin
  if FHandle <> 0 then
  begin
    ShowWindow(FHandle, SW_HIDE);
    DestroyWindow(FHandle);
    FHandle := 0;
  end;
  inherited Destroy;
end;

procedure TWindowsSessionIndicator.Hide;
begin
  if (FHandle <> 0) and FVisible then
    ShowWindow(FHandle, SW_HIDE);
  FVisible := False;
end;

procedure TWindowsSessionIndicator.Show(AControlActive: Boolean);
var
  PositionX: Integer;
  PositionY: Integer;
begin
  if FHandle = 0 then
    Exit;
  if not FVisible or (FControlActive <> AControlActive) then
  begin
    if AControlActive then
      SetWindowText(FHandle, 'LetsAssist remote control active')
    else
      SetWindowText(FHandle, 'LetsAssist session active');
    FControlActive := AControlActive;
  end;
  CalculateSessionIndicatorPosition(GetSystemMetrics(SM_CXSCREEN),
    INDICATOR_WIDTH, INDICATOR_TOP_MARGIN, PositionX, PositionY);
  SetWindowPos(FHandle, HWND_TOPMOST, PositionX, PositionY, INDICATOR_WIDTH,
    INDICATOR_HEIGHT, SWP_NOACTIVATE or SWP_SHOWWINDOW);
  FVisible := True;
end;

end.
