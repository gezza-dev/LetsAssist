program FormLayoutTests;
{$mode objfpc}{$H+}
{$R *.res}
uses Interfaces, Classes, SysUtils, Types, Forms, Controls, StdCtrls,
  ExtCtrls, Graphics, LResources, LCLType, MainForm, SettingsPanel,
  PasswordPromptForm, DiagnosticsForm, LetsAssistListeningPort,
  WindowsNetBirdSettings, GuiLayout, GuiViewerGeometry, RemoteSessionForm, Windows,
  LetsAssistDiagnosticSettings, LetsAssistSettingsStore, LetsAssistLogPaths, LetsAssistLog, LetsAssistSecurityAudit,
  LetsAssistScreenSharingSettings,LetsAssistNostrRelays,LetsAssistSession, FileTransferChecks, LetsAssistTheme, LetsAssistProxySettings,
  GuiInternetController, LetsAssistIdentityDial, CaptureMonitorSelectionChecks, ButtonStyleChecks, ComboStyleChecks,
  WindowsBannerLabel, WindowsBannerText;

type
  TPasswordValidityFixture=class
    Valid:Boolean;
    function IsValid:Boolean;
  end;
  TDesignAccess = class(TLetsAssistMainForm);
  TGuiMainFixture = class(TLetsAssistMainForm)
  protected
    procedure DoCreate; override;
  public
    destructor Destroy; override;
  end;

function TPasswordValidityFixture.IsValid:Boolean;
begin Result:=Valid;end;

procedure TGuiMainFixture.DoCreate;
begin
  { Exercise normal LCL construction/scaling, substituting only the process
    startup event. Never start network/capture or touch real device identity. }
  OnDestroy := nil;
  { FormCreate normally owns these coordinators. The GUI reads their idle
    state even without a session, so the fixture must preserve that contract.
    Their constructors do not start workers or network connections. }
  FInternetControl := TInternetController.Create;
  FIdentityDial := TIdentityDial.Create(Self);
  EnableUnifiedSettings(LetsAssistDataDirectory);
  BuildMainShell;
end;

destructor TGuiMainFixture.Destroy;
begin
  { OnDestroy is disabled: release the fixture-owned coordinators here. }
  FreeAndNil(FDiagnosticControls);
  FreeAndNil(FIdentityDial);
  FreeAndNil(FInternetControl);
  inherited Destroy;
end;

procedure Check(AValue: Boolean; const AMessage: string);
begin if not AValue then raise Exception.Create(AMessage); end;

procedure CheckElevationText(Main:TLetsAssistMainForm);
var Shot:Graphics.TBitmap;Origin:TPoint;X,Y,R,Soft,Ink,Count:Integer;
  Pixel,Background,Foreground:COLORREF;Alpha:Double;
begin
  Count:=Main.ElevationLabel.ComponentCount;
  StyleWindowsBannerLabel(Main.ElevationLabel);
  Check(Main.ElevationLabel.ComponentCount=Count,'Banner restyle duplicated its painter');
  Application.ProcessMessages;
  Shot:=Main.GetFormImage;
  try
    Origin:=Main.ScreenToClient(Main.ElevationLabel.ClientToScreen(Types.Point(0,0)));
    Background:=ColorToRGB(Main.ElevationBanner.Color);
    Foreground:=ColorToRGB(Main.ElevationLabel.Font.Color);Soft:=0;Ink:=0;
    for Y:=0 to Main.ElevationLabel.Height-1 do
      for X:=0 to Main.ElevationLabel.Width-1 do begin
        Pixel:=ColorToRGB(Shot.Canvas.Pixels[Origin.X+X,Origin.Y+Y]);R:=GetRValue(Pixel);
        if R<=GetRValue(Foreground)+2 then Inc(Ink);
        if (R>GetRValue(Foreground)+8) and (R<GetRValue(Background)-8) then begin
          Inc(Soft);Alpha:=(GetRValue(Background)-R)/(GetRValue(Background)-GetRValue(Foreground));
          Check((Abs(GetGValue(Pixel)-Round(GetGValue(Background)+Alpha*
            (GetGValue(Foreground)-GetGValue(Background))))<=2) and
            (Abs(GetBValue(Pixel)-Round(GetBValue(Background)+Alpha*
            (GetBValue(Foreground)-GetBValue(Background))))<=2),
            'Banner has colored subpixel text');
        end;
      end;
    Check((Ink>10) and (Soft>20),'Elevation banner text is missing or not antialiased');
  finally Shot.Free;end;
  WriteLn('PASS elevation banner grayscale rendering and idempotent styling at DPI ',Main.PixelsPerInch);
end;

procedure WaitSystemProxy(Main:TLetsAssistMainForm);
var Started:QWord;
begin
 Started:=GetTickCount64;
 while not Main.ProxyUser.Enabled do begin
   Application.ProcessMessages;Sleep(20);
   Check(GetTickCount64-Started<5000,'System proxy fixture detection timed out');
 end;
end;

procedure TestSettingsScroll(Main: TLetsAssistMainForm);
var OldHeight, Before, Mode, I, PageWidth: Integer; Handled: Boolean; Key: Word; Shot: Graphics.TBitmap;
begin
  OldHeight := Main.ClientHeight;
  Main.ClientHeight := 360;
  Main.SettingsButton.Click;
  Main.SettingsMenu.ItemIndex := 0;
  Main.SettingsMenu.OnSelectionChange(nil, True);
  Application.ProcessMessages; Sleep(70); Application.ProcessMessages;
  Check(Main.GeneralScrollTrack.Visible, 'Settings scroll track missing');
  Check(not Main.GeneralScroll.VertScrollBar.Visible, 'Native track still visible');
  Before := Main.ThemeLight.Parent.ClientToScreen(Types.Point(0,0)).Y;
  Handled := False;
  Main.GeneralScroll.OnMouseWheel(Main.GeneralScroll, [], -120, Types.Point(0,0), Handled);
  Check((GetWindowLongPtr(Main.GeneralScroll.Handle, GWL_STYLE) and WS_VSCROLL) = 0,
    'Native scrollbar reappeared during wheel scrolling');
  Check(Handled and (Main.GeneralScroll.Controls[0].Top < 0) and
    (Main.ThemeLight.Parent.ClientToScreen(Types.Point(0,0)).Y < Before), 'Settings wheel did not move content');
  Key := VK_END;
  Main.GeneralScroll.OnKeyDown(Main.GeneralScroll, Key, []);
  Check(Main.GeneralScroll.Controls[0].Top < 0, 'Settings End key failed');
  Check(Main.SectionAdministrator.ClientToScreen(Types.Point(0,Main.SectionAdministrator.Height)).Y <=
    Main.GeneralScroll.ClientToScreen(Types.Point(0,Main.GeneralScroll.ClientHeight)).Y,
    'Bottom administrator section cannot be reached by scrolling');
  Key := VK_HOME;
  Main.GeneralScroll.OnKeyDown(Main.GeneralScroll, Key, []);
  Check(Main.GeneralScroll.Controls[0].Top = 0, 'Settings Home key failed');
  Main.GeneralScrollTrack.OnMouseDown(Main.GeneralScrollTrack, mbLeft, [],
    Main.GeneralScrollTrack.Width div 2, Main.GeneralScrollTrack.Width + 2);
  Main.GeneralScrollTrack.OnMouseMove(Main.GeneralScrollTrack, [ssLeft],
    Main.GeneralScrollTrack.Width div 2, Main.GeneralScrollTrack.Height div 2);
  Check((GetWindowLongPtr(Main.GeneralScroll.Handle, GWL_STYLE) and WS_VSCROLL) = 0,
    'Native scrollbar reappeared while dragging');
  Main.GeneralScrollTrack.OnMouseUp(Main.GeneralScrollTrack, mbLeft, [], 0,0);
  Check(Main.GeneralScroll.Controls[0].Top < 0, 'Settings thumb drag failed');
  PageWidth := Main.GeneralScroll.ClientWidth;
  for I := 0 to 19 do begin
    Handled := False;
    Main.GeneralScroll.OnMouseWheel(Main.GeneralScroll, [], 120*(2*(I mod 2)-1), Types.Point(0,0), Handled);
    Application.ProcessMessages; Sleep(55); Application.ProcessMessages;
    Check((GetWindowLongPtr(Main.GeneralScroll.Handle, GWL_STYLE) and (WS_VSCROLL or WS_HSCROLL)) = 0,
      'Native scrollbar returned after scroll/range refresh');
    Check((Main.GeneralScroll.VertScrollBar.Range = 0) and (Main.GeneralScroll.ClientWidth = PageWidth),
      'Scrolling allocated a native range or changed page width');
  end;
  for Mode := 0 to 1 do begin
    if Mode = 0 then Main.ThemeLight.Checked := True else Main.ThemeDark.Checked := True;
    Key := VK_HOME; Main.GeneralScroll.OnKeyDown(Main.GeneralScroll, Key, []);
    Application.ProcessMessages; Sleep(70); Application.ProcessMessages;
    Shot := Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../settings-scroll-'+IntToStr(Mode)+'.bmp');
    finally Shot.Free; end;
    Key := VK_END; Main.GeneralScroll.OnKeyDown(Main.GeneralScroll, Key, []);
    Application.ProcessMessages;
    Shot := Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../administrator-settings-'+IntToStr(Mode)+'.bmp');
    finally Shot.Free; end;
  end;
  Main.SettingsButton.Click;
  Main.ClientHeight := OldHeight;
  Main.SettingsButton.Click;
  Main.SettingsMenu.ItemIndex := Ord(spDiagnostics);
  Main.SettingsMenu.OnSelectionChange(nil, True);
  Application.ProcessMessages; Sleep(70); Application.ProcessMessages;
  Check(not Main.DiagnosticsScrollTrack.Visible, 'Unneeded Diagnostics scrollbar remains visible');
  Main.SettingsMenu.ItemIndex := 0;
  Main.SettingsMenu.OnSelectionChange(nil, True);
  Main.SettingsButton.Click;
  Application.ProcessMessages;
  WriteLn('PASS Settings page track: wheel, Home/End, thumb drag and live themes.');
