interface
uses Types, Classes, SysUtils, Forms, Buttons, LCLType, PasswordPromptForm, MacTokenCheck, SettingsPanel, WindowsNetBirdSettings, DiagnosticsForm, LetsAssistStrings, GuiLayout, GuiStatusLed, Controls, StdCtrls, ExtCtrls, Graphics,
  MacPublicReceiver, LetsAssistPublicReceiver, LetsAssistAuthenticationThrottle,
  LetsAssistNostrRelays, LetsAssistNetworkSettingsGuard, MacInternetSession, MacNetBirdSettings, LetsAssistLog, LetsAssistLogPaths, LetsAssistSettingsStore, LetsAssistVersion,
  LetsAssistSession, LetsAssistProtocol, LetsAssistCrypto, LetsAssistCursorProtocol,
  LetsAssistVideoProtocol, MacNetworkSupport, MacLanDiscovery, MacDialRetry, LetsAssistRendezvousClient,
  LetsAssistPublicRendezvousCodec, LetsAssistLanIdentity, LetsAssistAutomaticSessionFlow, LetsAssistIdentityDial, MacSessionTransport, MacFileCredential, MacVideoForm, MacVideoDecoder,
  LetsAssistVideoDecoderIntf, LetsAssistVideoEncoderIntf, LetsAssistLatestVideoFrame,
  LetsAssistRemoteInputIntf, LetsAssistAsyncVideoDecoder, LetsAssistVideoSessionPipeline,
  MacScreenCapture, LetsAssistScreenSender, LetsAssistCaptureIntf;
type
  TLetsAssistMainForm = class(TForm, ILetsAssistSessionObserver)
    HeaderArea: TPanel;
    HeaderPanel: TPanel;
    SettingsIconArea: TPanel;
    SettingsIconBackground: TShape;
    SettingsButton: TSpeedButton;
    ElevationBanner: TPanel;
    ElevationLabel: TLabel;
    StatusPanel: TPanel;
    RendezvousLed: TPaintBox;
    LanPeerLed: TPaintBox;
    StatusLabel: TLabel;
    SettingsPanel: TPanel;
    SettingsMenu: TListBox;
    SettingsDivider: TShape;
    SettingsContent: TPanel;
    NetworkFooter: TPanel;
    FooterRule: TShape;
    NetworkStatus: TLabel;
    SaveNetworkButton: TButton;
    ProxyFooter: TPanel;
    ProxyFooterRule: TShape;
    ProxyStatus: TLabel;
    SaveProxyButton: TButton;
    SettingsPages: TNotebook;
    GeneralTab: TPage;
    GeneralScrollTrack: TPaintBox;
    GeneralScroll: TScrollBox;
    GeneralContent: TPanel;
    GeneralIntro: TLabel;
    SectionDisplay: TPanel;
    SectionDisplayTitle: TLabel;
    MonitorLabel: TLabel;
    ComboMonitor: TComboBox;
    GrayscaleFontsCheck: TCheckBox;
    GrayscaleFontsLabel, GrayscaleFontsNote: TLabel;
    SectionTheme: TPanel;
    SectionThemeTitle: TLabel;
    ThemeLight: TRadioButton;
    ThemeLightLabel: TLabel;
    ThemeDark: TRadioButton;
    ThemeDarkLabel: TLabel;
    ThemeSystem: TRadioButton;
    ThemeSystemLabel: TLabel;
    SectionConnection: TPanel;
    SectionConnectionTitle: TLabel;
    PublicRendezvousStatus: TLabel;
    PortLabel: TLabel;
    ListeningPortField: TPanel;
    ListeningPortEdit: TEdit;
    SavePortButton: TButton;
    PortStatus: TLabel;
    NetworkTab: TPage;
    NetworkScrollTrack: TPaintBox;
    NetworkScroll: TScrollBox;
    NetworkContent: TPanel;
    NetworkIntro: TLabel;
    SectionAuthentication: TPanel;
    SectionAuthenticationTitle: TLabel;
    MethodLabel: TLabel;
    MethodToken: TRadioButton;
    MethodTokenLabel: TLabel;
    MethodSetupKey: TRadioButton;
    MethodSetupKeyLabel: TLabel;
    MethodDescription: TLabel;
    CredentialField: TPanel;
    CredentialEdit: TEdit;
    VerifyButton: TButton;
    SectionServer: TPanel;
    SectionServerTitle: TLabel;
    ManagementLabel: TLabel;
    ManagementField: TPanel;
    ManagementEdit: TEdit;
    ProxyTab: TPage;
    ProxyScrollTrack: TPaintBox;
    ProxyScroll: TScrollBox;
    ProxyContent: TPanel;
    SectionProxyMode: TPanel;
    ProxyModeTitle: TLabel;
    ProxyDirect: TRadioButton;
    ProxyDirectLabel: TLabel;
    ProxySystem: TRadioButton;
    ProxySystemLabel: TLabel;
    ProxyManual: TRadioButton;
    ProxyManualLabel: TLabel;
    SectionProxyServer: TPanel;
    ProxyServerTitle: TLabel;
    ProxyTypeLabel: TLabel;
    ProxyType: TComboBox;
    ProxyHostLabel: TLabel;
    ProxyHostField: TPanel;
    ProxyHost: TEdit;
    ProxyPortLabel: TLabel;
    ProxyPortField: TPanel;
    ProxyPort: TEdit;
    ProxyUserLabel: TLabel;
    ProxyUserField: TPanel;
    ProxyUser: TEdit;
    ProxyPasswordLabel: TLabel;
    ProxyPasswordField: TPanel;
    ProxyPassword: TEdit;
    ProxyVerifyCertificate: TCheckBox;
    ProxyVerifyCertificateLabel: TLabel;
    ProxyHelp: TLabel;
    NostrRelaysTab: TPage;
    RelaysScrollTrack: TPaintBox;
    RelaysScroll: TScrollBox;
    RelaysContent: TPanel;
    SectionProjectRelays: TPanel;
    ProjectRelaysTitle: TLabel;
    ProjectRelaysMemo: TMemo;
    SectionCustomRelays: TPanel;
    CustomRelaysTitle: TLabel;
    CustomRelaysMemo: TMemo;
    RelaysHint: TLabel;
    SaveRelaysButton: TButton;
    RelayStatus: TLabel;
    DiagnosticsTab: TPage;
    DiagnosticsScrollTrack: TPaintBox;
    DiagnosticsScroll: TScrollBox;
    DiagnosticsContent: TPanel;
    DiagnosticsIntro: TLabel;
    SectionLogs: TPanel;
    SectionLogsTitle: TLabel;
    OpenLogButton: TButton;
    SectionSharing: TPanel;
    SectionSharingTitle: TLabel;
    SendDiagnosticLogsCheck: TCheckBox;
    SendDiagnosticLogsLabel: TLabel;
    DiagnosticSharingNote: TLabel;
    HomePanel: TPanel;
    ColumnDivider: TShape;
    ReceiveTitle: TLabel;
    LocalIdLabel: TLabel;
    IdField: TPanel;
    LocalIdEdit: TEdit;
    LocalPasswordLabel: TLabel;
    LocalPasswordField: TPanel;
    LocalPasswordEdit: TEdit;
    CopyDetailsLabel: TLabel;
    ConnectTitle: TLabel;
    RemoteField: TPanel;
    RemoteCombo: TComboBox;
    ConnectButton: TButton;
    TimerUi: TTimer;
    procedure FormKeyDown(Sender:TObject;var Key:Word;Shift:TShiftState);
    procedure GuiResized(Sender:TObject);
    procedure SettingsButtonClick(Sender: TObject);
    procedure ShowPasswordEntry;
    procedure FormKeyUp(Sender:TObject;var Key:Word;Shift:TShiftState);
    procedure GuiShown(Sender:TObject);
    procedure SettingsIconEnter(Sender:TObject);
    procedure SettingsIconLeave(Sender:TObject);
    procedure SettingsIconPaint(Sender:TObject);
    procedure SettingsMenuDrawItem(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
    procedure OpenLogClicked(Sender:TObject);
    procedure VerifyTokenRequested(Sender:TObject);
    procedure RelaysSaving(Sender:TObject);
    procedure ProxySaving(Sender:TObject);
    procedure ProxySaved(Sender:TObject);
    procedure ApplyPendingProxy;
    function NetworkSettingsActivity:TNetworkSettingsActivity;
    constructor Create(AOwner:TComponent);override;

    procedure ConnectButtonClick(Sender: TObject);
    procedure StopButtonClick(Sender: TObject);
    procedure PasswordPromptClosed(Sender:TObject;var ACloseAction:TCloseAction);
    procedure TimerUiTimer(Sender: TObject);
    procedure SessionStateChanged(AState: TSessionState; const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType; const ADetail: string);
    procedure SessionClipboardTextReceived(const AText: UTF8String);
    procedure SessionLogLinesReceived(const ALines: UTF8String);
    procedure SessionRemoteCursorStateReceived(const AState: TRemoteCursorState);
    procedure SessionVideoReceiverFeedbackReceived(const AFeedback: TVideoReceiverFeedback);
    procedure SessionVideoSenderActivityReceived(const AActivity: TVideoSenderActivity);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure ThemeChanged(Sender:TObject);
    procedure ThemeLabelClick(Sender:TObject);
  public
    PasswordPrompt:TPasswordPromptForm;
  private
    FSettings:TLetsAssistSettingsPanel;
    FCaptureNative:TMacCaptureAccess;
    FInputInjector:IRemoteInputInjector;
    FScreenSender:TScreenSender;
    FLastLocalCursorState:TRemoteCursorState;
    FLocalCursorInitialized:Boolean;
    FReceiverDisplay:Cardinal;
    FTemporaryPassword:string;
    FListeningPort:Word;
    FNextListen:QWord;
    FReceiverPermissionState:string;
    FProxyApplyPending,FProxyApplyFailed:Boolean;
    FDiagnostics:TLetsAssistDiagnosticsForm;
    FTokenCheck:TMacTokenCheck;
    FSettingsIconHovered,FGuiUpdating:Boolean;
    FRendezvousLedPainter,FLanPeerLedPainter:TSmoothStatusLed;
    FSessionShellStatus:string;
    FShellStatusHoldTick:QWord;
    FThemeMode:Integer;
    FThemeReady,FThemeLoading:Boolean;
    FReceiver:TMacPublicReceiver;
    FReceiverThrottle:TAuthenticationThrottle;
    FReceiverDetail,FPendingReceiverDial:string;
    FNextReceiver:QWord;
    FInternet: TMacInternetSession;
    FInternetDialed, FClosingRequested: Boolean;
    FRestoreAfterCleanup:Boolean;
    FDialTarget, FAdmittedPassword, FInternetDetail: string;
    FLogger: TFileLogger;
    FCrypto: TOpaqueCryptoLibrary;
    FCredential: TMacFileCredential;
    FTransport: TMacSessionTransport;
    FSession: TSessionController;
    FNextPing: QWord;
    FAutomaticFlow: TAutomaticSessionFlow;
    FNetwork: TMacNetworkSupport;
    FDiscovery: TMacLanDiscovery;
    FSigner: IRendezvousSigner;
    FLocalId, FLanPin: string;
    FIdentityDial: TIdentityDial;
    FDialRetry: TMacDialRetry;
    FDialHost: string;
    FDialPort: Word;
    FLibraryDirectory: string;
    FAssistant: Boolean;
    FVideoWindow: TMacRemoteVideoForm;
    FVideoPipeline: TSessionVideoReceivePipeline;
    FAsyncDecoder: TAsyncVideoDecoder;
    FDecoderRef: IVideoDecoder;
    FLatestFrame: TLatestDecodedVideoFrame;
    FFrameSink: IDecodedVideoFrameSink;
    FNextKeyFrame, FNextFeedback, FFeedbackTick: QWord;
    FFeedbackFrames: TLatestVideoFrameStatistics;
    procedure ResumePublicReceiver;
    procedure PollPublicReceiver;
    procedure SuspendPublicReceiver;
    procedure ResumeListening;
    procedure StartScreenSender;
    procedure SendLocalCursorState;
    procedure UpdateConnectionLeds;
    procedure HoldShellStatus(const AText:string);
    procedure ClosePasswordPrompt;
    procedure PollPasswordPrompt;
    function PasswordRequested:Boolean;
    procedure AuthenticatePassword(const Value:string);
    procedure SyncThemeControls;
    procedure PollInternet;
    procedure BeginPublicIdDial(const Target:string);
    procedure PollIdentity;
    procedure SendRemoteInput(const Event: TRemoteInputEvent);
    procedure UpdateVideoControl;
    procedure StartVideo;
    procedure StopVideo;
    procedure PollVideo;
    procedure UpdateSessionControls;
    procedure MinimizeReceiverWindow(Data:PtrInt);
    procedure SessionError(const Detail: string);
    procedure RememberRemoteTarget(const Target:string);
    procedure ApplyAppearance;
    procedure RecordEvent(const MessageText: string);
  end;
var LetsAssistMainForm: TLetsAssistMainForm;
implementation
uses Math, LetsAssistProxy, LetsAssistProxySettings, LetsAssistNativeProxy, LetsAssistEndpoint, LetsAssistRecentTargets, LetsAssistTheme, MacConnectButtonStyle, MacControlMetrics, MacAppearance, MacDeviceIdentity, LetsAssistHeartbeat, LetsAssistListeningPort, LetsAssistFFmpegH264Encoder;

constructor TLetsAssistMainForm.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);
  { The original resource includes a Windows screen-sharing preference.
    Keep it in the shared LFM, but do not offer it in the Mac application. }
  GrayscaleFontsCheck.Visible:=False;
  GrayscaleFontsLabel.Visible:=False;
  GrayscaleFontsNote.Visible:=False;
  { Windows resource is authored at 120 DPI. Cocoa geometry uses logical
    points; backing pixels (Retina) must not scale the logical window again. }
  Scaled:=True;
  if PixelsPerInch<>96 then AutoAdjustLayout(lapAutoAdjustForDPI,PixelsPerInch,96,Width,Round(Width*96/PixelsPerInch));
