unit WindowsSessionIndicator;

{$mode objfpc}{$H+}

interface

uses SysUtils, Types, Windows, LetsAssistLog, LetsAssistSessionIndicator, LetsAssistCaptureIntf,
  WindowsLocalBannerInput;

const
  SESSION_INDICATOR_BACKGROUND = $00C2F4FF; { RGB(255,244,194), light yellow }

type
  EWindowsSessionIndicator = class(Exception);

  TWindowsSessionIndicator = class(TSessionIndicator)
  private
    FLogger: ILogger;
    FPowerNotification: THandle;
    FDisplayState: DWORD;
    FCaptureExcluded: Boolean;
    FControlActive: Boolean;
    FHandle: HWND;
    FBorderHandle: HWND;
    FTargetRegion: TCaptureRegion;
    FBorderColor: COLORREF;
    FVisible: Boolean;
    FFont: HFONT;
    FDpi: UINT;
    FFontDirty: Boolean;
    FLayoutDirty: Boolean;
    FScreenWidth: Integer;
    FWidth, FHeight: Integer;
    FText: UnicodeString;
    FLocalInput: TWindowsLocalBannerInput;
    FInputCookie: WPARAM;
    FNextInputAttempt: QWord;
    procedure DiagnoseMessage(AMessage: UINT; AWParam: WPARAM; ALParam: LPARAM);
    procedure Diagnostic(const AText: string);
    procedure PaintWindow(AWindow: HWND; ADC: HDC);
    procedure ShowBorder;
  public
    constructor Create(ALogger: ILogger = nil);
    destructor Destroy; override;
    procedure Hide; override;
    procedure Show(AControlActive: Boolean); override;
    procedure SetTargetRegion(const ARegion: TCaptureRegion);
    property CaptureExcluded: Boolean read FCaptureExcluded;
    { Expose the native handle so tests verify Windows state and rendering. }
    property Handle: HWND read FHandle;
    property BorderHandle: HWND read FBorderHandle;
    property Visible: Boolean read FVisible;
    property LocalInput: TWindowsLocalBannerInput read FLocalInput;
  end;

procedure CalculateSessionIndicatorPosition(AScreenWidth, AIndicatorWidth,
  ATopMargin: Integer; out AX, AY: Integer);
function CreateSessionIndicatorFont(ADpi: UINT): HFONT;
procedure MeasureSessionIndicator(ADC: HDC; const AText: UnicodeString;
  ADpi: UINT; AMaximumWidth: Integer; out AWidth, AHeight: Integer);
procedure PaintSessionIndicator(ADC: HDC; const AText: UnicodeString;
  ADpi: UINT; const ABounds: TRect);

implementation

uses WindowsOverlayPlacement, LetsAssistStrings, WindowsBannerText;

const
  INDICATOR_WINDOW_CLASS = 'LetsAssistSessionIndicator';
  INDICATOR_TOP_MARGIN = SESSION_INDICATOR_TOP_MARGIN;
  INDICATOR_PADDING_X = SESSION_INDICATOR_PADDING_X;
  INDICATOR_PADDING_Y = SESSION_INDICATOR_PADDING_Y;
  WINDOWS_WM_DPICHANGED = $02E0;
  SESSION_DISPLAY_STATUS: TGUID = '{2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5}';
  BORDER_COLOR_KEY = $00FF00FF;

type
  PDisplayPowerSetting = ^TDisplayPowerSetting;
  TDisplayPowerSetting = packed record
    Setting: TGUID;
    DataLength: DWORD;
    State: DWORD;
  end;

function NativeRegisterPowerSettingNotification(ARecipient: THandle;
  const ASetting: TGUID; AFlags: DWORD): THandle; stdcall;
  external 'user32.dll' name 'RegisterPowerSettingNotification';
function NativeUnregisterPowerSettingNotification(AHandle: THandle): BOOL; stdcall;
  external 'user32.dll' name 'UnregisterPowerSettingNotification';

procedure TWindowsSessionIndicator.Diagnostic(const AText: string);
begin
  try
    if Assigned(FLogger) then FLogger.Log(llInfo, 'Display diagnostic: ' + AText);
  except
    { Diagnostics in a native window callback must never escape through Win32. }
  end;
end;

