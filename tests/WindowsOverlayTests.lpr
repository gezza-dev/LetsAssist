program WindowsOverlayTests;

{$mode objfpc}{$H+}

uses SysUtils, Types, Windows, LetsAssistStrings, LetsAssistCaptureIntf, LetsAssistLog,
  LetsAssistCursorProtocol, WindowsSessionIndicator, WindowsRemoteCursorOverlay,
  WindowsOverlayPlacement;

type
  TStopProbe=class
    Count:Integer;
    procedure Stop(Sender:TObject);
  end;
  TDiagnosticLogger = class(TObject, ILogger)
  public
    PowerEvents: Integer;
    procedure Log(ALevel: TLogLevel; const AMessage: string);
  end;
  TObservation = record
    OriginalProc: Pointer;
    Positions, Paints, Captions: Integer;
  end;
  PObservation = ^TObservation;

procedure Check(ACondition: Boolean; const AMessage: string);forward;

procedure TStopProbe.Stop(Sender:TObject);
begin Inc(Count);end;
procedure LocalBannerClick(Indicator:TWindowsSessionIndicator);
var Bounds:TRect;Point:TPoint;Message:TMsg;
begin
  GetWindowRect(Indicator.Handle,Bounds);
  Point:=Types.Point((Bounds.Left+Bounds.Right) div 2,(Bounds.Top+Bounds.Bottom) div 2);
  Check(Assigned(Indicator.LocalInput),'Local banner input missing');
  Check(Indicator.LocalInput.FilterMouse(WM_LBUTTONDOWN,Point,False),'Local press was not intercepted');
  Check(Indicator.LocalInput.FilterMouse(WM_LBUTTONUP,Point,False),'Local release was not intercepted');
  while PeekMessage(Message,0,0,0,PM_REMOVE) do begin TranslateMessage(Message);DispatchMessage(Message);end;
end;

procedure TDiagnosticLogger.Log(ALevel: TLogLevel; const AMessage: string);
begin
  if Pos('session display state ', AMessage) > 0 then Inc(PowerEvents);
end;

function NativeSetProcessDpiAwarenessContext(AContext: Pointer): BOOL; stdcall;
  external 'user32.dll' name 'SetProcessDpiAwarenessContext';
function NativeGetGuiResources(AProcess: HANDLE; AFlags: DWORD): DWORD; stdcall;
  external 'user32.dll' name 'GetGuiResources';
function GetLayeredWindowAttributes(Window:HWND;out Key:COLORREF;out Alpha:Byte;out Flags:DWORD):BOOL;stdcall;
  external 'user32.dll';

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then raise Exception.Create(AMessage);
end;

function ObserveProc(AWindow: HWND; AMessage: UINT; AWParam: WPARAM;
  ALParam: LPARAM): LRESULT; stdcall;
var
  Observation: PObservation;
begin
  Observation := PObservation(GetProp(AWindow, 'LetsAssistOverlayTest'));
  case AMessage of
    WM_WINDOWPOSCHANGING: Inc(Observation^.Positions);
    WM_PAINT, WM_PRINTCLIENT: Inc(Observation^.Paints);
    WM_SETTEXT: Inc(Observation^.Captions);
  end;
  Result := CallWindowProcW(WNDPROC(Observation^.OriginalProc), AWindow, AMessage,
    AWParam, ALParam);
end;

procedure Observe(AWindow: HWND; var AObservation: TObservation);
begin
  AObservation := Default(TObservation);
  Check(SetProp(AWindow, 'LetsAssistOverlayTest', HANDLE(@AObservation)),
    'Cannot install window observation');
  AObservation.OriginalProc := Pointer(SetWindowLongPtrW(AWindow, GWLP_WNDPROC,
    LONG_PTR(@ObserveProc)));
end;

procedure Unobserve(AWindow: HWND; var AObservation: TObservation);
begin
  SetWindowLongPtrW(AWindow, GWLP_WNDPROC, LONG_PTR(AObservation.OriginalProc));
  RemoveProp(AWindow, 'LetsAssistOverlayTest');
end;