end;
procedure TLetsAssistMainForm.FormKeyUp(Sender:TObject;var Key:Word;Shift:TShiftState);
begin end;
procedure TLetsAssistMainForm.GuiShown(Sender:TObject);
begin
  GuiResized(Sender);
  ApplyMacTextFocusStyle(Self);
  if RemoteCombo.CanFocus then RemoteCombo.SetFocus;
end;
procedure TLetsAssistMainForm.OpenLogClicked(Sender:TObject);
begin FDiagnostics.Show;ApplyMacTextFocusStyle(FDiagnostics);FDiagnostics.BringToFront;end;
function TLetsAssistMainForm.NetworkSettingsActivity:TNetworkSettingsActivity;
begin
  Result:=Default(TNetworkSettingsActivity);
  Result.ProxyApplying:=FProxyApplyPending;
  Result.PendingOperations:=FClosingRequested or not Assigned(FSession) or
    Assigned(FInternet) or Assigned(FTokenCheck) or
    (FPendingReceiverDial<>'') or (Assigned(FReceiver) and FReceiver.Busy);
  Result.SessionActive:=Assigned(FSession) and
    not (FSession.State in [ssIdle,ssListening,ssFailed]);
  Result.AdmissionPending:=(Assigned(FIdentityDial) and FIdentityDial.Pending) or
    (Assigned(FDialRetry) and FDialRetry.Pending) or Assigned(PasswordPrompt);
  Result.SessionCleanup:=Assigned(FLogger) and FLogger.SessionActive;