procedure TWindowsSessionIndicator.DiagnoseMessage(AMessage: UINT;
  AWParam: WPARAM; ALParam: LPARAM);
var
  Setting: PDisplayPowerSetting;
begin
  try
    case AMessage of
      WM_DISPLAYCHANGE:
        Diagnostic(Format('WM_DISPLAYCHANGE %dx%d, depth %d',
          [Word(ALParam), Word(QWord(ALParam) shr 16), AWParam]));
      WM_POWERBROADCAST:
        if (AWParam = $8013) and (ALParam <> 0) then
        begin
          Setting := PDisplayPowerSetting(Pointer(ALParam));
          if CompareMem(@Setting^.Setting, @SESSION_DISPLAY_STATUS, SizeOf(TGUID)) and
            (Setting^.DataLength = SizeOf(DWORD)) and
            (Setting^.State <> FDisplayState) then
          begin
            FDisplayState := Setting^.State;
            Diagnostic(Format('session display state %d (0 off, 1 on, 2 dimmed)',
              [FDisplayState]));
          end;
        end
        else Diagnostic(Format('WM_POWERBROADCAST event 0x%x', [AWParam]));
      WINDOWS_WM_DPICHANGED:
        Diagnostic(Format('DPI changed to %d', [Word(AWParam)]));
      WM_SETTINGCHANGE: Diagnostic(Format('settings changed action %d', [AWParam]));
    end;
  except
    { Do not turn a diagnostic failure into a display/window failure. }
  end;
end;