procedure ResetObservation(var AObservation: TObservation);
begin
  AObservation.Positions := 0;
  AObservation.Paints := 0;
  AObservation.Captions := 0;
end;

procedure CheckLayoutAndPixels;
const
  Dpis: array[0..5] of UINT = (96, 120, 144, 192, 240, 288);
var
  Captions: array[0..1] of UnicodeString;
  DC: HDC;
  Font: HFONT;
  Bitmap: HBITMAP;
  OldFont, OldBitmap: HGDIOBJ;
  Dpi: UINT;
  Caption: UnicodeString;
  Width, Height, X, Y, Ink, PaddingX, PaddingY,Smoothed: Integer;
  Bounds, TextBounds: TRect;
  TextSize: TSize;
  Color: COLORREF;
  FontInfo: TLogFontW;
begin
  Captions[0]:=StrSessionActive;
  Captions[1]:=StrRemoteControlActive;
  DC := CreateCompatibleDC(0);
  Check(DC <> 0, 'Cannot create measurement DC');
  try
    for Dpi in Dpis do
    begin
      Font := CreateSessionIndicatorFont(Dpi);
      Check((GetObjectW(Font, SizeOf(FontInfo), @FontInfo) = SizeOf(FontInfo)) and
        (FontInfo.lfQuality = ANTIALIASED_QUALITY), 'Banner font is not antialiased');
      OldFont := SelectObject(DC, Font);
      try
        for Caption in Captions do
        begin
          MeasureSessionIndicator(DC, Caption, Dpi, 3840, Width, Height);
          PaddingX := MulDiv(12, Dpi, 96);
          PaddingY := MulDiv(5, Dpi, 96);
          Check(GetTextExtentPoint32W(DC, PWideChar(Caption), Length(Caption),
            TextSize), 'Independent text measurement failed');
          Check((Width >= TextSize.cx + 2 * PaddingX) and
            (Height >= TextSize.cy + 2 * PaddingY),
            'Caption is clipped at DPI ' + IntToStr(Dpi));
          Bitmap := CreateBitmap(Width, Height, 1, 32, nil);
          Check(Bitmap <> 0, 'Cannot create rendered indicator bitmap');
          OldBitmap := SelectObject(DC, Bitmap);
          try
            Bounds := Types.Rect(0, 0, Width, Height);
            PaintSessionIndicator(DC, Caption, Dpi, Bounds);
            Ink := 0;
            Smoothed:=0;
            for Y := 1 to Height - 2 do
              for X := 1 to Width - 2 do
              begin
                Color := GetPixel(DC, X, Y);
                if (X < PaddingX - 1) or (X >= Width - PaddingX + 1) or
                  (Y < PaddingY - 1) or (Y >= Height - PaddingY + 1) then
                  Check(Color = SESSION_INDICATOR_BACKGROUND,
                    'Text/background extends into the padding');
                if (X > Width div 2) and (Color = RGB(0, 0, 0)) then Inc(Ink);
                if (GetRValue(Color)>0) and (GetRValue(Color)<240) and
                  (GetGValue(Color)>0) and (GetGValue(Color)<240) then Inc(Smoothed);
              end;
            Check(Ink > 10, 'Right half of the caption is missing');
            Check(Smoothed>10,'Banner text has no grayscale antialiasing');
          finally
            SelectObject(DC, OldBitmap);
            DeleteObject(Bitmap);
          end;
          { A deliberately narrow display must wrap and grow vertically. }
          MeasureSessionIndicator(DC, Caption, Dpi, MulDiv(180, Dpi, 96), Width, Height);
          TextBounds := Types.Rect(0, 0, Width - 2 * PaddingX, 0);
          DrawTextW(DC, PWideChar(Caption), Length(Caption), TextBounds,
            DT_CALCRECT or DT_WORDBREAK or DT_CENTER or DT_NOPREFIX);
          Check((Width <= MulDiv(180, Dpi, 96)) and
            (TextBounds.Right <= Width - 2 * PaddingX) and
            (Height >= TextBounds.Bottom + 2 * PaddingY),
            'Wrapped caption is clipped');
          WriteLn('Indicator layout/pixels: DPI ', Dpi, ', ', Caption, ': OK');
        end;
      finally
        SelectObject(DC, OldFont);
        DeleteObject(Font);
      end;
    end;
  finally
    DeleteDC(DC);
  end;