end;
procedure TLetsAssistMainForm.RelaysSaving(Sender:TObject);
begin
  CheckNetworkSettingsChange(NetworkSettingsActivity,True);
  SuspendPublicReceiver;
end;
procedure TLetsAssistMainForm.ProxySaving(Sender:TObject);
begin CheckNetworkSettingsChange(NetworkSettingsActivity);SuspendPublicReceiver;end;
procedure TLetsAssistMainForm.ProxySaved(Sender:TObject);
begin FProxyApplyPending:=True;UpdateSessionControls;end;
procedure TLetsAssistMainForm.ApplyPendingProxy;
begin
  if not FProxyApplyPending or FClosingRequested or Assigned(FInternet) or
    Assigned(FTokenCheck) or Assigned(FReceiver) then Exit;
  if Assigned(FSession) and not (FSession.State in [ssIdle,ssListening,ssFailed]) then Exit;
  FProxyApplyPending:=False;
  try
    InitializeProxySettings(LetsAssistDataDirectory+'proxy-v1.txt');
    ConfigureNativeProxy;
    if Assigned(FSession) and (FSession.State=ssListening) then
      FSession.StopListening;
    FProxyApplyFailed:=False;
    ProxyStatus.Caption:=StrProxyApplied;
    RecordEvent('Proxy settings applied without restarting the application');
  except on E:Exception do begin
    FProxyApplyFailed:=True;
    ProxyStatus.Caption:=Format(StrProxyApplyFailed,[E.Message]);
    RecordEvent(ProxyStatus.Caption);
  end;end;
  UpdateConnectionLeds;
end;
procedure TLetsAssistMainForm.VerifyTokenRequested(Sender:TObject);
var V:TNetBirdSettings;C:TMacNetBirdConfig;
begin
  if FProxyApplyPending or FProxyApplyFailed then begin FSettings.ReportStatus(StrApplyProxyFirst);Exit;end;
  if Assigned(FTokenCheck) then Exit;
  V:=FSettings.CurrentSettings;C:=Default(TMacNetBirdConfig);
  C.Kind:=mcToken;C.Secret:=V.PersonalAccessToken;C.ManagementURL:=V.ManagementUrl;
  try
    if C.Secret='' then begin FSettings.ReportStatus(StrEnterTokenFirst);Exit;end;
    FTokenCheck:=TMacTokenCheck.Create(FLibraryDirectory+'libletsassist_http.dylib',C);
    FSettings.ReportStatus(StrCheckInProgress);
  finally ClearMacSecret(C.Secret);ClearMacSecret(V.PersonalAccessToken);ClearMacSecret(V.SetupKey);end;
end;
{$I ../MainFormRendering.inc}
procedure TLetsAssistMainForm.RecordEvent(const MessageText: string);
begin
  if not Assigned(FDiagnostics) then Exit;
  if FDiagnostics.LogMemo.Lines.Count >= 300 then FDiagnostics.LogMemo.Lines.Delete(0);
  FDiagnostics.LogMemo.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + Copy(MessageText, 1, 512));
  if Assigned(FLogger) then FLogger.Log(llInfo, MessageText);
end;
procedure TLetsAssistMainForm.FormKeyDown(Sender:TObject;var Key:Word;Shift:TShiftState);
begin
  if (Key=VK_OEM_COMMA) and (ssMeta in Shift) then begin
    Key:=0;
    if not SettingsPanel.Visible then SettingsButtonClick(Self);
  end;
end;
procedure TLetsAssistMainForm.GuiResized(Sender:TObject);
begin
  if FGuiUpdating or (csLoading in ComponentState) or not Assigned(RemoteCombo) or
    not Assigned(ConnectButton) or not Assigned(LocalIdEdit) then Exit;
  FGuiUpdating:=True;
  try
  RemoteCombo.HandleNeeded;LocalIdEdit.HandleNeeded;LocalPasswordEdit.HandleNeeded;
  RemoteField.BevelOuter:=bvLowered;
  { The outer LFM field keeps its 40-point footprint. Center the native
    single-line editor inside it so display and live editing share geometry. }
  RemoteCombo.Align:=alNone;
  RemoteCombo.Anchors:=[akLeft,akTop,akRight];
  RemoteCombo.Constraints.SetInterfaceConstraints(0,LocalIdEdit.Height,0,LocalIdEdit.Height);
  RemoteCombo.SetBounds(0,(RemoteField.ClientHeight-LocalIdEdit.Height) div 2,
    RemoteField.ClientWidth,LocalIdEdit.Height);
  ApplyMacEntryMetrics(RemoteCombo,RemoteField);
  StyleMacConnectButton(ConnectButton);
  StyleMacSettingsButtons(SettingsPanel);
  CenterEdit(CredentialEdit,CredentialField);CenterEdit(ManagementEdit,ManagementField);
  CenterEdit(ListeningPortEdit,ListeningPortField);
  ClearMacEditBackground(CredentialEdit);ClearMacEditBackground(ManagementEdit);
  ClearMacEditBackground(ListeningPortEdit);
  ClearMacEditBackground(ProxyHost);ClearMacEditBackground(ProxyPort);
  ClearMacEditBackground(ProxyUser);ClearMacEditBackground(ProxyPassword);
  IdField.Color:=RemoteField.Color;LocalPasswordField.Color:=RemoteField.Color;
  LocalIdEdit.Color:=RemoteField.Color;LocalPasswordEdit.Color:=RemoteField.Color;
  LocalIdEdit.Top:=(IdField.ClientHeight-LocalIdEdit.Height) div 2;
  LocalPasswordEdit.Top:=(LocalPasswordField.ClientHeight-LocalPasswordEdit.Height) div 2;
  ClearMacEditBackground(LocalIdEdit);ClearMacEditBackground(LocalPasswordEdit);
  finally FGuiUpdating:=False;end;
end;
procedure TLetsAssistMainForm.SettingsButtonClick(Sender:TObject);
begin
  if FSettings.Visible then begin
    FSettings.Visible:=False;HomePanel.Visible:=True;HomePanel.BringToFront;
    SettingsButton.Hint:=StrSettingsButton;
  end else begin
    HomePanel.Visible:=False;FSettings.ShowPage(spGeneral);
    SettingsButton.Hint:='Back to connection';
    ApplyMacTextFocusStyle(Self);
  end;
end;
procedure TLetsAssistMainForm.ShowPasswordEntry;
begin
  if FClosingRequested then Exit;

  SettingsPanel.Visible:=False;HomePanel.Visible:=True;
  SettingsButton.Hint:='Settings';
  ConnectButton.Default:=False;
  if not Assigned(PasswordPrompt) then begin
    PasswordPrompt:=TPasswordPromptForm.Create(Self);
    PasswordPrompt.OnClose:=@PasswordPromptClosed;
    ApplyTheme(PasswordPrompt);

    PasswordPrompt.Show;
    ClearMacEditBackground(PasswordPrompt.FPasswordEdit);
  end else PasswordPrompt.BringToFront;
  if PasswordPrompt.FPasswordEdit.CanFocus then PasswordPrompt.FPasswordEdit.SetFocus;
end;
procedure TLetsAssistMainForm.PasswordPromptClosed(Sender:TObject;var ACloseAction:TCloseAction);
begin
  PasswordPrompt.FPasswordEdit.Clear;
  PasswordPrompt.ModalResult:=mrCancel;ACloseAction:=caHide;
end;
procedure TLetsAssistMainForm.ClosePasswordPrompt;
begin
  if not Assigned(PasswordPrompt) then Exit;
  PasswordPrompt.FPasswordEdit.Clear;
  FreeAndNil(PasswordPrompt);
end;
function TLetsAssistMainForm.PasswordRequested:Boolean;
var Detail,Path:string;Port:Word;
begin
  Result:=Assigned(FSession) and FSession.AwaitingTemporaryPassword;
  if Assigned(FInternet) then Result:=not FInternetDialed and
    (FInternet.Snapshot(Detail,Path,Port)=misPassword);