function NativeSetLayeredWindowAttributes(AWindow: HWND; AColorKey: COLORREF;
  AAlpha: Byte; AFlags: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'SetLayeredWindowAttributes';
function NativeSetWindowDisplayAffinity(AWindow: HWND;
  AAffinity: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'SetWindowDisplayAffinity';
function NativeGetDpiForWindow(AWindow: HWND): UINT; stdcall;
  external 'user32.dll' name 'GetDpiForWindow';
function NativeSystemParametersInfoForDpi(AAction, AParam: UINT; AData: Pointer;
  AFlags, ADpi: UINT): BOOL; stdcall;
  external 'user32.dll' name 'SystemParametersInfoForDpi';

function CreateSessionIndicatorFont(ADpi: UINT): HFONT;
var
  FontInfo: TLogFontW;
begin
  FontInfo := Default(TLogFontW);
  { Use the user's desktop text font at the window DPI; this API takes a
    Unicode LOGFONT even though this project otherwise uses ANSI Win32 names. }
  if not NativeSystemParametersInfoForDpi(SPI_GETICONTITLELOGFONT,
    SizeOf(FontInfo), @FontInfo, 0, ADpi) then
  begin
    FontInfo.lfHeight := -MulDiv(9, ADpi, 72);
    FontInfo.lfWeight := FW_NORMAL;
    FontInfo.lfCharSet := DEFAULT_CHARSET;
    Move(PWideChar(UnicodeString('Segoe UI'))^, FontInfo.lfFaceName[0],
      8 * SizeOf(WideChar));
  end;
  { Greyscale antialiasing stays readable on a layered window, including while
    screen sharing temporarily disables ClearType. }
  FontInfo.lfQuality := ANTIALIASED_QUALITY;
  Result := CreateFontIndirectW(FontInfo);
  if Result = 0 then
    raise EWindowsSessionIndicator.Create('Session indicator font creation failed');
end;

procedure MeasureSessionIndicator(ADC: HDC; const AText: UnicodeString;
  ADpi: UINT; AMaximumWidth: Integer; out AWidth, AHeight: Integer);
var
  TextSize: TSize;
  Bounds: TRect;
  PaddingX, PaddingY: Integer;
begin
  PaddingX := MulDiv(INDICATOR_PADDING_X, ADpi, 96);
  PaddingY := MulDiv(INDICATOR_PADDING_Y, ADpi, 96);
  if (ADC = 0) or (ADpi = 0) or (AMaximumWidth <= 2 * PaddingX) then
    raise EWindowsSessionIndicator.Create('Session indicator layout is invalid');
  if MeasureBannerText(ADC,AText,AMaximumWidth-2*PaddingX,TextSize) then begin
    AWidth:=TextSize.cx+2*PaddingX+2;
    if AWidth>AMaximumWidth then AWidth:=AMaximumWidth;
    if MeasureBannerText(ADC,AText,AWidth-2*PaddingX,TextSize) then begin
      AHeight:=TextSize.cy+2*PaddingY;Exit;
    end;
  end;
  if not GetTextExtentPoint32W(ADC, PWideChar(AText), Length(AText), TextSize) then
    raise EWindowsSessionIndicator.Create('Session indicator text measurement failed');
  AWidth := TextSize.cx + 2 * PaddingX;
  if AWidth > AMaximumWidth then AWidth := AMaximumWidth;
  Bounds := Types.Rect(0, 0, AWidth - 2 * PaddingX, 0);
  if DrawTextW(ADC, PWideChar(AText), Length(AText), Bounds,
    DT_CALCRECT or DT_CENTER or DT_WORDBREAK or DT_NOPREFIX) = 0 then
    raise EWindowsSessionIndicator.Create('Session indicator text layout failed');
  AHeight := Bounds.Bottom - Bounds.Top + 2 * PaddingY;
end;

procedure PaintSessionIndicator(ADC: HDC; const AText: UnicodeString;
  ADpi: UINT; const ABounds: TRect);
var
  TextBounds: TRect;
  Background: HBRUSH;
begin
  { Paint the complete background explicitly, with the same font, padding and
    wrapping flags used to measure it. There is no separate fixed strip. }
  Background := CreateSolidBrush(SESSION_INDICATOR_BACKGROUND);
  try
    FillRect(ADC, ABounds, Background);
  finally
    DeleteObject(Background);
  end;
  FrameRect(ADC, ABounds, HBRUSH(GetStockObject(BLACK_BRUSH)));
  TextBounds := ABounds;
  InflateRect(TextBounds, -MulDiv(INDICATOR_PADDING_X, ADpi, 96),
    -MulDiv(INDICATOR_PADDING_Y, ADpi, 96));
  if DrawBannerText(ADC,AText,TextBounds,RGB(0,0,0)) then Exit;
  SetTextColor(ADC, RGB(0, 0, 0));
  SetBkMode(ADC, TRANSPARENT);
  DrawTextW(ADC, PWideChar(AText), Length(AText), TextBounds,
    DT_CENTER or DT_WORDBREAK or DT_NOPREFIX);
end;

function IndicatorWindowProc(AWindow: HWND; AMessage: UINT;
  AWParam: WPARAM; ALParam: LPARAM): LRESULT; stdcall;
var
  Indicator: TWindowsSessionIndicator;
  PaintInfo: TPaintStruct;
  DC: HDC;
begin
  if AMessage = WM_NCCREATE then
    SetWindowLongPtr(AWindow, GWLP_USERDATA,
      LONG_PTR(PCreateStruct(Pointer(ALParam))^.lpCreateParams));
  Indicator := TWindowsSessionIndicator(Pointer(GetWindowLongPtr(AWindow,
    GWLP_USERDATA)));
  if Assigned(Indicator) then
    Indicator.DiagnoseMessage(AMessage, AWParam, ALParam);
  if Assigned(Indicator) then
    case AMessage of
      WM_ERASEBKGND: Exit(1);
      WM_MOUSEACTIVATE: Exit(MA_NOACTIVATE);
      WM_SETCURSOR:
        begin
          Windows.SetCursor(LoadCursor(0, IDC_ARROW));
          Exit(1);
        end;
      WM_LOCAL_BANNER_CLICK:
        begin
          if (AWindow=Indicator.FHandle) and Assigned(Indicator.FLocalInput) and
            (AWParam=Indicator.FInputCookie) and Indicator.FVisible and
            (Indicator.FControlActive or Indicator.ControlSuspended) then
            Indicator.RequestControlToggle;
          Exit(0);
        end;
      WM_GETFONT: Exit(LRESULT(Indicator.FFont));
      WM_SETTINGCHANGE, WINDOWS_WM_DPICHANGED:
        begin
          Indicator.FFontDirty := True;
          Indicator.FLayoutDirty := True;
        end;
      WM_PAINT:
        begin
          DC := BeginPaint(AWindow, PaintInfo);
          try
            Indicator.PaintWindow(AWindow, DC);
          finally
            EndPaint(AWindow, PaintInfo);
          end;
          Exit(0);
        end;
      WM_PRINTCLIENT:
        begin
          Indicator.PaintWindow(AWindow, HDC(AWParam));
          Exit(0);
        end;
      WM_NCDESTROY: SetWindowLongPtr(AWindow, GWLP_USERDATA, 0);
    end;
  Result := DefWindowProcW(AWindow, AMessage, AWParam, ALParam);
end;

procedure CalculateSessionIndicatorPosition(AScreenWidth, AIndicatorWidth,
  ATopMargin: Integer; out AX, AY: Integer);
begin
  SessionIndicatorPosition(AScreenWidth,AIndicatorWidth,ATopMargin,AX,AY);
end;

constructor TWindowsSessionIndicator.Create(ALogger: ILogger);
var
  WindowClass: TWndClassExW;
  ErrorCode: DWORD;
begin
  inherited Create;
  FLogger := ALogger;
  FDisplayState := High(DWORD);
  WindowClass := Default(TWndClassExW);
  WindowClass.cbSize := SizeOf(WindowClass);
  WindowClass.lpfnWndProc := @IndicatorWindowProc;
  WindowClass.hInstance := HInstance;
  WindowClass.hCursor := LoadCursor(0, IDC_ARROW);
  WindowClass.lpszClassName := INDICATOR_WINDOW_CLASS;
  if RegisterClassExW(WindowClass) = 0 then
  begin
    ErrorCode := GetLastError;
    if ErrorCode <> ERROR_CLASS_ALREADY_EXISTS then
      raise EWindowsSessionIndicator.CreateFmt('Indicator class registration: %s',
        [SysErrorMessage(ErrorCode)]);
  end;
  FText := UnicodeString(StrSessionActive);
  FFontDirty := True;
  FLayoutDirty := True;
  FHandle := CreateWindowExW(WS_EX_LAYERED or WS_EX_NOACTIVATE or
    WS_EX_TOOLWINDOW or WS_EX_TOPMOST or WS_EX_TRANSPARENT,
    INDICATOR_WINDOW_CLASS, PWideChar(FText), WS_POPUP,
    0, 0, 1, 1, 0, 0, HInstance, Self);
  if FHandle = 0 then
    raise EWindowsSessionIndicator.CreateFmt('Session indicator creation failed: %s',
      [SysErrorMessage(GetLastError)]);
  if not NativeSetLayeredWindowAttributes(FHandle, 0, 255, $00000002) then
    raise EWindowsSessionIndicator.Create('Session indicator transparency failed');
  FCaptureExcluded := NativeSetWindowDisplayAffinity(FHandle, $00000011);
  FTargetRegion:=CreateCaptureRegion(0,0,GetSystemMetrics(SM_CXSCREEN),GetSystemMetrics(SM_CYSCREEN));
  FBorderHandle:=CreateWindowExW(WS_EX_LAYERED or WS_EX_NOACTIVATE or
    WS_EX_TOOLWINDOW or WS_EX_TOPMOST or WS_EX_TRANSPARENT,INDICATOR_WINDOW_CLASS,
    'LetsAssist screen sharing border',WS_POPUP,0,0,1,1,0,0,HInstance,Self);
  if FBorderHandle=0 then raise EWindowsSessionIndicator.Create('Screen sharing border creation failed');
  if not NativeSetLayeredWindowAttributes(FBorderHandle,BORDER_COLOR_KEY,255,$00000001) then
    raise EWindowsSessionIndicator.Create('Screen sharing border transparency failed');
  FCaptureExcluded:=NativeSetWindowDisplayAffinity(FBorderHandle,$00000011) and FCaptureExcluded;
  FPowerNotification := NativeRegisterPowerSettingNotification(FHandle,
    SESSION_DISPLAY_STATUS, 0);
  if FPowerNotification = 0 then
    Diagnostic(Format('power notifications unavailable, error %d', [GetLastError]))
  else Diagnostic('session display power notifications registered');
end;

destructor TWindowsSessionIndicator.Destroy;
begin
  FreeAndNil(FLocalInput);
  if FBorderHandle<>0 then DestroyWindow(FBorderHandle);
  if FPowerNotification <> 0 then
    NativeUnregisterPowerSettingNotification(FPowerNotification);
  if FHandle <> 0 then
  begin
    ShowWindow(FHandle, SW_HIDE);
    DestroyWindow(FHandle);
    FHandle := 0;
  end;
  if FFont <> 0 then DeleteObject(FFont);
  inherited Destroy;
end;

procedure TWindowsSessionIndicator.PaintWindow(AWindow: HWND; ADC: HDC);
var
  Bounds: TRect;
  OldFont: HGDIOBJ;
  Brush:HBRUSH;Edge:TRect;Thickness:Integer;
begin
  if AWindow=FBorderHandle then begin
    if (ADC=0) or not GetClientRect(AWindow,Bounds) then Exit;
    Brush:=CreateSolidBrush(BORDER_COLOR_KEY);
    try FillRect(ADC,Bounds,Brush);finally DeleteObject(Brush);end;
    Thickness:=MulDiv(3,FDpi,96);if Thickness<2 then Thickness:=2;
    Brush:=CreateSolidBrush(FBorderColor);
    try
      Edge:=Types.Rect(0,0,Bounds.Right,Thickness);FillRect(ADC,Edge,Brush);
      Edge:=Types.Rect(0,Bounds.Bottom-Thickness,Bounds.Right,Bounds.Bottom);FillRect(ADC,Edge,Brush);
      Edge:=Types.Rect(0,0,Thickness,Bounds.Bottom);FillRect(ADC,Edge,Brush);
      Edge:=Types.Rect(Bounds.Right-Thickness,0,Bounds.Right,Bounds.Bottom);FillRect(ADC,Edge,Brush);
    finally DeleteObject(Brush);end;
    Exit;
  end;
  if (ADC = 0) or (FFont = 0) or not GetClientRect(FHandle, Bounds) then Exit;
  OldFont := SelectObject(ADC, FFont);
  try
    PaintSessionIndicator(ADC, FText, FDpi, Bounds);
  finally
    SelectObject(ADC, OldFont);
  end;
end;

procedure TWindowsSessionIndicator.Hide;
begin
  FreeAndNil(FLocalInput);
  FNextInputAttempt:=0;
  if (FBorderHandle<>0) and IsWindowVisible(FBorderHandle) then ShowWindow(FBorderHandle,SW_HIDE);
  if (FHandle <> 0) and IsWindowVisible(FHandle) then
  begin
    Diagnostic('indicator hidden');
    ShowWindow(FHandle, SW_HIDE);
  end;
  FVisible := False;
end;

procedure TWindowsSessionIndicator.SetTargetRegion(const ARegion:TCaptureRegion);
begin
  ValidateCaptureRegion(ARegion);
  if (FTargetRegion.Left=ARegion.Left) and (FTargetRegion.Top=ARegion.Top) and
    (FTargetRegion.Width=ARegion.Width) and (FTargetRegion.Height=ARegion.Height) then Exit;
  FTargetRegion:=ARegion;FLayoutDirty:=True;
end;

procedure TWindowsSessionIndicator.ShowBorder;
var Bounds:TRect;Color:COLORREF;Changed:Boolean;DC:HDC;
begin
  if ControlSuspended then Color:=RGB(0,180,0) else Color:=RGB(255,0,0);
  GetWindowRect(FBorderHandle,Bounds);
  Changed:=(FBorderColor<>Color) or not IsWindowVisible(FBorderHandle) or
    (Bounds.Left<>FTargetRegion.Left) or (Bounds.Top<>FTargetRegion.Top) or
    (Bounds.Right-Bounds.Left<>FTargetRegion.Width) or
    (Bounds.Bottom-Bounds.Top<>FTargetRegion.Height) or FLayoutDirty;
  FBorderColor:=Color;
  if ShowOverlayAt(FBorderHandle,FTargetRegion.Left,FTargetRegion.Top,
    FTargetRegion.Width,FTargetRegion.Height) then begin
    if RaiseOverlayAboveTaskbar(FBorderHandle) then begin
      Diagnostic('sharing border restored above the Windows taskbar');
      { Layered GDI windows can retain pixels clipped by the taskbar on their
        first paint. Repaint the entire border after restoring its order. }
      Changed:=True;
    end;
    if Changed then begin
      RedrawWindow(FBorderHandle,nil,0,RDW_INVALIDATE or RDW_UPDATENOW or RDW_NOERASE);
      { Both overlays are now transparent to input. Windows can defer painting
        WS_EX_TRANSPARENT siblings even with RDW_UPDATENOW. Finish the pending
        client repaint explicitly, after restoring order above the taskbar. }
      if GetUpdateRect(FBorderHandle,nil,False) then begin
        DC:=GetDC(FBorderHandle);
        if DC<>0 then begin
          try SendMessage(FBorderHandle,WM_PRINTCLIENT,WPARAM(DC),4 { PRF_CLIENT });
          finally ReleaseDC(FBorderHandle,DC);end;
          ValidateRect(FBorderHandle,nil);
        end;
      end;
    end;
  end;
end;

procedure TWindowsSessionIndicator.Show(AControlActive: Boolean);
var
  PositionX, PositionY, ScreenWidth: Integer;
  Dpi: UINT;
  DC: HDC;
  NewFont, OldFont: HGDIOBJ;
  NeedsRedraw: Boolean;
  Caption:UnicodeString;
begin
  if FHandle = 0 then Exit;
  Dpi := NativeGetDpiForWindow(FHandle);
  if Dpi = 0 then Dpi := 96;
  ScreenWidth := FTargetRegion.Width;
  if AControlActive then Caption:=UnicodeString(StrRemoteControlActive)
  else if ControlSuspended then Caption:=UnicodeString(StrRemoteControlSuspended)
  else Caption:=UnicodeString(StrSessionActive);
  if (FControlActive <> AControlActive) or (FText<>Caption) then
  begin
    FText:=Caption;
    SetWindowTextW(FHandle, PWideChar(FText));
    FControlActive := AControlActive;
    { The banner is always click-through. Only the physical local gesture is
      intercepted by the native hook; remote input reaches the real desktop. }
    FLayoutDirty := True;
  end;
  if FFontDirty or (FDpi <> Dpi) then
  begin
    NewFont := CreateSessionIndicatorFont(Dpi);
    if FFont <> 0 then DeleteObject(FFont);
    FFont := NewFont;
    FDpi := Dpi;
    FFontDirty := False;
    FLayoutDirty := True;
  end;
  if FScreenWidth <> ScreenWidth then FLayoutDirty := True;
  ShowBorder;
  NeedsRedraw := FLayoutDirty or not IsWindowVisible(FHandle);
  if FLayoutDirty then
  begin
    DC := GetDC(FHandle);
    if DC = 0 then raise EWindowsSessionIndicator.Create('Indicator DC unavailable');
    OldFont := SelectObject(DC, FFont);
    try
      MeasureSessionIndicator(DC, FText, Dpi, ScreenWidth, FWidth, FHeight);
    finally
      SelectObject(DC, OldFont);
      ReleaseDC(FHandle, DC);
    end;
    FScreenWidth := ScreenWidth;
    FLayoutDirty := False;
  end;
  CalculateSessionIndicatorPosition(ScreenWidth, FWidth,
    MulDiv(INDICATOR_TOP_MARGIN, Dpi, 96), PositionX, PositionY);
  Inc(PositionX,FTargetRegion.Left);Inc(PositionY,FTargetRegion.Top);
  if not ShowOverlayAt(FHandle, PositionX, PositionY, FWidth, FHeight) then Exit;
  if NeedsRedraw then
  begin
    Diagnostic(Format('indicator redraw at %d,%d size %dx%d DPI %d',
      [PositionX, PositionY, FWidth, FHeight, FDpi]));
    RedrawWindow(FHandle, nil, 0, RDW_INVALIDATE or RDW_UPDATENOW or RDW_NOERASE);
  end;
  FVisible := IsWindowVisible(FHandle);
  if FVisible and (AControlActive or ControlSuspended) then begin
    if not Assigned(FLocalInput) then begin
      if GetTickCount64<FNextInputAttempt then
        raise EWindowsSessionIndicator.Create('Local session banner input is unavailable');
      Inc(FInputCookie);
      try FLocalInput:=TWindowsLocalBannerInput.Create(FHandle,FInputCookie);
      except on E:ELocalBannerInput do begin
        FNextInputAttempt:=GetTickCount64+5000;
        raise EWindowsSessionIndicator.Create(E.Message);
      end;end;
      FNextInputAttempt:=0;
    end;
    FLocalInput.Configure(Types.Rect(PositionX,PositionY,PositionX+FWidth,
      PositionY+FHeight),True);
  end else FreeAndNil(FLocalInput);
end;

end.