end;

procedure CheckSharingBorder;
var Indicator:TWindowsSessionIndicator;DC:HDC;Bitmap,OldBitmap:HGDIOBJ;
  Bounds:TRect;Key:COLORREF;Alpha:Byte;Flags:DWORD;Handle:HWND;
  Observation:TObservation;I:Integer;Cover,NextWindow:HWND;
  procedure CheckAboveCover;
  begin
    NextWindow:=GetWindow(Handle,GW_HWNDNEXT);
    while (NextWindow<>0) and (NextWindow<>Cover) do NextWindow:=GetWindow(NextWindow,GW_HWNDNEXT);
    Check(NextWindow=Cover,'Sharing border starts behind another topmost window');
  end;
  procedure CheckColor(Color:COLORREF);
  begin
    SendMessage(Indicator.BorderHandle,WM_PRINTCLIENT,WPARAM(DC),0);
    Check(GetPixel(DC,1,1)=Color,'Sharing border state color');
    Check(GetPixel(DC,200,100)=$00FF00FF,'Sharing border interior is not transparent');
  end;
begin
  Indicator:=TWindowsSessionIndicator.Create;DC:=CreateCompatibleDC(0);
  Bitmap:=CreateBitmap(400,200,1,32,nil);OldBitmap:=SelectObject(DC,Bitmap);
  Handle:=Indicator.BorderHandle;
  Cover:=CreateWindowExW(WS_EX_TOPMOST or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW,
    'STATIC','Taskbar fixture',WS_POPUP or WS_VISIBLE,0,0,40,40,0,0,HInstance,nil);
  try
    Check(not IsWindowVisible(Handle),'Sharing border visible before session');
    Indicator.SetTargetRegion(CreateCaptureRegion(-400,20,400,200));
    Indicator.Update(True,True,True);
    CheckAboveCover;
    GetWindowRect(Handle,Bounds);
    Check((Bounds.Left=-400) and (Bounds.Top=20) and (Bounds.Right=0) and (Bounds.Bottom=220),
      'Border does not follow selected capture monitor');
    Check((GetWindowLongPtr(Handle,GWL_EXSTYLE) and (WS_EX_TRANSPARENT or WS_EX_NOACTIVATE))=
      (WS_EX_TRANSPARENT or WS_EX_NOACTIVATE),'Border intercepts input/activation');
    Check(GetLayeredWindowAttributes(Indicator.Handle,Key,Alpha,Flags) and (Alpha=255),
      'Banner text remains faded by layer opacity');
    Check(GetLayeredWindowAttributes(Handle,Key,Alpha,Flags) and (Key=$00FF00FF) and ((Flags and 1)<>0),
      'Border has no transparent color key');
    CheckColor(RGB(255,0,0));
    Indicator.Update(True,True,False,True);CheckColor(RGB(0,180,0));
    Observe(Handle,Observation);
    try
      ResetObservation(Observation);
      for I:=1 to 100 do Indicator.Update(True,True,False,True);
      Check((Observation.Paints=0) and (Observation.Positions=0),'Idle border keeps repainting');
    finally Unobserve(Handle,Observation);end;
    Indicator.Update(True,True,True);CheckColor(RGB(255,0,0));
    Indicator.Update(True,False,False);Check(not IsWindowVisible(Handle),'Disconnected border remains');
    SetWindowPos(Cover,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
    Indicator.Update(True,True,True);CheckAboveCover;
    Indicator.Update(True,False,False);
    Indicator.Update(False,True,True);Check(not IsWindowVisible(Handle),'Border shown on technician');
  finally
    SelectObject(DC,OldBitmap);DeleteObject(Bitmap);DeleteDC(DC);Indicator.Free;DestroyWindow(Cover);
  end;
  Check(not IsWindow(Handle),'Sharing border window leaked');
  WriteLn('Sharing border: monitor bounds, red/green, click-through, idle, teardown: OK');
end;

procedure CheckTaskbarOrderRecovery;
const
  TaskbarClasses:array[0..1]of PWideChar=('Shell_TrayWnd','Shell_SecondaryTrayWnd');
var
  Indicator:TWindowsSessionIndicator;
  ClassInfo:WNDCLASSW;
  ClassName:PWideChar;
  Taskbar,Foreground:HWND;
  Observation:TObservation;
  OriginalBounds,Bounds:TRect;
  I:Integer;
  function IsAbove(AWindow,ATarget:HWND):Boolean;
  begin
    AWindow:=GetWindow(AWindow,GW_HWNDNEXT);
    while (AWindow<>0) and (AWindow<>ATarget) do AWindow:=GetWindow(AWindow,GW_HWNDNEXT);
    Result:=AWindow=ATarget;
  end;
begin
  Check(not RaiseOverlayAboveTaskbar(0),'Null overlay is raised');
  for ClassName in TaskbarClasses do begin
    ClassInfo:=Default(WNDCLASSW);
    ClassInfo.lpfnWndProc:=@DefWindowProcW;
    ClassInfo.hInstance:=HInstance;
    ClassInfo.lpszClassName:=ClassName;
    Check(RegisterClassW(ClassInfo)<>0,'Cannot register taskbar fixture');
    Indicator:=TWindowsSessionIndicator.Create;
    Taskbar:=CreateWindowExW(WS_EX_TOPMOST or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW,
      ClassName,'Taskbar fixture',WS_POPUP or WS_VISIBLE,-400,200,400,20,0,0,HInstance,nil);
    try
      Check(Taskbar<>0,'Cannot create taskbar fixture');
      Indicator.SetTargetRegion(CreateCaptureRegion(-400,20,400,200));
      Indicator.Update(True,True,True);
      Check(IsAbove(Indicator.BorderHandle,Taskbar),'Initial border is behind taskbar');
      GetWindowRect(Indicator.BorderHandle,OriginalBounds);
      Observe(Indicator.BorderHandle,Observation);
      try
        { Explorer can do this after the first show, with no input from either peer. }
        SetWindowPos(Taskbar,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
        Check(IsAbove(Taskbar,Indicator.BorderHandle),'Fixture did not obscure already visible border');
        Foreground:=GetForegroundWindow;
        ResetObservation(Observation);
        Indicator.Update(True,True,True);
        Check(IsAbove(Indicator.BorderHandle,Taskbar),'Visible border did not recover above taskbar');
        Check((Observation.Positions=1) and (Observation.Paints>0),
          'Taskbar recovery did not raise and repaint the entire border');
        GetWindowRect(Indicator.BorderHandle,Bounds);
        Check(CompareMem(@Bounds,@OriginalBounds,SizeOf(Bounds)),
          'Taskbar recovery changed border bounds');
        Check(GetForegroundWindow=Foreground,'Taskbar recovery stole focus');
        ResetObservation(Observation);
        for I:=1 to 100 do Indicator.Update(True,True,True);
        Check((Observation.Positions=0) and (Observation.Paints=0),
          'Recovered border does not settle');
        { A taskbar on a different monitor must not cause continuous z-order updates. }
        SetWindowPos(Taskbar,HWND_TOPMOST,400,200,400,20,SWP_NOACTIVATE);
        ResetObservation(Observation);
        Indicator.Update(True,True,True);
        Check((Observation.Positions=0) and (Observation.Paints=0),
          'Disjoint taskbar raises border');
        SetWindowPos(Taskbar,HWND_TOPMOST,-400,200,400,20,SWP_NOACTIVATE);
        ShowWindow(Taskbar,SW_HIDE);
        ResetObservation(Observation);
        Indicator.Update(True,True,True);
        Check((Observation.Positions=0) and (Observation.Paints=0),
          'Hidden taskbar raises border');
        Indicator.Hide;
        ShowWindow(Taskbar,SW_SHOWNOACTIVATE);
        Check(not RaiseOverlayAboveTaskbar(Indicator.BorderHandle),'Hidden border is raised');
      finally Unobserve(Indicator.BorderHandle,Observation);end;
    finally
      Indicator.Free;
      DestroyWindow(Taskbar);
      UnregisterClassW(ClassName,HInstance);
    end;
  end;
  WriteLn('Taskbar recovery after first show: primary/secondary, redraw, idle, focus, other monitors: OK');
end;

procedure CheckNativeOverlays;
var
  StopProbe:TStopProbe;
  Indicator: TWindowsSessionIndicator;
  Cursor: TWindowsRemoteCursorOverlay;
  IndicatorObservation, CursorObservation: TObservation;
  State: TRemoteCursorState;
  Bounds, FirstBounds, ClientBounds: TRect;
  DC: HDC;
  OldFont: HGDIOBJ;
  TextSize: TSize;
  Caption: UnicodeString;
  I: Integer;
  Foreground: HWND;
  PreviousCursor: HCURSOR;
begin
  StopProbe:=TStopProbe.Create;
  Foreground := GetForegroundWindow;
  Indicator := TWindowsSessionIndicator.Create;
  Cursor := TWindowsRemoteCursorOverlay.Create;
  try
    Indicator.OnControlToggleRequested:=@StopProbe.Stop;
    Observe(Indicator.Handle, IndicatorObservation);
    Observe(Cursor.Handle, CursorObservation);
    try
      Indicator.Show(True);
      PreviousCursor := Windows.SetCursor(LoadCursor(0, IDC_SIZEWE));
      try
        Check(SendMessage(Indicator.Handle, WM_SETCURSOR, Indicator.Handle,
          HTCLIENT or (WM_MOUSEMOVE shl 16)) = 1, 'Banner did not handle cursor');
        Check(Windows.GetCursor = LoadCursor(0, IDC_ARROW),
          'Banner retained a remote resize cursor');
      finally
        Windows.SetCursor(PreviousCursor);
      end;
      Check(IsWindowVisible(Indicator.Handle), 'Indicator did not show');
      Check((GetWindowLongPtr(Indicator.Handle,GWL_EXSTYLE) and WS_EX_TRANSPARENT)<>0,
        'Active banner blocks underlying input');
      SendMessage(Indicator.Handle,WM_LBUTTONUP,0,0);
      Check(StopProbe.Count=0,'Raw banner mouse message requested revocation');
      LocalBannerClick(Indicator);
      Check(StopProbe.Count=1,'Banner click did not request revocation');
      Check(GetForegroundWindow = Foreground, 'Indicator stole focus');
      GetWindowRect(Indicator.Handle, Bounds);
      Check(Bounds.Left = (GetSystemMetrics(SM_CXSCREEN) -
        (Bounds.Right - Bounds.Left)) div 2, 'Indicator is not centered');
      DC := GetDC(Indicator.Handle);
      OldFont := SelectObject(DC, HGDIOBJ(SendMessage(Indicator.Handle, WM_GETFONT, 0, 0)));
      try
        Caption := StrRemoteControlActive;
        GetTextExtentPoint32W(DC, PWideChar(Caption), Length(Caption), TextSize);
        GetClientRect(Indicator.Handle, ClientBounds);
        Check((TextSize.cx < ClientBounds.Right) and
          (TextSize.cy < ClientBounds.Bottom), 'Native caption does not fit');
      finally
        SelectObject(DC, OldFont);
        ReleaseDC(Indicator.Handle, DC);
      end;
      State := Default(TRemoteCursorState);
      State.Visible := True;
      State.Shape := rcsArrow;
      State.Width := 32;
      State.Height := 32;
      State.NormalizedX := 20000;
      State.NormalizedY := 20000;
      Cursor.Show(State);
      Check(IsWindowVisible(Cursor.Handle), 'Cursor did not show');
      ResetObservation(IndicatorObservation);
      ResetObservation(CursorObservation);
      for I := 1 to 100 do
      begin
        Indicator.Show(True);
        Cursor.Show(State);
      end;
      Check((IndicatorObservation.Positions = 0) and
        (IndicatorObservation.Paints = 0) and (IndicatorObservation.Captions = 0),
        'Unchanged indicator triggers native updates');
      Check((CursorObservation.Positions = 0) and (CursorObservation.Paints = 0),
        'Unchanged cursor triggers native updates');
      WriteLn('100 paired unchanged updates: no positioning, painting or caption messages: OK');
      Indicator.Update(True,True,False,True);
      SetLength(Caption,512);
      SetLength(Caption,GetWindowTextW(Indicator.Handle,PWideChar(Caption),Length(Caption)));
      Check(Caption=UnicodeString(StrRemoteControlSuspended),
        'Suspended banner caption incorrect');
      LocalBannerClick(Indicator);
      Check(StopProbe.Count=2,'Suspended banner cannot resume');
      Check((GetWindowLongPtr(Indicator.Handle,GWL_EXSTYLE) and WS_EX_TRANSPARENT)<>0,
        'Suspended banner blocks underlying input');
      ResetObservation(IndicatorObservation);
      Indicator.Update(True,True,False);
      SendMessage(Indicator.Handle,WM_LBUTTONUP,0,0);
      Check(StopProbe.Count=2,'View-only banner still requests control');
      Check((GetWindowLongPtr(Indicator.Handle,GWL_EXSTYLE) and WS_EX_TRANSPARENT)<>0,
        'Passive banner is not click-through');
      Check((IndicatorObservation.Captions = 1) and
        (IndicatorObservation.Paints > 0), 'Caption transition did not repaint');
      ResetObservation(IndicatorObservation);
      Indicator.Show(False);
      Check((IndicatorObservation.Positions = 0) and
        (IndicatorObservation.Paints = 0), 'Second caption did not settle');
      SendMessage(Indicator.Handle, WM_SETTINGCHANGE, 0, 0);
      Indicator.Show(False);
      Check(IndicatorObservation.Paints > 0, 'Font settings change did not repaint');
      ResetObservation(IndicatorObservation);
      Indicator.Show(False);
      Check(IndicatorObservation.Paints = 0, 'Font settings change never settles');
      { Real native state changes must be repaired even if object state is stale. }
      ShowWindow(Indicator.Handle, SW_HIDE);
      Indicator.Show(False);
      Check(IsWindowVisible(Indicator.Handle), 'Externally hidden indicator not restored');
      GetWindowRect(Indicator.Handle, FirstBounds);
      SetWindowPos(Indicator.Handle, HWND_NOTOPMOST, 10, 10, 1, 1, SWP_NOACTIVATE);
      Indicator.Show(False);
      GetWindowRect(Indicator.Handle, Bounds);
      Check(CompareMem(@Bounds, @FirstBounds, SizeOf(Bounds)),
        'Externally moved/resized indicator not restored');
      Check(GetWindowLongPtr(Indicator.Handle, GWL_EXSTYLE) and WS_EX_TOPMOST <> 0,
        'Indicator lost its topmost status');
      GetWindowRect(Cursor.Handle, FirstBounds);
      Inc(State.NormalizedX, 3000);
      Cursor.Show(State);
      GetWindowRect(Cursor.Handle, Bounds);
      Check(Bounds.Left <> FirstBounds.Left, 'Cursor position did not update');
      ResetObservation(CursorObservation);
      State.Shape := rcsIBeam;
      Cursor.Show(State);
      Check(CursorObservation.Paints > 0, 'Cursor shape did not repaint');
      ResetObservation(CursorObservation);
      State.Width := 48;
      State.Height := 48;
      Cursor.Show(State);
      GetWindowRect(Cursor.Handle, Bounds);
      Check((Bounds.Right - Bounds.Left = 48) and (CursorObservation.Paints > 0),
        'Cursor resize did not repaint');
      FirstBounds := Bounds;
      Inc(State.HotspotX, 3);
      Cursor.Show(State);
      GetWindowRect(Cursor.Handle, Bounds);
      Check(Bounds.Left = FirstBounds.Left - 3, 'Cursor hotspot change lost');
      Cursor.SetTargetRegion(CreateCaptureRegion(-1920, 0, 1920, 1080));
      State.NormalizedX := 0;
      State.NormalizedY := 0;
      Cursor.Show(State);
      GetWindowRect(Cursor.Handle, Bounds);
      Check(Bounds.Left = -1920 - State.HotspotX, 'Monitor region change lost');
      State.Visible := False;
      Cursor.Show(State);
      Check(not IsWindowVisible(Cursor.Handle), 'Invisible cursor remains on screen');
      State.Visible := True;
      Cursor.Show(State);
      Check(IsWindowVisible(Cursor.Handle), 'Cursor did not reappear');
      ShowWindow(Cursor.Handle, SW_HIDE);
      Cursor.Show(State);
      Check(IsWindowVisible(Cursor.Handle), 'Externally hidden cursor not restored');
      Indicator.Hide;
      Cursor.Hide;
      Indicator.Hide;
      Cursor.Hide;
      Check(not IsWindowVisible(Indicator.Handle) and not IsWindowVisible(Cursor.Handle),
        'Overlays remain after teardown');
      WriteLn('Native caption/font/visibility/geometry/topmost/cursor transitions: OK');
    finally
      Unobserve(Cursor.Handle, CursorObservation);
      Unobserve(Indicator.Handle, IndicatorObservation);
    end;
  finally
    Cursor.Free;
    Indicator.Free;StopProbe.Free;
  end;
end;

procedure CheckResourceLifetime;
var
  BeforeCount, AfterCount: DWORD;
  I: Integer;
  Indicator: TWindowsSessionIndicator;
begin
  BeforeCount := NativeGetGuiResources(GetCurrentProcess, 0);
  for I := 1 to 30 do
  begin
    Indicator := TWindowsSessionIndicator.Create;
    try
      Indicator.Show(True);
      SendMessage(Indicator.Handle, WM_SETTINGCHANGE, 0, 0);
      Indicator.Show(False);
    finally
      Indicator.Free;
    end;
  end;
  AfterCount := NativeGetGuiResources(GetCurrentProcess, 0);
  Check(AfterCount <= BeforeCount, 'Indicator font/GDI objects leaked');
  WriteLn('30 indicator lifetimes with font replacement: no GDI leak: OK');
end;

procedure CheckDisplayNotifications;
var
  Logger: TDiagnosticLogger;
  Indicator: TWindowsSessionIndicator;
  Setting: packed record
    Guid: TGUID;
    DataLength, State: DWORD;
  end;
begin
  Logger := TDiagnosticLogger.Create;
  Indicator := TWindowsSessionIndicator.Create(Logger);
  try
    Setting.Guid := StringToGUID('{2B84C20E-AD23-4DDF-93DB-05FFBD7EFCA5}');
    Setting.DataLength := 4;
    Setting.State := 1;
    SendMessage(Indicator.Handle, WM_POWERBROADCAST, $8013, LPARAM(@Setting));
    Setting.State := 0;
    SendMessage(Indicator.Handle, WM_POWERBROADCAST, $8013, LPARAM(@Setting));
    Check(Logger.PowerEvents = 2, 'Display state transition was not logged');
    SendMessage(Indicator.Handle, WM_POWERBROADCAST, $8013, LPARAM(@Setting));
    Setting.State := 2;
    Setting.DataLength := 0;
    SendMessage(Indicator.Handle, WM_POWERBROADCAST, $8013, LPARAM(@Setting));
    Check(Logger.PowerEvents = 2, 'Duplicate or malformed power notice was logged');
    Check(not Indicator.Visible, 'Diagnostic notification changed overlay visibility');
  finally
    Indicator.Free;
    Logger.Free;
  end;
  WriteLn('Synthetic display power changes: logged once, malformed ignored, no visibility change: OK');
end;

begin
  Check(NativeSetProcessDpiAwarenessContext(Pointer(PtrInt(-4))),
    'Could not enable per-monitor V2 DPI awareness in native tests');
  CheckLayoutAndPixels;
  CheckNativeOverlays;
  CheckResourceLifetime;
  CheckDisplayNotifications;
  CheckSharingBorder;
  CheckTaskbarOrderRecovery;
  WriteLn('LetsAssist native overlay tests: OK');
end.