end;
procedure TLetsAssistMainForm.PollPasswordPrompt;
var Value:string;ResultCode:Integer;
begin
  if not Assigned(PasswordPrompt) then Exit;
  if not PasswordRequested then begin ClosePasswordPrompt;Exit;end;
  ResultCode:=PasswordPrompt.ModalResult;
  if ResultCode=mrNone then Exit;
  Value:='';
  try
    if ResultCode=mrOK then Value:=PasswordPrompt.Password;
    ClosePasswordPrompt;
    if ResultCode=mrOK then AuthenticatePassword(Value) else StopButtonClick(Self);
  finally ClearMacSecret(Value);end;
end;
procedure TLetsAssistMainForm.ApplyAppearance;
begin
  SetMacApplicationAppearance(FThemeMode);SetApplicationTheme(FThemeMode);
  ApplyTheme(Self);
  if Assigned(FDiagnostics) then ApplyTheme(FDiagnostics);
  GuiResized(nil);
  if HandleAllocated then ApplyMacTextFocusStyle(Self);
end;
procedure TLetsAssistMainForm.FormCreate(Sender: TObject);
var Values: TStringList; LibraryDirectory: string;
begin
  Caption := 'LetsAssist ' + LETSASSIST_VERSION;
  EnableUnifiedSettings(LetsAssistDataDirectory);
  FDiagnostics:=TLetsAssistDiagnosticsForm.Create(Self);
  FRendezvousLedPainter:=TSmoothStatusLed.CreateBound(Self,RendezvousLed);
  FLanPeerLedPainter:=TSmoothStatusLed.CreateBound(Self,LanPeerLed);
  UpdateConnectionLeds;
  FSettings:=TLetsAssistSettingsPanel.CreateBound(Self,SettingsPanel);
  FSettings.OnShowDiagnostics:=@OpenLogClicked;
  FSettings.OnVerifyToken:=@VerifyTokenRequested;
  FSettings.OnRelaysSaving:=@RelaysSaving;
  FSettings.OnProxySaving:=@ProxySaving;FSettings.OnProxySaved:=@ProxySaved;
  SettingsButton.OnClick:=@SettingsButtonClick;
  ConnectButton.OnClick:=@ConnectButtonClick;
  ThemeLight.OnChange:=@ThemeChanged;ThemeDark.OnChange:=@ThemeChanged;ThemeSystem.OnChange:=@ThemeChanged;
  ThemeLightLabel.OnClick:=@ThemeLabelClick;ThemeDarkLabel.OnClick:=@ThemeLabelClick;ThemeSystemLabel.OnClick:=@ThemeLabelClick;
  OnCloseQuery:=@FormCloseQuery;
  ElevationBanner.Visible:=False;HeaderArea.Height:=HeaderPanel.Height;
  { These adapters are not implemented on macOS yet. Keep the original UI. }
  ComboMonitor.Enabled:=False;CopyDetailsLabel.Enabled:=False;
  { This original setting controls Windows font smoothing, not the Mac viewer. }
  GrayscaleFontsCheck.Enabled:=False;GrayscaleFontsLabel.Enabled:=False;
  SendDiagnosticLogsCheck.Enabled:=False;SendDiagnosticLogsLabel.Enabled:=False;
  LocalPasswordEdit.Enabled:=False;
  FThemeMode := 2;
  ThemeLight.AccessibleName:='Light';
  ThemeDark.AccessibleName:='Dark';
  ThemeSystem.AccessibleName:='Follow system';
  try
    if not EnsureDirectory(LetsAssistLogDirectory) then
      raise EInOutError.Create('Cannot create the log directory.');
    FLogger := TFileLogger.Create(NewApplicationLogPath);
    FIdentityDial := TIdentityDial.Create(FLogger);
    EnableUnifiedSettings(LetsAssistDataDirectory);
    RemoteCombo.TextHint:=StrRemoteIdHint;
    try
      LoadRecentTargets(LetsAssistDataDirectory+'recent-targets.txt',RemoteCombo.Items);
    except on E:Exception do FLogger.Log(llWarning,
      'Could not load recent connections: '+E.Message);end;
    RemoteCombo.ItemIndex:=-1;
    RemoteCombo.Text:='';
    Values := TStringList.Create;
    try
      ReadSettings(LetsAssistDataDirectory + 'theme-v1.txt', Values);
      if Values.Count > 0 then
        if (Values[0] = '0') or (Values[0] = '1') or (Values[0] = '2') then
          FThemeMode := StrToInt(Values[0]);
    finally Values.Free; end;
    LibraryDirectory := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../Frameworks/');
    FLibraryDirectory := LibraryDirectory;
    FProxyApplyPending:=True;ApplyPendingProxy;
    FCrypto := TOpaqueCryptoLibrary.Create(LibraryDirectory + 'libletsassist_crypto.dylib');
    FNetwork:=TMacNetworkSupport.Create(LibraryDirectory+'libletsassist_network.dylib');
    FSigner:=FNetwork.DeviceSigner(FCrypto);
    FLocalId:=PublicIdentity(FCrypto,FSigner.DeviceKey);
    LocalIdEdit.Text:=DisplayMacIdentity(FLocalId);
    FCredential := EnsureMacDeviceIdentity(LetsAssistDataDirectory, FCrypto);
    FTransport := TMacSessionTransport.Create(FLogger,
      LibraryDirectory + 'libmsquic.dylib', FCredential);
    FCaptureNative:=TMacCaptureAccess.Create(LibraryDirectory+'libletsassist_capture.dylib');
    if Length(FCaptureNative.Displays)=0 then raise Exception.Create('No capture display is available');
    FReceiverDisplay:=FCaptureNative.Displays[0].ID;
    FInputInjector:=TMacRemoteInputInjector.Create(FCaptureNative,FReceiverDisplay);
    FSession := TSessionController.Create(FTransport, FLogger, 'LetsAssist Mac',
      FCrypto, FTransport, FInputInjector, nil, True, True, nil,
      LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_PROXY_ENABLED or LETSASSIST_CAPABILITY_SCREEN_VIEW or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
      LETSASSIST_CAPABILITY_SCREEN_CAPTURE or LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or
      LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND or LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE);
    FDiscovery:=TMacLanDiscovery.Create(FNetwork,FCrypto,FSigner,FCredential.Sha256Fingerprint);
    FAutomaticFlow:=TAutomaticSessionFlow.Create(FLogger);
    FReceiverThrottle:=TAuthenticationThrottle.Create;
    FDialRetry:=TMacDialRetry.Create;
    FSession.SetObserver(Self);
    TimerUi.Enabled := True;
    RecordEvent('Application opened. LAN screen viewing and receiving are available.');
    FCaptureNative.ScreenPermission(True);
    FCaptureNative.InputPermission(True);
    ResumeListening;
    FSessionShellStatus:=SessionStateName(FSession.State);
    StatusLabel.Caption:=FSessionShellStatus;
  except
    on E: Exception do begin
      StatusLabel.Caption := Format(StrConnectionFailed,[E.Message]);

      RecordEvent('Startup error: ' + E.Message);
    end;
  end;
  SyncThemeControls;
  ApplyAppearance;
  FThemeReady:=True;
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.SyncThemeControls;
begin
  FThemeLoading:=True;
  try
    ThemeLight.Checked:=FThemeMode=0;
    ThemeDark.Checked:=FThemeMode=1;
    ThemeSystem.Checked:=FThemeMode=2;
  finally FThemeLoading:=False;end;
end;
procedure TLetsAssistMainForm.ThemeLabelClick(Sender:TObject);
begin
  if Sender=ThemeLightLabel then ThemeLight.Checked:=True
  else if Sender=ThemeDarkLabel then ThemeDark.Checked:=True
  else if Sender=ThemeSystemLabel then ThemeSystem.Checked:=True;