end;

procedure TestMemoScroll(Main:TLetsAssistMainForm);
var Saved:string;I:Integer;
 procedure Flush;
 begin Application.ProcessMessages;Sleep(150);Application.ProcessMessages;end;
 function Bars:PtrInt;
 begin Result:=GetWindowLongPtr(Main.CustomRelaysMemo.Handle,GWL_STYLE) and (WS_HSCROLL or WS_VSCROLL);end;
begin
 Saved:=Main.CustomRelaysMemo.Text;
 try
  Main.CustomRelaysMemo.Clear;Flush;Check(Bars=0,'Empty memo shows scrollbars');
  Main.CustomRelaysMemo.Text:='wss://nos.lol';Flush;Check(Bars=0,'Short text shows scrollbars');
  Main.CustomRelaysMemo.Text:='wss://relay.example/'+StringOfChar('x',300);Flush;
  Check(Bars=WS_HSCROLL,'Long line must show only horizontal scrollbar');
  Main.CustomRelaysMemo.Clear;
  for I:=1 to 25 do Main.CustomRelaysMemo.Lines.Add('wss://nos.lol');Flush;
  Check(Bars=WS_VSCROLL,'Many short lines must show only vertical scrollbar');
  Main.CustomRelaysMemo.Lines.Add(StringOfChar('x',300));Flush;
  Check(Bars=(WS_HSCROLL or WS_VSCROLL),'Both overflows must show both bars');
  Windows.SendMessage(Main.CustomRelaysMemo.Handle,WM_VSCROLL,SB_LINEDOWN,0);
  Check(Windows.SendMessage(Main.CustomRelaysMemo.Handle,EM_GETFIRSTVISIBLELINE,0,0)>0,'Native vertical scroll failed');
  Main.CustomRelaysMemo.Text:='wss://nos.lol';Main.CustomRelaysMemo.SelStart:=4;Flush;
  Check(Bars=0,'Bars did not disappear after shortening text');
  Check(Main.CustomRelaysMemo.SelStart=4,'Automatic bars changed caret');
  WriteLn('PASS native memo: auto-hide, independent axes, scrolling and caret retained.');
 finally Main.CustomRelaysMemo.Text:=Saved;Flush;end;
end;

procedure TestLogScrollStyle(Log:TLetsAssistDiagnosticsForm);
var I,Mode:Integer;DC:HDC;R:TRect;Shot:Graphics.TBitmap;
  procedure Flush;
  begin Application.ProcessMessages;Sleep(150);Application.ProcessMessages;end;
begin
  Log.LogMemo.Clear;Flush;
  Check((GetWindowLongPtr(Log.LogMemo.Handle,GWL_STYLE) and (WS_HSCROLL or WS_VSCROLL))=0,
    'Empty log displays scrollbars');
  for I:=1 to 160 do Log.LogMemo.Lines.Add(Format('Diagnostic line %d: ',[I])+StringOfChar('x',400));
  for Mode:=0 to 1 do begin
    SetApplicationTheme(Mode);ApplyTheme(Log);Flush;
    Check((GetWindowLongPtr(Log.LogMemo.Handle,GWL_STYLE) and (WS_HSCROLL or WS_VSCROLL))=
      (WS_HSCROLL or WS_VSCROLL),'Overflowing log is missing a scrollbar');
    Windows.SendMessage(Log.LogMemo.Handle,WM_VSCROLL,SB_TOP,0);
    Windows.SendMessage(Log.LogMemo.Handle,WM_HSCROLL,SB_LEFT,0);
    Log.LogMemo.Repaint;Flush;
    Windows.GetWindowRect(Log.LogMemo.Handle,R);DC:=GetWindowDC(Log.LogMemo.Handle);
    try
      Check(GetPixel(DC,R.Width-8,R.Height-40)=ColorToRGB(Log.LogMemo.Color),
        'Log vertical scrollbar track does not match the memo');
      Check(GetPixel(DC,R.Width-40,R.Height-8)=ColorToRGB(Log.LogMemo.Color),
        'Log horizontal scrollbar track does not match the memo');
    finally ReleaseDC(Log.LogMemo.Handle,DC);end;
    Windows.SendMessage(Log.LogMemo.Handle,WM_VSCROLL,SB_LINEDOWN,0);
    Check(Windows.SendMessage(Log.LogMemo.Handle,EM_GETFIRSTVISIBLELINE,0,0)>0,
      'Styled log no longer scrolls vertically');
    Windows.SendMessage(Log.LogMemo.Handle,WM_HSCROLL,SB_LINERIGHT,0);
    Check(GetScrollPos(Log.LogMemo.Handle,SB_HORZ)>0,'Styled log no longer scrolls horizontally');
    Shot:=Log.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../log-scroll-'+IntToStr(Mode)+'.bmp');
    finally Shot.Free;end;
  end;
  Log.LogMemo.WordWrap:=True;Log.LogMemo.WordWrap:=False;Flush;
  Log.LogMemo.Text:='Short diagnostic line';Log.LogMemo.SelStart:=5;Flush;
  Check((GetWindowLongPtr(Log.LogMemo.Handle,GWL_STYLE) and (WS_HSCROLL or WS_VSCROLL))=0,
    'Log scrollbars did not disappear after shortening');
  Check(Log.LogMemo.SelStart=5,'Styled log changed the caret');
  WriteLn('PASS log scrollbars: shared track/thumb style, light/dark, native scrolling, auto-hide and handle recreation.');
end;