end;
procedure TLetsAssistMainForm.ThemeChanged(Sender:TObject);
var Values:TStringList;Mode:Integer;
begin
  if FThemeLoading or not FThemeReady or not (Sender is TRadioButton) or
    not TRadioButton(Sender).Checked then Exit;
  if Sender=ThemeLight then Mode:=0
  else if Sender=ThemeDark then Mode:=1 else Mode:=2;
  Values:=TStringList.Create;
  try
    Values.Add(IntToStr(Mode));
    try
      WriteSettings(LetsAssistDataDirectory+'theme-v1.txt',Values);
      FThemeMode:=Mode;ApplyAppearance;

      RecordEvent('Appearance preference saved.');
    except on E:Exception do begin
      SyncThemeControls;
      StatusLabel.Caption:=Format(StrNotSaved,[E.Message]);
      RecordEvent(StatusLabel.Caption);
    end;end;
  finally Values.Free;end;
end;
procedure TLetsAssistMainForm.FormDestroy(Sender: TObject);
begin
  TimerUi.Enabled := False;
  Application.RemoveAsyncCalls(Self);
  ClosePasswordPrompt;
  FreeAndNil(FTokenCheck);
  FreeAndNil(FSettings);
  FreeAndNil(FInternet);
  FreeAndNil(FReceiver);FreeAndNil(FReceiverThrottle);
  ClearMacSecret(FAdmittedPassword);
  FreeAndNil(FScreenSender);
  StopVideo;
  FreeAndNil(FVideoWindow);
  if Assigned(FSession) then FSession.SetObserver(nil);
  FreeAndNil(FDialRetry);
  FreeAndNil(FAutomaticFlow);
  FreeAndNil(FSession);
  FInputInjector:=nil;FreeAndNil(FCaptureNative);
  ClearMacSecret(FTemporaryPassword);
  FreeAndNil(FTransport);
  FreeAndNil(FCredential);
  FreeAndNil(FIdentityDial);
  FreeAndNil(FDiscovery);
  FSigner:=nil;
  FreeAndNil(FNetwork);
  FreeAndNil(FCrypto);
  if Assigned(FLogger) then FLogger.Log(llInfo, 'Application closed.');
  FreeAndNil(FLogger);
end;

procedure TLetsAssistMainForm.UpdateSessionControls;
var Idle: Boolean; State: TSessionState;
begin
  Idle := False; State := ssFailed;
  if Assigned(FSession) then begin
    State := FSession.State;
    Idle := State in [ssIdle, ssListening, ssFailed];
  end;
  Idle:=Idle and not Assigned(FInternet) and (FPendingReceiverDial='') and
    not (Assigned(FReceiver) and FReceiver.Busy);
  if Assigned(FIdentityDial) then Idle:=Idle and not FIdentityDial.Pending;
  if Assigned(FDialRetry) then Idle:=Idle and not FDialRetry.Pending;

  ConnectButton.Enabled := Idle and Assigned(FSession) and not FProxyApplyPending and not FProxyApplyFailed;
  RemoteCombo.Enabled := Idle;
  ConnectButton.Visible:=True;
  ConnectButton.Default:=Idle and not Assigned(PasswordPrompt);
  if Assigned(PasswordPrompt) and not PasswordRequested then ClosePasswordPrompt;
  NetworkTab.Enabled:=Idle;NetworkFooter.Enabled:=Idle;
end;
procedure TLetsAssistMainForm.SessionError(const Detail: string);
begin
  if Assigned(FIdentityDial) then FIdentityDial.Cancel;
  FLanPin:='';
  if Assigned(FInternet) then FInternet.Cancel;
  FPendingReceiverDial:='';
  if Assigned(FReceiver) then FReceiver.Cancel;
  ClearMacSecret(FAdmittedPassword);
  if Assigned(FDialRetry) then FDialRetry.Cancel;
  RecordEvent('Session error: ' + Detail);
  if Assigned(FTransport) then begin FTransport.Stop; FTransport.Pump; end;
  LocalPasswordEdit.Clear; ClosePasswordPrompt;
  HoldShellStatus(Copy(Detail, 1, 240));
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.RememberRemoteTarget(const Target:string);
var CurrentText:string;
begin
  CurrentText:=RemoteCombo.Text;
  try
    RememberTarget(RemoteCombo.Items,Target);
    RemoteCombo.Text:=CurrentText;
    SaveRecentTargets(LetsAssistDataDirectory+'recent-targets.txt',RemoteCombo.Items);
  except on E:Exception do begin
    RemoteCombo.Text:=CurrentText;
    RecordEvent('Could not save recent connections: '+E.Message);
  end;end;
end;
procedure TLetsAssistMainForm.ConnectButtonClick(Sender: TObject);
var Target: string; Endpoint:TRemoteEndpoint;TargetKind:TRemoteTargetKind;
  Lookup:TIdentityDialResult;
begin
  try
    if FProxyApplyPending or FProxyApplyFailed then begin HoldShellStatus(StrApplyProxyBeforeConnect);Exit;end;
    if Assigned(FIdentityDial) and FIdentityDial.Pending then begin
      HoldShellStatus(StrLanLookupInProgress);Exit;end;
    if Assigned(FInternet) then begin
      HoldShellStatus(StrSessionAlreadyRunning);Exit;end;
    if Assigned(FSession) and (FSession.State in [ssConnecting,ssNegotiating,
      ssAwaitingPassword,ssAuthenticating,ssAwaitingConsent,ssReady,ssDisconnecting]) then
      raise Exception.Create(StrSessionAlreadyRunning);
    Target:=Trim(RemoteCombo.Text);
    TargetKind:=ClassifyRemoteTarget(Target);
    if TargetKind=rtkEmpty then raise Exception.Create(StrEnterRemoteId);
    if TargetKind=rtkLegacyIdentity then raise Exception.Create(StrLegacyRemoteId);
    if (TargetKind=rtkIdentity) and (DigitsOnly(Target)=FLocalId) then
      raise Exception.Create(StrOwnNumberDialled);
    if Assigned(FReceiver) then begin
      if not FReceiver.TryCancelIdle then begin HoldShellStatus(StrSessionAlreadyRunning);Exit;end;
      FPendingReceiverDial:=Target;UpdateSessionControls;Exit;
    end;
    if TargetKind=rtkAddress then begin
      Endpoint:=ParseRemoteEndpoint(Target,DEFAULT_LETSASSIST_PORT);
      RememberRemoteTarget(Target);
      FDialRetry.Cancel;FAutomaticFlow.Reset;FAssistant:=True;FLanPin:='';
      FDialTarget:=Target;FInternetDialed:=False;FInternetDetail:='';
      ClearMacSecret(FAdmittedPassword);ClosePasswordPrompt;
      FSession.Connect(Endpoint.Host,Endpoint.Port);
      Exit;
    end;
    Target:=DigitsOnly(Target);
    if Target=FLocalId then raise Exception.Create(StrOwnNumberDialled);
    RememberRemoteTarget(Target);
    FDialRetry.Cancel;
    FAutomaticFlow.Reset; FAssistant:=True; FLanPin:=''; ClosePasswordPrompt;
    FDialTarget:=Target;FInternetDialed:=False;FInternetDetail:='';
    ClearMacSecret(FAdmittedPassword);
    FShellStatusHoldTick:=0;
    if ProxyConfigured then Lookup:=FIdentityDial.Start(Target,nil)
    else Lookup:=FIdentityDial.Start(Target,FDiscovery);
    if Lookup=idrPublic then
      BeginPublicIdDial(Target)
    else StatusLabel.Caption:=Format(StrLookingForLanComputer,[Target]);
  except on E: Exception do SessionError(E.Message); end;
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  FClosingRequested:=True;
  FRestoreAfterCleanup:=False;
  ClosePasswordPrompt;
  CanClose:=(not Assigned(FInternet) or FInternet.Finished) and
    (not Assigned(FReceiver) or FReceiver.Finished);
  if not CanClose then begin FClosingRequested:=True;StopButtonClick(Self);end;