procedure TestNostrRelays(Main:TLetsAssistMainForm; PPI:Integer);
var Shot:Graphics.TBitmap; Mode:Integer;
begin
 Main.SettingsMenu.ItemIndex:=Ord(spNostrRelays);Main.SettingsMenu.OnSelectionChange(nil,True);
 Application.ProcessMessages;
 Check(Main.SettingsPages.PageIndex=Ord(spNostrRelays),'Relay settings page missing');
 Check(Main.SettingsMenu.Items[3]='Nostr Relays','Relay menu must follow Proxy');
 TestMemoScroll(Main);
 Check(Main.ProjectRelaysMemo.ReadOnly and not Main.CustomRelaysMemo.ReadOnly,'Relay memo access');
 Check(Main.ProjectRelaysMemo.Lines.Count=5,'Expected five fixed project relays');
 Check(NormalizeNostrRelays(Main.ProjectRelaysMemo.Text)=NormalizeNostrRelays(PROJECT_NOSTR_RELAYS),'Project relay list changed');
 Check(Main.CustomRelaysMemo.Top>=Main.CustomRelaysTitle.Top+Main.CustomRelaysTitle.Height,'Custom title overlaps memo');
 Check(Main.SectionCustomRelays.Top>=Main.SectionProjectRelays.Top+Main.SectionProjectRelays.Height,'Relay sections overlap');
 Check(Main.RelaysHint.Top>=Main.CustomRelaysMemo.Top+Main.CustomRelaysMemo.Height,'Memo overlaps description');
 Check(Main.CustomRelaysMemo.Width>200,'Custom relay memo too narrow');
 for Mode:=0 to 1 do begin
  SetApplicationTheme(Mode);ApplyTheme(Main);Application.ProcessMessages;
  Check(Main.CustomRelaysMemo.Font.Color=THEME_TEXT,'Custom relay text theme mismatch');
  Check(Main.ProjectRelaysMemo.Font.Color=THEME_TEXT,'Project relay text theme mismatch');
  Shot:=Main.GetFormImage;
  try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../nostr-relays-'+IntToStr(PPI)+'-'+IntToStr(Mode)+'.bmp');finally Shot.Free;end;
 end;
 WriteLn('PASS Nostr relay page, memo themes and layout at DPI ',PPI);
end;

procedure TestViewerSizing;
const Widths: array[0..5] of Integer = (800, 1366, 1920, 3840, 1920, 3440);
  Heights: array[0..5] of Integer = (560, 728, 1040, 2080, 1040, 1400);
var I, J, VW, VH, CX, CY: Integer; Work, R, BeforeResize: TRect;
  Viewer: TRemoteSessionForm; Key: Word;
begin
  for I := 0 to 5 do
    for J := 0 to 2 do
    begin
      Work := Types.Rect(-Widths[I], -80, 0, Heights[I] - 80);
      CX := 16; CY := 70;
      if I = 3 then begin CX := 48; CY := 210; end;
      case J of
        0: begin VW := 3840; VH := 2160; end;
        1: begin VW := 1080; VH := 1920; end;
        else begin VW := 1280; VH := 1024; end;
      end;
      R := InitialViewerBounds(Work, CX, CY, VW, VH);
      Check((R.Top >= Work.Top + Work.Height div 10) and
        (R.Bottom <= Work.Bottom - Work.Height div 10), 'Viewer vertical margins');
      Check((R.Left >= Work.Left) and (R.Right <= Work.Right), 'Viewer workarea');
      Check(Abs((R.Width - CX) * Double(VH) / VW - (R.Height - CY)) <= 1,
        'Viewer aspect ratio');
      Check(Abs(R.Top + R.Bottom - Work.Top - Work.Bottom) <= 1, 'Viewer center');
    end;
  R := InitialViewerBounds(Types.Rect(0,0,1920,1040),16,70,3840,2160);
  Work := InitialViewerBounds(Types.Rect(0,0,3840,2080),48,210,3840,2160);
  Check((Work.Width > R.Width) and (Work.Height > R.Height), 'Larger display sizing');
  Viewer := TRemoteSessionForm.Create(nil);
  try
    Viewer.ShowRemoteWindow;
    Application.ProcessMessages;
    Check(not Viewer.Visible, 'Viewer exposed intermediate dimensions');
    Viewer.ObserveDirectVideoFrame(3840, 2160, 'sizing test', False);
    BeforeResize := Viewer.BoundsRect;
    Check(not Viewer.Visible, 'Sizing showed viewer prematurely');
    Viewer.ObserveDirectVideoFrame(3840, 2160, 'sizing test', True);
    Application.ProcessMessages;
    Check(Viewer.Visible and (Viewer.Width = BeforeResize.Width) and
      (Viewer.Height = BeforeResize.Height), 'First show changed final dimensions');
    Key := VK_F13;
    Viewer.FormKeyDown(nil, Key, []);
    Check((Viewer.BorderStyle <> bsNone) and (Key = VK_F13), 'F13 still toggles fullscreen');
    Viewer.FormKeyUp(nil, Key, []);
    Key := VK_F11;
    Viewer.FormKeyDown(nil, Key, []);
    Check((Viewer.BorderStyle = bsNone) and (Key = 0), 'F11 did not enter fullscreen');
    Key := VK_F11;
    Viewer.FormKeyDown(nil, Key, []);
    Check(Viewer.BorderStyle <> bsNone, 'F11 did not leave fullscreen');
    Work := Viewer.Monitor.WorkareaRect;
    WriteLn('Viewer bounds ', Viewer.Left, ',', Viewer.Top, ' ', Viewer.Width, 'x', Viewer.Height, ' work ', Work.Left, ',', Work.Top, ' ', Work.Width, 'x', Work.Height);
    Check((Viewer.Top >= Work.Top + Work.Height div 10 - 2) and
      (Viewer.Top + Viewer.Height <= Work.Bottom - Work.Height div 10 + 2),
      'Live viewer vertical margins');
    Windows.GetWindowRect(Viewer.Handle, R);
    Check((R.Top >= Work.Top + Work.Height div 10) and
      (R.Bottom <= Work.Bottom - Work.Height div 10), 'Native frame vertical margins');
    Viewer.SetBounds(Viewer.Left, Viewer.Top, Viewer.Width * 3 div 4,
      Viewer.Height * 3 div 4);
    Application.ProcessMessages;
    BeforeResize := Viewer.BoundsRect;
    Viewer.ObserveDirectVideoFrame(3840, 2160, 'sizing test', True);
    Application.ProcessMessages;
    Check(Viewer.Width = BeforeResize.Width, 'Frame reset user size');
    Viewer.ButtonFullScreen.Click;
    Viewer.ButtonFullScreen.Click;
    Application.ProcessMessages;
    Check(Abs(Viewer.Width - BeforeResize.Width) <= 1, 'Fullscreen lost user size');
    Viewer.ClearVideo(True);
    Viewer.ObserveDirectVideoFrame(1920, 1080, 'reconnect sizing', True);
    Application.ProcessMessages;
    Check(Viewer.Width > BeforeResize.Width, 'Reconnect did not restore initial sizing');
  finally Viewer.Free; end;
  WriteLn('PASS: viewer final size on first show, F11 only, margins, portrait, 4K/DPI, user resize, fullscreen, reconnect.');
end;

function ResourceMain(DesignMode: Boolean): TLetsAssistMainForm;
begin
  Result := TLetsAssistMainForm.CreateNew(nil);
  TDesignAccess(Result).SetDesigning(DesignMode);
  InitLazResourceComponent(Result, TForm);
  Result.OnCreate := nil;
  Result.OnDestroy := nil;
  Result.OnShow := nil;
  Result.OnResize := nil;
end;