end;
procedure TLetsAssistMainForm.PollInternet;
var State:TMacInternetState;Detail,Path,DisplayDetail,Notice:string;Port:Word;
begin
  if not Assigned(FInternet) then Exit;
  Notice:=FInternet.TakeNotice;
  if Notice<>'' then RecordEvent('The private network is wider than this session needs: '+Notice);
  State:=FInternet.Snapshot(Detail,Path,Port);
  case State of
    misLookingUp:DisplayDetail:=Format(StrLookingForComputer,[FDialTarget]);
    misPassword:DisplayDetail:=StrPasswordPromptForRemote;
    misAuthenticating:DisplayDetail:=StrCheckingPassword;
    misPreparing:DisplayDetail:=StrPreparingPrivateNetwork;
    misPreparingProxy:DisplayDetail:=StrPreparingProxyConnection;
    misReady:DisplayDetail:=StrConnectingOverPrivateNetwork;
    misStopping,misStopped:DisplayDetail:=StrConnectionCancelled;
    misFailed:DisplayDetail:=Format(StrConnectionFailed,[Detail]);
  end;
  if FInternet.Finished then begin
    State:=FInternet.Snapshot(Detail,Path,Port);
    FreeAndNil(FInternet);ClearMacSecret(FAdmittedPassword);
    if FInternetDialed then begin FTransport.Stop;FTransport.Pump;end;
    FInternetDialed:=False;HoldShellStatus(DisplayDetail);
    RecordEvent(Detail);
    if FClosingRequested and not Assigned(FReceiver) then Close;
    Exit;
  end;
  if Detail<>FInternetDetail then begin
    FInternetDetail:=Detail;
    if FSession.State<>ssReady then begin StatusLabel.Caption:=DisplayDetail;end;
    RecordEvent(Detail);
    if State=misPassword then ShowPasswordEntry;
  end;
  if (State=misFailed) and FInternetDialed then begin FTransport.Stop;FTransport.Pump;end;
  if (State=misReady) and not FInternetDialed then begin
    FInternetDialed:=True;FDialRetry.Cancel;
    RecordEvent('Private-network relay ready; starting the authenticated session.');
    FSession.Connect('127.0.0.1',Port);
  end;
end;
procedure TLetsAssistMainForm.BeginPublicIdDial(const Target:string);
begin
  FDialTarget:=Target;
  FInternet:=TMacInternetSession.Create(FCrypto,FSigner,FLibraryDirectory,Target,FLocalId,
    LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'));
  StatusLabel.Caption:=Format(StrLookingForComputer,[Target]);
end;
procedure TLetsAssistMainForm.PollIdentity;
var Endpoint:TIdentityDialEndpoint;Result:TIdentityDialResult;Allowed:Boolean;
begin
  if Assigned(FDiscovery) then begin
    if not ProxyConfigured and not FProxyApplyPending and not FProxyApplyFailed and
      (FSession.State=ssListening) and not FAssistant then
      FDiscovery.SetListeningPort(FListeningPort)
    else FDiscovery.SetListeningPort(0);
  end;
  if not Assigned(FIdentityDial) then Exit;
  Allowed:=not (FClosingRequested or FProxyApplyPending or FProxyApplyFailed or ProxyConfigured) and not Assigned(FInternet) and
    (FSession.State in [ssIdle,ssListening,ssFailed]);
  Result:=FIdentityDial.Poll(Allowed,Endpoint);
  if Result=idrPublic then begin BeginPublicIdDial(FIdentityDial.Target);Exit;end;
  if Result<>idrLan then Exit;
  FLanPin:=Endpoint.Fingerprint; FDialHost:=Endpoint.Host; FDialPort:=Endpoint.Port;
  FDialRetry.BeginAttempt;
  RecordEvent(Format('LAN ID discovery verified; connecting directly to %s:%d',
    [Endpoint.Host,Endpoint.Port]));
  FSession.Connect(Endpoint.Host,Endpoint.Port);
end;
procedure TLetsAssistMainForm.StopButtonClick(Sender: TObject);
begin
  if Assigned(FIdentityDial) then FIdentityDial.Cancel;
  FLanPin:='';
  if Assigned(FInternet) then FInternet.Cancel;
  FPendingReceiverDial:='';
  if Assigned(FReceiver) then FReceiver.Cancel;
  ClearMacSecret(FAdmittedPassword);
  if Assigned(FDialRetry) then FDialRetry.Cancel;
  try
    FTransport.Stop;
    FTransport.Pump;
    LocalPasswordEdit.Clear; ClosePasswordPrompt;
    HoldShellStatus(StrConnectionCancelled);
  except on E: Exception do SessionError(E.Message); end;
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.AuthenticatePassword(const Value:string);
var Password: string;
begin
  try
    if (FLanPin<>'') and not LanCertificateMatches(FLanPin,FTransport.AuthenticationChannelBinding) then
      raise Exception.Create('The peer certificate does not match the requested ID.');
    Password := NormalizeTemporaryPassword(Value);
    ClosePasswordPrompt;
    if Assigned(FInternet) and not FInternetDialed then begin
      if not FInternet.SupplyPassword(Password) then raise Exception.Create('The Internet connection is not waiting for a password.');
      ClearMacSecret(FAdmittedPassword);FAdmittedPassword:=Password;
    end else FSession.SupplyTemporaryPassword(Password);
  except on E: Exception do begin
    StatusLabel.Caption := E.Message;
    if Assigned(FSession) and FSession.AwaitingTemporaryPassword then begin
      ShowPasswordEntry;PasswordPrompt.FHintLabel.Caption:=E.Message;
    end else SessionError(E.Message);
  end; end;
  ClearMacSecret(Password);
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.HoldShellStatus(const AText:string);
begin StatusLabel.Caption:=AText;FShellStatusHoldTick:=GetTickCount64+8000;end;
procedure TLetsAssistMainForm.UpdateConnectionLeds;
begin
  UpdateConnectionLed(RendezvousLed,FRendezvousLedPainter,
    (Assigned(FInternet) and FInternet.RendezvousReady) or
    (Assigned(FReceiver) and FReceiver.RendezvousReady),StrRendezvousReady,StrRendezvousUnavailable);
  UpdateConnectionLed(LanPeerLed,FLanPeerLedPainter,
    not ProxyConfigured and Assigned(FDiscovery) and FDiscovery.Available,StrLanPeerReady,StrLanPeerUnavailable);
end;
procedure TLetsAssistMainForm.TimerUiTimer(Sender: TObject);
var Tick: QWord;
begin
  if not Assigned(FSession) then Exit;
  try
    if Assigned(FTokenCheck) and FTokenCheck.Finished then begin
      if FTokenCheck.Success then FSettings.ReportStatus(StrTokenValid)
      else FSettings.ReportStatus(Format(StrCheckReportFailed,[StrTokenCannotMint]));
      FreeAndNil(FTokenCheck);
    end;
    ApplyPendingProxy;
    FTransport.Pump;
    PollPublicReceiver;
    ResumeListening;
    if Assigned(FScreenSender) then FScreenSender.Poll;
    if FDialRetry.Take(GetTickCount64) then begin
      RecordEvent('Retrying the verified peer once with a fresh connection.');
      FSession.Connect(FDialHost,FDialPort);
    end;
    PollIdentity;
    PollInternet;
    if FClosingRequested then begin
      if not Assigned(FInternet) and not Assigned(FReceiver) then Close;
      Exit;
    end;
    if FRestoreAfterCleanup and not Assigned(FInternet) and
      not (Assigned(FReceiver) and FReceiver.Busy) then begin
      FRestoreAfterCleanup:=False;
      if not FClosingRequested and (FSession.State in [ssIdle,ssListening,ssFailed]) then
        RestoreMinimizedForm(Self);
    end;
    FAutomaticFlow.Advance(FSession);
    PollVideo;
    if Assigned(FVideoWindow) then FVideoWindow.RefreshPointerCursor;
    if not FAssistant and (FSession.State=ssReady) then SendLocalCursorState;
    Tick := GetTickCount64;
    UpdateConnectionLeds;
    if (FShellStatusHoldTick<>0) and (Tick>=FShellStatusHoldTick) then begin
      FShellStatusHoldTick:=0;StatusLabel.Caption:=FSessionShellStatus;
    end;
    if (FSession.State = ssReady) and (Tick >= FNextPing) then begin
      if not FSession.CheckHeartbeatTimeout(Tick) then FSession.Ping(Tick);
      FNextPing := Tick + LETSASSIST_HEARTBEAT_INTERVAL_MS;
    end;
    UpdateSessionControls;
    PollPasswordPrompt;
  except on E: Exception do SessionError(E.Message); end;
end;
procedure TLetsAssistMainForm.MinimizeReceiverWindow(Data:PtrInt);
begin
  { Finish pending focus/control updates before asking AppKit to miniaturize.
    A disconnect or application close may have overtaken the queued request. }
  if not FClosingRequested and Assigned(FSession) and not FAssistant and
    (FSession.State=ssReady) then MinimizeForm(Self);
end;
procedure TLetsAssistMainForm.SessionStateChanged(AState: TSessionState; const ADetail: string);
begin
  FShellStatusHoldTick:=0;
  FSessionShellStatus:=SessionStateName(AState)+' - '+ADetail;
  StatusLabel.Caption:=FSessionShellStatus;
  RecordEvent(StatusLabel.Caption);
  if Assigned(FReceiver) then begin
    if not FAssistant and (AState in [ssConnecting,ssNegotiating,ssAwaitingPassword,
      ssAuthenticating,ssAwaitingConsent,ssReady]) then FReceiver.MarkSessionUnderway;
    if AState in [ssIdle,ssFailed,ssDisconnecting] then FReceiver.Cancel;
  end;
  if AState=ssIdle then FDialRetry.ConnectionClosed(GetTickCount64);
  if SessionIdleIsFinal(AState,FSession.State) or (AState=ssFailed) then
    FRestoreAfterCleanup:=not FClosingRequested;
  if AState = ssAwaitingPassword then begin
    FDialRetry.ReachedPeer;
    if (FLanPin<>'') and not LanCertificateMatches(FLanPin,FTransport.AuthenticationChannelBinding) then begin
      FSession.Disconnect('The peer certificate does not match the requested ID.');
      Exit;
    end;
    if FLanPin<>'' then RecordEvent('Peer TLS certificate matches the signed LAN identity.');

    if Assigned(FInternet) and FInternetDialed then begin
      if FAdmittedPassword='' then raise Exception.Create('The admitted password is no longer available.');
      FSession.SupplyTemporaryPassword(FAdmittedPassword);
      ClearMacSecret(FAdmittedPassword);
    end else begin
      ShowPasswordEntry;
    end;
  end;
  if AState in [ssIdle, ssFailed, ssDisconnecting] then begin
    FLocalCursorInitialized:=False;
    FreeAndNil(FScreenSender);
    StopVideo;
    if AState=ssIdle then begin
      ClearMacSecret(FTemporaryPassword);FNextListen:=GetTickCount64+250;
    end;
    if Assigned(FInternet) and FInternetDialed then FInternet.Cancel(ADetail);
  end;
  if AState in [ssIdle, ssFailed, ssReady] then begin
    LocalPasswordEdit.Clear; ClosePasswordPrompt;
  end;
  if AState = ssReady then begin
    FRestoreAfterCleanup:=False;
    FNextPing := GetTickCount64;

    if Assigned(FInternet) then FInternet.MarkSessionActive;
    if FAssistant then StartVideo
    else Application.QueueAsyncCall(@MinimizeReceiverWindow,0);
  end;
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.UpdateVideoControl;
begin
  if Assigned(FVideoWindow) and Assigned(FSession) then
    FVideoWindow.SetControlState(FSession.CanSendRemoteInput);
end;
procedure TLetsAssistMainForm.SendRemoteInput(const Event: TRemoteInputEvent);
begin
  if not Assigned(FSession) or not FSession.CanSendRemoteInput then Exit;
  try FSession.SendRemoteInput(Event);
  except on E: Exception do begin
    FVideoWindow.Input.SetPermission(False);
    SessionError(E.Message);
  end; end;
end;
procedure TLetsAssistMainForm.SuspendPublicReceiver;
begin
  if Assigned(FReceiver) and not FReceiver.TryCancelIdle then
    raise Exception.Create(StrSessionAlreadyRunning);
end;
procedure TLetsAssistMainForm.ResumePublicReceiver;
begin
  if Assigned(FReceiver) or FAssistant or FClosingRequested or
    (GetTickCount64<FNextReceiver) or (FPendingReceiverDial<>'') or
    FProxyApplyPending or FProxyApplyFailed or (FSession.State<>ssListening) or
    (FTemporaryPassword='') then Exit;
  FReceiverDetail:='';
  FReceiver:=TMacPublicReceiver.Create(FCrypto,FSigner,FReceiverThrottle,
    FLibraryDirectory,FLocalId,FNetwork.LocalIPv4Address,FTemporaryPassword,
    LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'),FListeningPort);
end;
procedure TLetsAssistMainForm.PollPublicReceiver;
var State:TPublicReceiverState;Detail,DisplayDetail,Target:string;
begin
  if not Assigned(FReceiver) then Exit;
  State:=FReceiver.Snapshot(Detail);
  if Detail<>FReceiverDetail then begin
    FReceiverDetail:=Detail;
    if Detail<>'' then RecordEvent(Detail);
    DisplayDetail:='';
    case State of
      prsListening:DisplayDetail:=FSessionShellStatus;
      prsPassword:DisplayDetail:=StrTechnicianAskingPassword;
      prsCredential:DisplayDetail:=StrPasswordVerified;
      prsJoining:DisplayDetail:=StrPreparingPrivateNetwork;
      prsWaiting:DisplayDetail:=StrWaitingForTechnician;
      prsRefused:DisplayDetail:=StrConnectionAttemptRefused;
      prsFailed:DisplayDetail:=StrNoTechnicianConnected;
    end;
    if (DisplayDetail<>'') and (FSession.State in [ssIdle,ssListening]) then
      StatusLabel.Caption:=DisplayDetail;
  end;
  if not FReceiver.Finished then Exit;
  FreeAndNil(FReceiver);
  FNextReceiver:=GetTickCount64+1000;
  if State=prsFailed then FNextReceiver:=GetTickCount64+5000;
  if (FPendingReceiverDial<>'') and not FClosingRequested then begin
    Target:=FPendingReceiverDial;FPendingReceiverDial:='';
    RemoteCombo.Text:=Target;ConnectButtonClick(Self);
  end;
end;
procedure TLetsAssistMainForm.ResumeListening;
var Port:Word;ScreenAllowed,InputAllowed:Boolean;PermissionState:string;
begin
  if FClosingRequested or not Assigned(FSession) or not Assigned(FCaptureNative) or
    (GetTickCount64<FNextListen) or Assigned(FInternet) or FProxyApplyPending or
    FProxyApplyFailed or (FPendingReceiverDial<>'') or
    (Assigned(FReceiver) and FReceiver.Busy) then Exit;
  if Assigned(FIdentityDial) and FIdentityDial.Pending then Exit;
  if Assigned(FDialRetry) and FDialRetry.Pending then Exit;
  if FSession.State=ssListening then begin
    Port:=LoadListeningPort(LetsAssistDataDirectory+'listening-port.txt');
    if Port<>FListeningPort then FSession.StopListening
    else ResumePublicReceiver;
    Exit;
  end;
  if not ShouldResumeListening(True,FSession.State,FSession.AuthenticationRetryDelayMs) then Exit;
  FNextListen:=GetTickCount64+1000;
  ScreenAllowed:=FCaptureNative.ScreenPermission(False);
  InputAllowed:=FCaptureNative.InputPermission(False);
  PermissionState:=Format('macOS receiver permissions: screen=%s input=%s',
    [BoolToStr(ScreenAllowed,True),BoolToStr(InputAllowed,True)]);
  if PermissionState<>FReceiverPermissionState then begin
    FReceiverPermissionState:=PermissionState;RecordEvent(PermissionState);
  end;
  if not ScreenAllowed or not InputAllowed then Exit;
  FAssistant:=False;
  if FTemporaryPassword='' then FTemporaryPassword:=FCrypto.GenerateTemporaryPassword;
  FListeningPort:=LoadListeningPort(LetsAssistDataDirectory+'listening-port.txt');
  FSession.Listen(FListeningPort,FTemporaryPassword);
  LocalPasswordEdit.Text:=FTemporaryPassword;LocalPasswordEdit.Enabled:=True;
  ResumePublicReceiver;
end;
procedure TLetsAssistMainForm.SendLocalCursorState;
var State:TRemoteCursorState;
begin
  if (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)=0 then Exit;
  if not FCaptureNative.ReadCursor(FReceiverDisplay,State) then Exit;
  if FLocalCursorInitialized and RemoteCursorStatesEqual(State,FLastLocalCursorState) then Exit;
  FSession.SendRemoteCursorState(State);
  FLastLocalCursorState:=State;FLocalCursorInitialized:=True;
end;
procedure TLetsAssistMainForm.StartScreenSender;
var Capture:IScreenCapture;Encoder:IVideoEncoder;Codec:TVideoCodec;
begin
  if Assigned(FScreenSender) or not FSession.CanStartVideoSend then Exit;
  if FSession.NegotiatedVideoCodec=nvcHevc then Codec:=vcHevc else Codec:=vcH264;
  Capture:=TMacScreenCapture.Create(FCaptureNative,FReceiverDisplay,24,
    (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)=0);
  Encoder:=TFFmpegH264Encoder.Create(FLibraryDirectory+'libletsassist_video.dylib',FLogger,False,Codec);
  FScreenSender:=TScreenSender.Create(FSession,Capture,Encoder,Codec);
end;
procedure TLetsAssistMainForm.StartVideo;
var Native: IVideoDecoder; Codec: TVideoCodec;
begin
  if (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0 then begin

    Exit;
  end;
  StopVideo;
  if FSession.NegotiatedVideoCodec = nvcNone then begin

    Exit;
  end;
  if FSession.NegotiatedVideoCodec = nvcHevc then Codec := vcHevc else Codec := vcH264;
  Native := TMacVideoDecoder.Create(FLibraryDirectory + 'libletsassist_video.dylib');
  FAsyncDecoder := TAsyncVideoDecoder.Create(Native);
  FDecoderRef := FAsyncDecoder;
  FLatestFrame := TLatestDecodedVideoFrame.Create;
  FFrameSink := FLatestFrame;
  FVideoPipeline := TSessionVideoReceivePipeline.Create(FDecoderRef, FFrameSink, Codec);
  if not Assigned(FVideoWindow) then begin
    FVideoWindow := TMacRemoteVideoForm.Create(Self);
    FVideoWindow.OnDisconnect := @StopButtonClick;
    FVideoWindow.Input.OnInput := @SendRemoteInput;
  end;
  FVideoWindow.ClearVideo;
  UpdateVideoControl;
  FNextKeyFrame := 0; FNextFeedback := 0; FFeedbackTick := GetTickCount64;
  FFeedbackFrames := Default(TLatestVideoFrameStatistics);
  FSession.SetVideoObserver(FVideoPipeline);
  FSession.AnnounceVideoReceiveReady;

end;
procedure TLetsAssistMainForm.StopVideo;
begin
  if Assigned(FTransport) then FTransport.SetVideoObserver(nil);
  FreeAndNil(FVideoPipeline);
  FDecoderRef := nil; FAsyncDecoder := nil;
  FFrameSink := nil; FLatestFrame := nil;
  if Assigned(FVideoWindow) then begin FVideoWindow.Hide; FVideoWindow.ClearVideo; end;
end;
procedure TLetsAssistMainForm.PollVideo;
var Frame: TDecodedVideoFrame; Generation: QWord; Statistics: TAsyncVideoDecoderStatistics;
    Feedback: TVideoReceiverFeedback; Tick, Elapsed: QWord;
    Frames: TLatestVideoFrameStatistics;
begin
  if not Assigned(FVideoPipeline) then Exit;
  if FVideoPipeline.Failed then raise EVideoDecoder.Create(FVideoPipeline.ErrorDetail);
  Statistics := FAsyncDecoder.Statistics;
  if Statistics.LastError <> '' then raise EVideoDecoder.Create(Statistics.LastError);
  if FLatestFrame.TryTakeLatest(Frame, Generation) then
    try FVideoWindow.DisplayFrame(Frame); finally ClearDecodedVideoFrame(Frame); end;
  Tick := GetTickCount64;
  if FAsyncDecoder.AwaitingKeyFrame and (Tick >= FNextKeyFrame) then begin
    FSession.RequestVideoKeyFrame; FNextKeyFrame := Tick + 1000;
  end;
  if FSession.CanSendVideoReceiverFeedback and (Tick >= FNextFeedback) then begin
    Feedback := Default(TVideoReceiverFeedback);
    Frames := FLatestFrame.Statistics;
    Elapsed := Max(QWord(1), Tick - FFeedbackTick);
    Feedback.DisplayQueueMilliseconds := Min(QWord(65535),
      Max(FAsyncDecoder.ConsumeQueueAgeHighWaterMilliseconds, Frames.LastDisplayQueueLatencyMilliseconds));
    Feedback.DecodedFramesPerSecondTenths := Min(QWord(65535),
      (Frames.FramesReceived - FFeedbackFrames.FramesReceived)*10000 div Elapsed);
    Feedback.DisplayedFramesPerSecondTenths := Min(QWord(65535),
      (Frames.FramesDisplayed - FFeedbackFrames.FramesDisplayed)*10000 div Elapsed);
    Feedback.StaleFramesReplacedSinceLastReport := Min(QWord(65535),
      Frames.FramesReplaced - FFeedbackFrames.FramesReplaced + FAsyncDecoder.ConsumeLostPacketCount);
    FFeedbackFrames := Frames; FFeedbackTick := Tick;
    FSession.SendVideoReceiverFeedback(Feedback);
    FNextFeedback := Tick + 500;
  end;
end;
procedure TLetsAssistMainForm.SessionMessage(AMessageType: TMessageType; const ADetail: string);
begin
  if (AMessageType=mtVideoReceiveReady) and not FAssistant then StartScreenSender;
  if (AMessageType=mtVideoKeyFrameRequest) and Assigned(FScreenSender) then
    FScreenSender.RequestKeyFrame;
  if AMessageType in [mtControlGranted, mtControlDenied, mtControlRevoked, mtControlRequest] then begin
    UpdateVideoControl;
    case AMessageType of
      mtControlGranted: RecordEvent('Remote control is active.');
      mtControlDenied: RecordEvent('The peer denied remote control.');
      mtControlRevoked: RecordEvent('Remote control ended.');
    end;
  end;
end;
procedure TLetsAssistMainForm.SessionClipboardTextReceived(const AText: UTF8String);
begin end;
procedure TLetsAssistMainForm.SessionLogLinesReceived(const ALines: UTF8String);
begin end;
procedure TLetsAssistMainForm.SessionRemoteCursorStateReceived(const AState: TRemoteCursorState);
begin if Assigned(FVideoWindow) then FVideoWindow.SetRemoteCursorState(AState);end;
procedure TLetsAssistMainForm.SessionVideoReceiverFeedbackReceived(const AFeedback: TVideoReceiverFeedback);
begin if Assigned(FScreenSender) then FScreenSender.ReceiverFeedback(AFeedback);end;
procedure TLetsAssistMainForm.SessionVideoSenderActivityReceived(const AActivity: TVideoSenderActivity);
begin end;