procedure Run;
var Main: TLetsAssistMainForm; Prompt: TPasswordPromptForm;
  Validity:TPasswordValidityFixture;
  Log: TLetsAssistDiagnosticsForm; E: TNotifyEvent; Values: TNetBirdSettings;
  H: TControl; P: TPoint; A: TRect; OldPPI, TargetPPI, I: Integer;
  PageHeight, FooterHeight, ScrollRange: Integer;
  DiagnosticPath, SessionPath: string; Files: TSearchRec; LogCount: Integer;
  TextLines: TStringList; State: TSessionState; Bounds: TRect; Cycle: Integer;
  BannerText: UnicodeString; Shot: Graphics.TBitmap; PNG: TPortableNetworkGraphic;
begin
  Main := ResourceMain(True);
  try
    Main.Show;
    Application.ProcessMessages;
    P := Types.Point(Main.HomePanel.Left + 10, Main.HomePanel.Top + 10);
    H := Main.ControlAtPos(P, True, True);
    Check(H = Main.HomePanel, 'Home is covered in the IDE');
    Check(not Main.TimerUi.Enabled, 'Timer active during resource loading');
  finally Main.Free; end;
  WriteLn('PASS: Main LFM loads in design mode, Home in front, no backend startup.');

  Main := TGuiMainFixture.Create(nil);
  try
    Check(Main.FindComponent('CheckQuickRendezvous')=nil,'Manual rendezvous checkbox still present');
    Main.ThemeLightLabel.OnClick(Main.ThemeLightLabel);
    Check(ApplicationThemeIsLight and (Main.HomePanel.Color <> Main.HeaderPanel.Color),
      'Light theme is missing its two distinct surfaces');
    Check(Main.LocalIdEdit.Color = THEME_FIELD, 'Light theme missed main input fields');
    TextLines := TStringList.Create;
    try
      ReadSettings(LetsAssistDataDirectory + 'theme-v1.txt', TextLines);
      Check((TextLines.Count = 1) and (TextLines[0] = '0'), 'Theme selection was not saved');
      Check(not FileExists(LetsAssistDataDirectory + 'theme-v1.txt'), 'Theme created a legacy TXT file');
    finally TextLines.Free; end;
    Check((Main.HeaderArea.Color=Main.StatusPanel.Color) and
      (Main.HeaderPanel.Color=Main.StatusPanel.Color) and
      (Main.SettingsIconArea.Color=Main.StatusPanel.Color),'Light header and status colors differ');
    Main.ThemeSystem.Checked := True;
    Main.ThemeDark.Checked := True;
    Check(not ApplicationThemeIsLight, 'Dark theme was not restored');
    Check((Main.ThemeLightLabel.Font.Color = THEME_TEXT) and
      (Main.ThemeDarkLabel.Font.Color = THEME_TEXT) and
      (Main.ThemeSystemLabel.Font.Color = THEME_TEXT), 'Theme radio labels do not use the dark palette');
    Check(Main.ThemeLight.Parent.Name = 'SectionTheme', 'Theme has no settings section');
    WriteLn('PASS light/dark/system selection, field palette and JSON persistence.');
    Main.FElevationKnown := True;
    Main.FElevated := False;
    for State := Low(TSessionState) to High(TSessionState) do
    begin
      Main.FSessionState := State;
      Main.UpdateElevationBanner;
      Check(Main.CanRestartElevated = (State in [ssIdle, ssListening, ssFailed]), 'Elevation allowed in an active state');
      if not Main.CanRestartElevated then
      begin
        Main.ElevationClicked(nil);
        Check(not Assigned(Main.FElevationRestart), 'Busy click attempted UAC');
      end;
    end;
    Main.FSessionState := ssIdle;
    Check(Main.CanRestartElevated, 'Idle session blocked restart');
    Main.FRestoreAfterCleanup := True;
    Check(not Main.CanRestartElevated, 'Elevation allowed during pending cleanup');
    Main.FRestoreAfterCleanup := False;
    Main.FBackgroundClosing := True;
    Check(not Main.CanRestartElevated, 'Elevation allowed during shutdown');
    Main.FBackgroundClosing := False;
    Main.FElevated := True; Main.UpdateElevationBanner;
    Check(not Main.ElevationBanner.Visible and not Main.CanRestartElevated, 'Elevated process still offers restart');
    Main.FElevated := False; Main.UpdateElevationBanner;
    Check(Main.ElevationBanner.Visible and Main.ElevationLabel.Enabled, 'Idle user-mode banner unavailable');
    WriteLn('PASS elevation banner: idle-only gating, active click no-op, cleanup/shutdown blocked, hidden when elevated.');
    DiagnosticPath := LetsAssistDataDirectory + 'diagnostics-v1.txt';
    Check(not Main.SendDiagnosticLogsCheck.Checked, 'Diagnostic sharing default is not off');
    Main.SendDiagnosticLogsLabel.OnClick(Main.SendDiagnosticLogsLabel);
    Check(LoadDiagnosticSharing(DiagnosticPath), 'Diagnostic opt-in did not persist');
    Main.SendDiagnosticLogsLabel.OnClick(Main.SendDiagnosticLogsLabel);
    Check(not LoadDiagnosticSharing(DiagnosticPath), 'Diagnostic opt-out did not persist');
    TextLines := TStringList.Create;
    try
      TextLines.Text := 'unrecognized'; WriteSettings(DiagnosticPath, TextLines);
      Check(not LoadDiagnosticSharing(DiagnosticPath), 'Invalid preference enabled sharing');
      SaveDiagnosticSharing(DiagnosticPath, False);
      ForceDirectories(LetsAssistLogDirectory);
      Main.FCrashLogger := TFileLogger.Create(NewApplicationLogPath);
      Main.RecordSecurityEvent(saeApplicationStarted);
      Check(Main.FCrashLogger.BeginSession(LetsAssistLogDirectory), 'Local session log failed');
      Check(not Main.CanRestartElevated, 'Elevation allowed with an open session log');
      SessionPath := Main.FCrashLogger.FileName;
      Main.RecordSecurityEvent(saePasswordRotated);
      Main.FinalizeDiagnosticLogs;
      Main.FCrashLogger.EndSession;
      Main.RecordSecurityEvent(saeSessionClosed);
      FreeAndNil(Main.FCrashLogger);
      TextLines.LoadFromFile(SessionPath);
      Check(Pos('password_rotated', TextLines.Text) > 0, 'Security event lost from session log');
      LogCount := 0;
      if FindFirst(LetsAssistLogDirectory + '*', faAnyFile, Files) = 0 then
      try
        repeat
          if (Files.Attr and faDirectory) = 0 then Inc(LogCount);
        until FindNext(Files) <> 0;
      finally SysUtils.FindClose(Files); end;
      Check(LogCount = 2, 'Disabled sharing generated extra log files');
      Check(not DirectoryExists(LetsAssistDataDirectory + 'LogArchive'), 'Disabled sharing created an archive');
      Check(not FileExists(LetsAssistDataDirectory + 'security-events-v1.log'), 'Separate security log created');
    finally TextLines.Free; end;
    WriteLn('PASS diagnostic settings: default off, persistence, invalid fail closed, exactly two local logs, security retained.');
    Main.FListeningPort := DEFAULT_LETSASSIST_PORT;
    Main.Show;
    Main.GuiShown(nil);
    Application.ProcessMessages;
    Check(Main.ActiveControl = Main.RemoteCombo, 'Initial focus missing');
    Check(Main.SettingsMenu.Items.Count=5,'Mac Permissions exposed on Windows');
    Check(not Main.PermissionsTab.Visible,'Mac Permissions page visible on Windows');
    Check(not Main.ReceivePermissionsPanel.Visible,'Mac permissions warning visible on Windows');
    Check(not Assigned(Main.FSession) and not Assigned(Main.FQueue),
      'GUI fixture unexpectedly initialized backend state');
    Check((Main.FMyIdEdit = Main.LocalIdEdit) and
      (Main.FMyPasswordEdit = Main.LocalPasswordEdit) and
      (Main.FRemoteIdEdit = Main.RemoteCombo), 'Data fields are not bound');
    Check(Main.RemoteCombo.Text = '', 'Sample target survived integration');
    Check((Main.LocalIdEdit.Text = '') and (Main.LocalPasswordEdit.Text = ''),
      'Sample identity survived integration');
    E := @Main.ConnectClicked;
    Check(TMethod(E).Code = TMethod(Main.ConnectButton.OnClick).Code,
      'Connect does not use the validated handler');
    E := @Main.CopyBothClicked;
    Check(TMethod(E).Code = TMethod(Main.CopyDetailsLabel.OnClick).Code,
      'Copy does not use the validated handler');
    Main.FSettings.OnRelaysSaved:=nil; { No backend startup in this GUI fixture. }
    Main.CustomRelaysMemo.Text:='nos.lol'+#10+'wss://nos.lol/';
    Main.SaveRelaysButton.Click;
    Check(not SettingsExist(LetsAssistDataDirectory+'nostr-relays-v1.txt'),'Duplicate relays were saved');
    Main.CustomRelaysMemo.Text:='Relay.Example:443/Path';
    Main.FSessionState:=ssReady;Main.SaveRelaysButton.Click;
    Check(not SettingsExist(LetsAssistDataDirectory+'nostr-relays-v1.txt'),'Active session relay change was saved');
    Main.FSessionState:=ssIdle;Main.SaveRelaysButton.Click;
    Check(LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt')='wss://relay.example/Path','Relay Save handler did not persist normalized URL');
    Main.CustomRelaysMemo.Clear;Main.SaveRelaysButton.Click;
    Check(LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt')=PROJECT_NOSTR_RELAYS,'Empty GUI list did not restore defaults');
    WriteLn('PASS relay Save: validation, active-session protection, custom persistence and clear-to-default.');
    TestSettingsScroll(Main);
    Main.SettingsButton.Click;
    Check(Main.SettingsPanel.Visible and not Main.HomePanel.Visible,
      'Settings navigation failed');
    Check(Main.GrayscaleFontsCheck.Checked,'Grayscale font smoothing must default to enabled');
    Main.GrayscaleFontsLabel.OnClick(Main.GrayscaleFontsLabel);
    Check(not LoadGrayscaleFontSmoothing(LetsAssistDataDirectory),'Font smoothing label toggle did not persist');
    Main.GrayscaleFontsLabel.OnClick(Main.GrayscaleFontsLabel);
    Check(LoadGrayscaleFontSmoothing(LetsAssistDataDirectory),'Font smoothing enable did not persist');
    Check(Main.FindComponent('SectionConsent')=nil,'Removed connection approval section still exists');
    Check(Main.FindComponent('CheckAutoAcceptConsent')=nil,'Removed auto-approval checkbox still exists');
    Check(Main.SendDiagnosticLogsLabel.Caption='Send diagnostic logs to the technician',
      'Diagnostic sharing caption has a trailing period');
    Check(not Main.AlwaysAdministratorCheck.Checked, 'Administrator startup is not off by default');
    Main.FElevated := False;
    PageHeight := Main.HeaderArea.Height;
    Main.AlwaysAdministratorLabel.OnClick(Main.AlwaysAdministratorLabel);
    Check(Main.ElevationBanner.Visible, 'Administrator preference hid banner before restart');
    Check(Main.HeaderArea.Height = PageHeight, 'Administrator preference changed current header layout');
    Main.AlwaysAdministratorLabel.OnClick(Main.AlwaysAdministratorLabel);
    Check(Main.ElevationBanner.Visible, 'Disabling administrator preference hid user-mode banner');
    Check(
      (TControl(Main.FindComponent('SectionDisplay')).Top < TControl(Main.FindComponent('SectionTheme')).Top) and
      (TControl(Main.FindComponent('SectionTheme')).Top < TControl(Main.FindComponent('SectionConnection')).Top) and
      (Main.SectionAdministrator.Top >= TControl(Main.FindComponent('SectionConnection')).Top +
        TControl(Main.FindComponent('SectionConnection')).Height),
      'General sections are not in the requested order');
    Main.ListeningPortEdit.Text := '0';
    Main.SavePortButton.Click;
    Check(not SettingsExist(ListeningPortSettingsPath), 'Invalid port was saved');
    Main.ListeningPortEdit.Text := '45821';
    Main.SavePortButton.Click;
    Check(LoadListeningPort(ListeningPortSettingsPath) = 45821,
      'Port was not persisted through the validated settings API');
    Check(Main.FListeningPort = DEFAULT_LETSASSIST_PORT,
      'Saving a port changed the active listener');
    Main.SettingsMenu.ItemIndex := 1;
    Main.SettingsMenu.OnSelectionChange(nil, True);
    Application.ProcessMessages;
    Check(Main.SettingsPages.PageIndex = 1, 'Network page did not open');
    Main.SettingsMenu.ItemIndex := 2;
    Main.SettingsMenu.OnSelectionChange(nil, True);
    Application.ProcessMessages;
    Check(Main.SettingsPages.PageIndex = 2, 'Proxy page did not open');
    Check(Main.SettingsMenu.Items[2] = 'Proxy', 'Proxy navigation label missing');
    Check(not Main.ProxyHost.Enabled and not Main.ProxyPort.Enabled, 'Direct mode enables proxy fields');
    Main.ProxyManualLabel.OnClick(Main.ProxyManualLabel);
    Check(Main.ProxyHost.Enabled and Main.ProxyPort.Enabled, 'Manual mode fields disabled');
    Check(Main.ProxyUser.Enabled and Main.ProxyPassword.Enabled, 'Credentials not enabled');
    Check(Main.ProxyType.Items.CommaText='Http,Https,Socks5', 'Proxy type order mismatch');
    Check(Main.ProxyVerifyCertificate.Checked,'Proxy verification is not on by default');
    Main.ProxyType.ItemIndex:=0;Main.ProxyType.OnChange(Main.ProxyType);
    Check(not Main.ProxyVerifyCertificate.Enabled,'HTTP enables TLS checkbox');
    Main.ProxyType.ItemIndex:=1;Main.ProxyType.OnChange(Main.ProxyType);
    Check(Main.ProxyVerifyCertificate.Enabled,'HTTPS disables TLS checkbox');
    Check(Main.ProxyUser.Parent=Main.ProxyUserField, 'Proxy user parent');
    Check(Main.ProxyUserField.Parent=Main.SectionProxyServer, 'Credentials outside server section');
    Check(Main.ProxyPassword.PasswordChar<>#0, 'Proxy password is visible');
    Main.ProxyHost.Text := '192.168.178.3'; Main.ProxyPort.Text := '0';
    Main.SaveProxyButton.Click;
    Check(not SettingsExist(LetsAssistDataDirectory+'proxy-v1.txt'), 'Invalid proxy persisted');
    Main.ProxyType.ItemIndex:=0;Main.ProxyType.OnChange(Main.ProxyType);
    Check((Main.ProxyHost.Text='') and (Main.ProxyPort.Text=''),'HTTPS draft leaked into HTTP');
    Main.ProxyHost.Text:='http.fixture';Main.ProxyPort.Text:='80';
    Main.ProxyType.ItemIndex:=2;Main.ProxyType.OnChange(Main.ProxyType);
    Check(Main.ProxyHost.Text='','HTTP draft leaked into SOCKS5');
    Main.ProxyHost.Text:='socks.fixture';Main.ProxyPort.Text:='1080';
    Main.ProxyType.ItemIndex:=0;Main.ProxyType.OnChange(Main.ProxyType);
    Check((Main.ProxyHost.Text='http.fixture') and (Main.ProxyPort.Text='80'),'HTTP draft was not restored');
    Main.ProxyType.ItemIndex:=1;Main.ProxyType.OnChange(Main.ProxyType);
    Check((Main.ProxyHost.Text='192.168.178.3') and (Main.ProxyPort.Text='0'),'HTTPS draft was not restored');
    Main.ProxyPort.Text := '3128';
    Main.FSessionState:=ssReady;Main.SaveProxyButton.Click;
    Check(not SettingsExist(LetsAssistDataDirectory+'proxy-v1.txt'),'Active session proxy settings were saved');
    Check(Pos('Disconnect',Main.ProxyStatus.Caption)>0,'Active proxy change rejection missing');
    Main.FSessionState:=ssIdle;Main.SaveProxyButton.Click;
    Check(LoadProxySettings(LetsAssistDataDirectory+'proxy-v1.txt').Mode = pmManual, 'Proxy mode not saved');
    Check(Pos('Applying',Main.ProxyStatus.Caption)>0, 'Apply instruction missing');
    Check(Main.FProxyApply.Pending,'Proxy apply was not queued');
    Main.ApplyPendingProxy;
    Check(not Main.FProxyApply.Blocked,'Proxy apply failed');
    Check(Pos('https://',SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'))=1,'HTTPS was not applied');
    Main.ThemeLight.Checked := True; Application.ProcessMessages;
    Shot := Main.GetFormImage;
    try
      Check(ColorToRGB(Shot.Canvas.Pixels[5,Main.HeaderArea.Top+Main.HeaderPanel.Top+5])=
        ColorToRGB(Main.StatusPanel.Color),'Painted header color differs from status palette');
      Check(ColorToRGB(Shot.Canvas.Pixels[5,Main.StatusPanel.Top+5])=
        ColorToRGB(Main.StatusPanel.Color),'Painted status color differs from status palette');
      Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../proxy-light.bmp');
    finally Shot.Free; end;
    Main.ThemeDark.Checked := True; Application.ProcessMessages;
    Check(Main.ProxyManualLabel.Font.Color = THEME_TEXT, 'Proxy label theme mismatch');
    Shot := Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../proxy-dark.bmp'); finally Shot.Free; end;
    Main.ProxyUser.Text:='lab-user'; Main.ProxyPassword.Text:='fixture-password';
    Main.ProxyContent.Top:=-Main.SectionProxyServer.Top+18; Application.ProcessMessages;
    Shot:=Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../proxy-auth-dark.bmp');finally Shot.Free;end;
    Main.ThemeLight.Checked:=True; Application.ProcessMessages;
    Main.ProxyContent.Top:=-Main.SectionProxyServer.Top+18;
    Shot:=Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../proxy-auth-light.bmp');finally Shot.Free;end;
    Main.ThemeDark.Checked:=True;Main.ProxyContent.Top:=0;
    SystemProxyDetectionTestEnabled:=True;SystemProxyDetectionTestURL:='http://system.fixture:3129';
    Main.ProxySystem.Checked:=True;
    WaitSystemProxy(Main);
    Check(Main.ProxyHost.ReadOnly and Main.ProxyPort.ReadOnly and not Main.ProxyType.Enabled,'System endpoint is editable');
    Check((Main.ProxyHost.Text='system.fixture') and (Main.ProxyPort.Text='3129'),'System endpoint not shown');
    Check((Main.ProxyUser.Text='') and (Main.ProxyPassword.Text=''),'Manual credentials leaked into System');
    Main.ProxyUser.Text:='system-user';Main.ProxyPassword.Text:='system-password';
    Main.ProxyManual.Checked:=True;
    Check((Main.ProxyUser.Text='lab-user') and (Main.ProxyPassword.Text='fixture-password'),'Manual credentials lost on switch');
    Main.ProxySystem.Checked:=True;
    WaitSystemProxy(Main);
    Check((Main.ProxyUser.Text='system-user') and (Main.ProxyPassword.Text='system-password'),'System credentials lost on switch');
    Main.ProxyManual.Checked:=True;
    Main.ProxyVerifyCertificate.Checked:=False;
    Main.ProxyDirect.Checked := True; Main.SaveProxyButton.Click;Main.ApplyPendingProxy;
    Check((Main.ProxyHost.Text='') and (Main.ProxyPort.Text='') and (Main.ProxyUser.Text='') and
      (Main.ProxyPassword.Text='') and (Main.ProxyType.ItemIndex=0) and Main.ProxyVerifyCertificate.Checked,
      'Direct controls did not return to defaults');
    Check(LoadProxySettings(LetsAssistDataDirectory+'proxy-v1.txt').UserName='lab-user','Direct erased saved manual credentials');
    Main.ProxyManual.Checked:=True;
    Check((Main.ProxyHost.Text='192.168.178.3') and (Main.ProxyUser.Text='lab-user') and
      (Main.ProxyPassword.Text='fixture-password') and not Main.ProxyVerifyCertificate.Checked,
      'Manual settings not restored after Direct');
    Main.ProxyDirect.Checked:=True;
    Check(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')='','Direct was not applied');
    Main.SettingsMenu.ItemIndex := 1; Main.SettingsMenu.OnSelectionChange(nil,True);
    Application.ProcessMessages;
    Check(Main.MethodToken.Checked and not Main.MethodSetupKey.Checked, 'Token is not the default method');
    Check((Main.MethodTokenLabel.Font.Color = THEME_TEXT) and (Main.MethodSetupKeyLabel.Font.Color = THEME_TEXT),
      'Authentication radio labels do not follow the theme');
    Shot := Main.GetFormImage;
    try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../network-radio.bmp'); finally Shot.Free; end;
    Check(Main.MethodDescription.Top >= Main.MethodSetupKey.Top + Main.MethodSetupKey.Height,
      'Network explanation overlaps combo');
    Main.MethodTokenLabel.OnClick(Main.MethodTokenLabel);

    Main.CredentialEdit.Text := 'fixture-token';
    Main.MethodSetupKeyLabel.OnClick(Main.MethodSetupKeyLabel);

    Main.CredentialEdit.Text := 'fixture-key';
    Main.MethodTokenLabel.OnClick(Main.MethodTokenLabel);
    Check((Main.CredentialEdit.Text = 'fixture-token') and Main.VerifyButton.Enabled,
      'Switching back lost the token or Verify state');
    Main.MethodSetupKeyLabel.OnClick(Main.MethodSetupKeyLabel);
    Check(Main.CredentialEdit.Text = 'fixture-key', 'Switching back lost the setup key');
    Check(not Main.VerifyButton.Enabled, 'Setup key verification is enabled');
    Main.SaveNetworkButton.Click;
    with TWindowsNetBirdSettings.Create(NetBirdSettingsPath) do
    try
      Check(Load(Values), 'Saved network settings could not be loaded');
      Check((Values.PersonalAccessToken = 'fixture-token') and
        (Values.SetupKey = 'fixture-key'), 'Credential switch lost a value');
    finally Free; end;
    Main.SettingsButton.Click;
    Check(Main.HomePanel.Visible and not Main.SettingsPanel.Visible,
      'Back did not restore Home');
    WriteLn('PASS: real GUI bindings, Connect/Copy handlers, settings persistence,');
    WriteLn('      active port unchanged, credential switching, Home/Settings/Back.');
    Main.GuiResized(nil);
    Shot := Main.GetFormImage;
    PNG := TPortableNetworkGraphic.Create;
    try
      PNG.Assign(Shot);
      PNG.SaveToFile(ExtractFilePath(ParamStr(0)) + '..' + DirectorySeparator + 'elevation-banner-compact.png');
    finally PNG.Free; Shot.Free; end;
    Prompt := TPasswordPromptForm.Create(nil);
    try
      Prompt.Show;
      Application.ProcessMessages;
      OldPPI := Main.PixelsPerInch;
      for I := 0 to 2 do
      begin
        case I of 0: TargetPPI := 144; 1: TargetPPI := 288; else TargetPPI := 96; end;
        Main.AutoAdjustLayout(lapAutoAdjustForDPI, OldPPI, TargetPPI,
          Main.Width, Main.Width * TargetPPI div OldPPI);
        Prompt.AutoAdjustLayout(lapAutoAdjustForDPI, OldPPI, TargetPPI,
          Prompt.Width, Prompt.Width * TargetPPI div OldPPI);
        OldPPI := TargetPPI;
        Main.GuiResized(nil);
        Prompt.GuiResized(nil);
        Application.ProcessMessages;
        Check(Main.ElevationBanner.Top = 0, 'Banner not directly below title bar');
        { At 300% on a smaller physical monitor Windows may constrain the
          window width, requiring a second text line. Preserve that line. }
        Check(Main.ElevationBanner.Height < Round(66 * TargetPPI / 96), 'Banner is not compact');
        for Cycle := 1 to 3 do
        begin
          Main.WindowState := wsMinimized;
          Application.ProcessMessages;
          Main.RestoreMainWindow;
          Application.ProcessMessages;
          Main.ElevationBanner.BringToFront;
          Main.HeaderPanel.SendToBack;
          Main.HeaderArea.Realign;
          Main.GuiResized(nil);
          Check(Main.HeaderPanel.Top = Main.ElevationBanner.Height, 'Header not below banner after restore');
          Check(Main.ElevationBanner.Top = 0, 'Banner moved away from title bar after restore');
        end;
        Main.FElevated := True;
        Main.UpdateElevationBanner;
        Check(Main.HeaderArea.Height = Main.HeaderPanel.Height, 'Hidden banner left empty space');
        Check(Main.HeaderPanel.Top = 0, 'Hidden banner left space above header');
        Main.FElevated := False;
        Main.UpdateElevationBanner;
        Check(Main.ElevationBanner.Top = 0, 'Showing banner changed header order');
        Check(Main.HeaderPanel.Top = Main.ElevationBanner.Height, 'Showing banner overlaps header');
        WriteLn('PASS compact banner restore at DPI ', TargetPPI, ': height=', Main.ElevationBanner.Height);
        Check(Main.HomePanel.Top = Main.HeaderArea.Top + Main.HeaderArea.Height, 'Home overlaps header area');
        Check(Main.ElevationLabel.Left + Main.ElevationLabel.Width <= Main.ElevationBanner.ClientWidth, 'Banner text exceeds banner width');
        Check(Abs(Main.ElevationLabel.Font.Height - Main.Font.Height) <= 1, 'Banner font not scaled with main font');
        Main.Canvas.Font.Assign(Main.ElevationLabel.Font);
        Windows.SetRect(Bounds, 0, 0, Main.ElevationLabel.Width, 0);
        BannerText := UTF8Decode(Main.ElevationLabel.Caption);
        Windows.DrawTextW(Main.Canvas.Handle, PWideChar(BannerText), Length(BannerText), Bounds,
          DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
        Check(Bounds.Bottom <= Main.ElevationLabel.Height, 'Banner text clipped vertically');
        CheckElevationText(Main);
        Check(Main.RendezvousLed.Width=Main.RendezvousLed.Height,'Rendezvous LED is not round');
        Check(Main.LanPeerLed.Width=Main.RendezvousLed.Width,'LED sizes differ');
        Check(Main.LanPeerLed.Left>Main.RendezvousLed.Left+Main.RendezvousLed.Width,'LEDs overlap or order is reversed');
        Check(Main.StatusLabel.Left>Main.LanPeerLed.Left+Main.LanPeerLed.Width,'Status text overlaps LEDs');
        Check(Abs(Main.RendezvousLed.Top-Main.RendezvousLed.BorderSpacing.Top)<=1,'LED vertical alignment offset incorrect');
        Main.SettingsButton.Click;
        Application.ProcessMessages;
        Check(Main.SettingsPanel.Visible and not Main.HomePanel.Visible,'Font smoothing page is not visible');
        Check(Main.GrayscaleFontsLabel.Top>=Main.ComboMonitor.Top+Main.ComboMonitor.Height,'Font smoothing overlaps screen selector');
        Check(Main.GrayscaleFontsNote.Top>=Main.GrayscaleFontsLabel.Top+Main.GrayscaleFontsLabel.Height,'Font smoothing note overlaps label');
        Check(Main.GrayscaleFontsNote.Top+Main.GrayscaleFontsNote.Height<=Main.GrayscaleFontsNote.Parent.ClientHeight,'Screen sharing note clipped');
        Check(Main.AlwaysAdministratorLabel.Top >= Main.SectionAdministratorTitle.Top +
          Main.SectionAdministratorTitle.Height, 'Administrator checkbox overlaps section title');
        Check(Main.AlwaysAdministratorNote.Top >= Main.AlwaysAdministratorLabel.Top +
          Main.AlwaysAdministratorLabel.Height, 'Administrator note overlaps checkbox label');
        Check(Main.AlwaysAdministratorNote.Top + Main.AlwaysAdministratorNote.Height <=
          Main.SectionAdministrator.ClientHeight, 'Administrator section text is clipped');
        Shot:=Main.GetFormImage;
        try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../font-smoothing-'+IntToStr(TargetPPI)+'.bmp');finally Shot.Free;end;
        Main.SettingsButton.Click;
        Application.ProcessMessages;
        WriteLn('DPI ', TargetPPI, ': main font=', Main.LocalIdEdit.Font.Height,
          ' password font=', Prompt.FPasswordEdit.Font.Height);
        Check(Abs(Main.LocalIdEdit.Font.Height - Prompt.FPasswordEdit.Font.Height) <= 1,
          'Password and main fonts diverge at DPI scaling');
        Check(Abs(Main.LocalIdEdit.Top * 2 + Main.LocalIdEdit.Height -
          Main.IdField.ClientHeight) <= 2, 'Main text centering');
        Check(Abs(Prompt.FPasswordEdit.Top * 2 + Prompt.FPasswordEdit.Height -
          Prompt.FPasswordField.ClientHeight) <= 2, 'Password text centering');
        Check(Abs(Prompt.FConfirmButton.Top - Prompt.FPasswordField.Top -
          Prompt.FPasswordField.Height - Round(38 * TargetPPI / 96)) <= 2,
          'Password button gap is not half the previous spacing');
        Check(Prompt.FCancelButton.Top = Prompt.FConfirmButton.Top,
          'Password buttons are not aligned');
        Check(Prompt.FHintLabel.Top >= Prompt.FConfirmButton.Top + Prompt.FConfirmButton.Height,
          'Password hint overlaps buttons');
        Check(Main.RemoteCombo.Height = Main.RemoteField.ClientHeight,
          'Remote combo height differs from its frame');
        Main.SettingsButton.Click;
        Main.SettingsMenu.ItemIndex := 1;
        Main.SettingsMenu.OnSelectionChange(nil, True);
        Application.ProcessMessages;
        Main.FSettings.ReportStatus('');
        Application.ProcessMessages;
        PageHeight := Main.NetworkScroll.ClientHeight;
        FooterHeight := Main.NetworkFooter.Height;
        ScrollRange := Main.NetworkScroll.VertScrollBar.Range;
        Main.FSettings.ReportStatus('Settings saved. No credentials are configured for the selected method. Connections are limited to the local network.');
        Application.ProcessMessages;
        Check((Main.NetworkScroll.ClientHeight = PageHeight) and
          (Main.NetworkFooter.Height = FooterHeight) and
          (Main.NetworkScroll.VertScrollBar.Range = ScrollRange),
          'Network status changed page height or scrolling');
        Check(Main.NetworkStatus.Left + Main.NetworkStatus.Width < Main.SaveNetworkButton.Left,
          'Network status crosses Save left edge');
        Check(Main.NetworkStatus.Top + Main.NetworkStatus.Height <= Main.NetworkFooter.ClientHeight,
          'Network status extends past footer');
        Check(Main.MethodDescription.Top >= Main.MethodSetupKey.Top + Main.MethodSetupKey.Height,
          'Scaled authentication explanation overlaps combo');
        Check(Main.ListeningPortField.Width = Main.SavePortButton.Width,
          'Listening port field width differs from Save port');

        Check(Abs(Main.ListeningPortEdit.Top * 2 + Main.ListeningPortEdit.Height -
          Main.ListeningPortField.ClientHeight) <= 2, 'Listening port vertical centering');
        Check(Abs(Main.CredentialEdit.Top * 2 + Main.CredentialEdit.Height -
          Main.CredentialField.ClientHeight) <= 2, 'Credential vertical centering');
        Check(Abs(Main.ManagementEdit.Top * 2 + Main.ManagementEdit.Height -
          Main.ManagementField.ClientHeight) <= 2, 'Management server vertical centering');
        Check(Main.VerifyButton.Top >= Main.CredentialField.Top + Main.CredentialField.Height,
          'Verify button overlaps credential frame');
        Main.SettingsMenu.ItemIndex := 2; Main.SettingsMenu.OnSelectionChange(nil,True);
        Application.ProcessMessages; Main.GuiResized(nil);
        Check(Main.ProxyFooter.Visible and not Main.NetworkFooter.Visible, 'Proxy footer visibility');
        Check(Abs(Main.ProxyHost.Top * 2 + Main.ProxyHost.Height - Main.ProxyHostField.ClientHeight) <= 2,
          'Proxy host vertical centering');
        Check(Main.ProxyHostField.Top >= Main.ProxyHostLabel.Top + Main.ProxyHostLabel.Height,
          'Proxy host label overlap');
        Check(Main.ProxyPortField.Top >= Main.ProxyPortLabel.Top + Main.ProxyPortLabel.Height,
          'Proxy port label overlap');
        Check(Main.ProxyUserField.Height=Main.ProxyHostField.Height, 'Proxy username height mismatch');
        Check(Main.ProxyVerifyCertificate.Top>=Main.ProxyPasswordField.Top+Main.ProxyPasswordField.Height,'Certificate checkbox overlaps password');
        Check(Main.ProxyType.Width=Main.ProxyPortField.Width, 'Proxy type/port widths differ');
        Check(Main.ProxyType.Color=Main.ProxyHost.Color, 'Proxy type field color differs');
        Check(Main.ProxyHostLabel.Top>=Main.ProxyType.Top+Main.ProxyType.Height, 'Proxy type overlaps server label');
        Check(Main.PortLabel.Top>=Main.PublicRendezvousStatus.Top+Main.PublicRendezvousStatus.Height,'Quick rendezvous description overlaps port');
        Check(Main.ProxyUserLabel.Top>=Main.ProxyPortField.Top+Main.ProxyPortField.Height, 'Proxy port overlaps username label');
        Check(Main.ProxyPasswordField.Height=Main.ProxyHostField.Height, 'Proxy password height mismatch');
        Check(Abs(Main.ProxyPassword.Top*2+Main.ProxyPassword.Height-Main.ProxyPasswordField.ClientHeight)<=4, 'Proxy password not centered');
        Shot := Main.GetFormImage;
        try Shot.SaveToFile(ExtractFilePath(ParamStr(0))+'../proxy-dpi-'+IntToStr(TargetPPI)+'.bmp');finally Shot.Free;end;
        TestNostrRelays(Main,TargetPPI);
        WriteLn('PASS settings fields at DPI ', TargetPPI, ': centered; port/button width=',
          Main.ListeningPortField.Width);
        Main.SettingsButton.Click;
      end;
    finally Prompt.Free; end;
    WriteLn('PASS: integrated main/password/network scaling at 150/300/100%.');
  finally
    FreeAndNil(Main.FGuiComboLayout);
    Main.Free;
  end;

  Prompt := TPasswordPromptForm.Create(nil);
  try
    Prompt.Show;
    Prompt.FPasswordEdit.Text := 'ab12cd34';
    Check(Prompt.FPasswordEdit.PasswordChar<>#0, 'Password field is not masked in the form resource');
    Check(SendMessageW(Prompt.FPasswordEdit.Handle, EM_GETPASSWORDCHAR, 0, 0)=$25CF,
      'Windows password mask is not a Unicode bullet');
    Check(Prompt.Password='ab12cd34', 'Password mask changed the submitted value');
    Check(Prompt.FConfirmButton.Enabled, 'Validated password was rejected');
    Prompt.FPasswordEdit.Text := 'invalidl';
    Check(not Prompt.FConfirmButton.Enabled, 'Invalid password was accepted');
    Prompt.FCancelButton.Click;
    Check(Prompt.ModalResult = mrCancel, 'Cancel failed');
  finally Prompt.Free; end;
  Validity:=TPasswordValidityFixture.Create;
  try
    Check(AskTemporaryPassword(nil,'expired','',@Validity.IsValid)='',
      'Expired connection did not dismiss password dialog');
    Prompt:=TPasswordPromptForm.Create(nil);
    try
      Prompt.StillValid:=@Validity.IsValid;Prompt.FPasswordEdit.Text:='ab12cd34';
      Prompt.ConfirmClicked(nil);
      Check(Prompt.ModalResult=mrCancel,'Expired dialog accepted password');
    finally Prompt.Free;end;
  finally Validity.Free;end;
  Log := TLetsAssistDiagnosticsForm.Create(nil);
  try
    Log.Show;
    A := Log.Monitor.WorkareaRect;
    Log.SetBounds(A.Left - 30, A.Top - 30, A.Width + 400, A.Height + 400);
    Application.ProcessMessages;
    Check((Log.Left >= A.Left) and (Log.Top >= A.Top) and
      (Log.Left + Log.Width <= A.Right) and (Log.Top + Log.Height <= A.Bottom),
      'Log extends beyond screen');
    Check(Log.LogMemo.Parent = Log.LogHost, 'Log is not in its designed host');
    Check((Log.LogMemo.Left > 0) and
      (Log.LogMemo.Left + Log.LogMemo.Width < Log.LogHost.ClientWidth),
      'Log memo side margins missing');
    TestLogScrollStyle(Log);
  finally Log.Free; end;
  WriteLn('PASS: production password validation/Cancel and diagnostics bounds.');
end;

procedure TestShutdownAfterCoordinatorRelease;
var Main:TGuiMainFixture;
begin
  Main:=TGuiMainFixture.Create(nil);
  try
    Main.FBackgroundClosing:=True;
    Main.ConnectButton.Enabled:=False;
    FreeAndNil(Main.FInternetControl);
    Main.StopVideoSession(False);
    Check(not Main.ConnectButton.Enabled,'Video teardown re-enabled controls during application close');
  finally Main.Free;end;
  WriteLn('PASS video shutdown after connection coordinator release.');
end;

var MonitorFixture:string;MonitorGuid:TGuid;
begin
  try
    RequireDerivedFormResource := True;
    Application.Scaled := True;
    Application.Initialize;
    RunButtonStyleChecks;
    RunComboStyleChecks;
    RunTextHintStyleChecks;
    RunFieldBorderChecks;
    TestViewerSizing;
    Run;
    RunFileTransferChecks;
    CreateGUID(MonitorGuid);MonitorFixture:=IncludeTrailingPathDelimiter(GetTempDir(False))+'LetsAssist-monitor-'+GUIDToString(MonitorGuid);
    try RunCaptureMonitorSelectionChecks(MonitorFixture);
    finally SysUtils.DeleteFile(IncludeTrailingPathDelimiter(MonitorFixture)+'settings.json');RemoveDir(MonitorFixture);end;
    TestShutdownAfterCoordinatorRelease;
  except
    on E: Exception do begin WriteLn('FAIL: ', E.Message); Halt(1); end;
  end;
end.
