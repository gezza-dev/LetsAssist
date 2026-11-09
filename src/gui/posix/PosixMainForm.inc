interface
{$IFDEF DARWIN}
uses GuiReleaseUpdate, LetsAssistFallbackVideoEncoder, LetsAssistEventTiming, MacDisplayModes, LetsAssistDisplayModes, LetsAssistSessionScreenResolution, GuiSessionScreenResolution, MacGpuVideoPresenter, MacPermissionsPanel, GuiSessionResources,GuiConnectionStart,GuiInternetController,GuiPasswordEntry, LetsAssistSessionLifecycle, MacGraphicControlHint, LetsAssistVideoReceiverControl, MacProcessMetrics, LetsAssistProcessMetrics, LetsAssistVideoSenderAdaptation, LetsAssistVideoRecovery, GuiDiagnosticSharing, LetsAssistSessionDiagnostics, GuiCaptureMonitorSelection, LetsAssistDisplayPreference, Types, Classes, Menus, SysUtils, Forms, Buttons, LCLType, PasswordPromptForm, MacTokenCheck, SettingsPanel, WindowsNetBirdSettings, DiagnosticsForm, LetsAssistStrings, GuiLayout, GuiStatusLed, Controls, StdCtrls, ExtCtrls, Graphics,
  MacTransportPump, GuiSessionCodecMenu, LetsAssistSessionCodecSelection,
  LetsAssistSessionVideoQuality, LetsAssistSessionWallpaper, MacDesktopWallpaper, LetsAssistSessionTelemetry, LetsAssistVideoEncodingPipeline, FileTransferDisk, FileTransferForm, MacClipboard, LetsAssistSessionClipboard, MacPublicReceiver, LetsAssistPublicReceiver, LetsAssistAuthenticationThrottle,
  LetsAssistNostrRelays, LetsAssistNetworkSettingsGuard, LetsAssistProxyApplyState, MacInternetSession, MacNetBirdSettings, LetsAssistLog, LetsAssistLogPaths, LetsAssistSettingsStore, LetsAssistVersion,
  LetsAssistSession, LetsAssistProtocol, LetsAssistCrypto, LetsAssistCursorProtocol,
  LetsAssistVideoProtocol, MacNetworkSupport, MacLanDiscovery, MacDialRetry, LetsAssistRendezvousClient,
  LetsAssistPublicRendezvousCodec, LetsAssistLanIdentity, LetsAssistAutomaticSessionFlow, LetsAssistIdentityDial, MacSessionTransport, MacFileCredential, MacVideoForm, MacVideoDecoder,
  LetsAssistVideoDecoderIntf, LetsAssistVideoEncoderIntf, LetsAssistLatestVideoFrame,
  LetsAssistRemoteInputIntf, LetsAssistAsyncVideoDecoder, LetsAssistVideoSessionPipeline,
  MacScreenCapture, MacSessionIndicator, LetsAssistScreenSender, LetsAssistCaptureIntf;
{$ELSE}
uses GuiReleaseUpdate, LetsAssistFallbackVideoEncoder,LetsAssistEventTiming,LetsAssistDisplayModes,LetsAssistSessionScreenResolution,GuiSessionScreenResolution,GuiSessionResources,GuiConnectionStart,GuiInternetController,GuiPasswordEntry,LetsAssistSessionLifecycle,LetsAssistVideoReceiverControl,LetsAssistProcessMetrics,LetsAssistVideoSenderAdaptation,LetsAssistVideoRecovery,GuiDiagnosticSharing,LetsAssistSessionDiagnostics,GuiCaptureMonitorSelection,LetsAssistDisplayPreference,Types,Classes,Menus,SysUtils,Forms,Buttons,LCLType,PasswordPromptForm,SettingsPanel,WindowsNetBirdSettings,DiagnosticsForm,LetsAssistStrings,GuiLayout,GuiStatusLed,Controls,StdCtrls,ExtCtrls,Graphics,GuiSessionCodecMenu,LetsAssistSessionCodecSelection,LetsAssistSessionVideoQuality,LetsAssistSessionWallpaper,LetsAssistSessionTelemetry,LetsAssistVideoEncodingPipeline,FileTransferDisk,FileTransferForm,LetsAssistSessionClipboard,LetsAssistPublicReceiver,LetsAssistAuthenticationThrottle,LetsAssistNostrRelays,LetsAssistNetworkSettingsGuard,LetsAssistProxyApplyState,LetsAssistLog,LetsAssistLogPaths,LetsAssistSettingsStore,LetsAssistVersion,LetsAssistSession,LetsAssistProtocol,LetsAssistCrypto,LetsAssistCursorProtocol,LetsAssistVideoProtocol,LetsAssistRendezvousClient,LetsAssistPublicRendezvousCodec,LetsAssistLanIdentity,LetsAssistAutomaticSessionFlow,LetsAssistIdentityDial,LetsAssistVideoDecoderIntf,LetsAssistVideoEncoderIntf,LetsAssistLatestVideoFrame,LetsAssistRemoteInputIntf,LetsAssistAsyncVideoDecoder,LetsAssistVideoSessionPipeline,LetsAssistScreenSender,LetsAssistCaptureIntf,LinuxDesktopWallpaper,LinuxDesktopEnvironment,LinuxApplicationIcon,LinuxControlStyle,LinuxDisplayModes,LinuxScreenCapture,LinuxSessionIndicator,LinuxClipboard,LinuxDeviceIdentity,LinuxProcessMetrics,RemoteSessionForm,LetsAssistNativeFFmpegDecoder,LetsAssistPemCredential,LetsAssistQueuedTransport,GuiTransportPump,LetsAssistPosixNetwork,LetsAssistPosixLanDiscovery,LetsAssistNativeTokenCheck,LetsAssistNativeNetBirdSettings,LetsAssistPosixInternetSession,LetsAssistPosixPublicReceiver,LetsAssistDialRetry;
{$ENDIF}
type
  TDesktopAccess = {$IFDEF DARWIN}TMacCaptureAccess{$ELSE}TLinuxDesktopAccess{$ENDIF};
  TDesktopSessionIndicator = {$IFDEF DARWIN}TMacSessionIndicator{$ELSE}TLinuxSessionIndicator{$ENDIF};
  TDesktopInputInjector = {$IFDEF DARWIN}TMacRemoteInputInjector{$ELSE}TLinuxRemoteInputInjector{$ENDIF};
  TDesktopCredential = {$IFDEF DARWIN}TMacFileCredential{$ELSE}TPemFileCredential{$ENDIF};
  TDesktopTransport = {$IFDEF DARWIN}TMacSessionTransport{$ELSE}TQueuedSessionTransport{$ENDIF};
  TDesktopTransportPump = {$IFDEF DARWIN}TMacTransportPump{$ELSE}TGuiTransportPump{$ENDIF};
  TDesktopNetwork = {$IFDEF DARWIN}TMacNetworkSupport{$ELSE}TPosixNetworkSupport{$ENDIF};
  TDesktopLanDiscovery = {$IFDEF DARWIN}TMacLanDiscovery{$ELSE}TPosixLanDiscovery{$ENDIF};
  TDesktopTokenCheck = {$IFDEF DARWIN}TMacTokenCheck{$ELSE}TNativeTokenCheck{$ENDIF};
  TDesktopNetBirdConfig = {$IFDEF DARWIN}TMacNetBirdConfig{$ELSE}TNativeNetBirdConfig{$ENDIF};
  TDesktopInternetSession = {$IFDEF DARWIN}TMacInternetSession{$ELSE}TPosixInternetSession{$ENDIF};
  TDesktopPublicReceiver = {$IFDEF DARWIN}TMacPublicReceiver{$ELSE}TPosixPublicReceiver{$ENDIF};
  TDesktopDialRetry = {$IFDEF DARWIN}TMacDialRetry{$ELSE}TDialRetry{$ENDIF};
  TDesktopVideoForm = {$IFDEF DARWIN}TMacRemoteVideoForm{$ELSE}TRemoteSessionForm{$ENDIF};
  TDesktopVideoDecoder = {$IFDEF DARWIN}TMacVideoDecoder{$ELSE}TNativeFFmpegDecoder{$ENDIF};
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
    PermissionsTab: TPage;
    PermissionsScroll: TScrollBox;
    PermissionsScrollTrack: TPaintBox;
    PermissionsContent, SectionAccessibilityPermission, SectionScreenRecordingPermission,
      SectionFullDiskPermission, ReceivePermissionsPanel: TPanel;
    PermissionsIntro, PermissionsHelp, ReceivePermissionsTitle, ReceivePermissionsMessage,
      AccessibilityPermissionTitle, AccessibilityPermissionDescription, AccessibilityPermissionStatus,
      ScreenRecordingPermissionTitle, ScreenRecordingPermissionDescription, ScreenRecordingPermissionStatus,
      FullDiskPermissionTitle, FullDiskPermissionDescription, FullDiskPermissionStatus: TLabel;
    AccessibilityPermissionLed, ScreenRecordingPermissionLed, FullDiskPermissionLed: TPaintBox;
    AccessibilityPermissionButton, ScreenRecordingPermissionButton, FullDiskPermissionButton,
      ShowPermissionsButton: TButton;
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
    SectionAdministrator: TPanel;
    SectionAdministratorTitle, AlwaysAdministratorLabel, AlwaysAdministratorNote: TLabel;
    AlwaysAdministratorCheck: TCheckBox;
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
    NetBirdDashboardLabel: TLabel;
    NetBirdCredentialLink: TLabel;
    UpdateBanner: TPanel;
    UpdateBannerLabel: TLabel;
    UpdateCheckTimer: TTimer;
    TimerUi: TTimer;
    procedure UpdateBannerClicked(Sender: TObject);
    procedure UpdateCheckTimerTimer(Sender: TObject);
    procedure NetBirdDashboardClicked(Sender: TObject);
    procedure FormKeyDown(Sender:TObject;var Key:Word;Shift:TShiftState);
    procedure GuiResized(Sender:TObject);
    procedure SettingsButtonClick(Sender: TObject);
    procedure ShowPasswordEntry;
    procedure FormKeyUp(Sender:TObject;var Key:Word;Shift:TShiftState);
    procedure GuiShown(Sender:TObject);
    procedure SettingsIconEnter(Sender:TObject);
    procedure SettingsIconLeave(Sender:TObject);
    procedure SettingsIconPaint(Sender:TObject);
{$IFDEF LINUX}    procedure RemoteIdDropDown(Sender:TObject);{$ENDIF}
    procedure ShowPermissions(Sender:TObject);
    procedure SettingsMenuDrawItem(Control:TWinControl;Index:Integer;ARect:TRect;State:TOwnerDrawState);
    procedure SettingsMenuMouseMove(Sender:TObject;Shift:TShiftState;X,Y:Integer);
    procedure SettingsMenuMouseLeave(Sender:TObject);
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
    PasswordEntry:TPasswordEntry;
    function GetPasswordPrompt:TPasswordPromptForm;
    property PasswordPrompt:TPasswordPromptForm read GetPasswordPrompt;
  private
    FReleaseCheck: TReleaseCheck;
    FCodecSelection:TSessionCodecSelection;
    FResolution:TSessionScreenResolution;
    FResolutionMenu:TSessionResolutionMenu;
    FVideoQuality:TSessionVideoQuality;
    FWallpaperRequest:TSessionWallpaperRequest;
    FWallpaper:TSessionWallpaperReceiver;
    FFiles:TFileTransferForm;
    FClipboard:TSessionClipboard;
    FSettings:TLetsAssistSettingsPanel;
    FCaptureNative:TDesktopAccess;
    FSessionIndicator:TDesktopSessionIndicator;
    FSessionActivity:Pointer;
    FInputInjector:IRemoteInputInjector;
    FMacInputInjector:TDesktopInputInjector;
    FMonitorSelection:TCaptureMonitorSelection;{$IFDEF LINUX}
    FDesktopOpening,FDesktopVideoPending:Boolean;
    FDisplayTransitionUntil:QWord;
    FDisplayTransitioning:Boolean;
    FLocalClipboard,FPortalClipboard:TSessionClipboard;
    procedure PollDesktopAuthorization;
    procedure SelectClipboardBackend;
    function WallpaperCaptureRegion:TCaptureRegion;
    function EnumerateCaptureDisplays:TCaptureDisplayList;
    private
    {$ENDIF}
    FScreenSender:TScreenSender;
    FLastLocalCursorState:TRemoteCursorState;
    FLocalCursorInitialized:Boolean;
    FReceiverDisplay:Cardinal;
    FTemporaryPassword:string;
    FListeningPort:Word;
    FNextListen:QWord;
    FReceiverPermissionState:string;
{$IFDEF DARWIN}    FPermissions:TMacPermissionsPanel;{$ENDIF}
    FProxyApply: TProxyApplyState;
    FDiagnostics:TLetsAssistDiagnosticsForm;
    FTokenCheck:TDesktopTokenCheck;
    FSettingsIconHovered,FGuiUpdating:Boolean;
    FSettingsMenuHovered:Boolean;
    FSettingsMenuHoverIndex:Integer;
    FRendezvousLedPainter,FLanPeerLedPainter:TSmoothStatusLed;
{$IFDEF DARWIN}    FRendezvousHint,FLanPeerHint,FSettingsHint:TMacGraphicControlHint;{$ENDIF}
    FSessionShellStatus:string;
    FShellStatusHoldTick:QWord;
    FThemeMode:Integer;
    FNextThemeCheck:QWord;
    FThemeReady,FThemeLoading:Boolean;
    FReceiverThrottle:TAuthenticationThrottle;
    FInternetControl:TInternetController;
    FClosingRequested: Boolean;
    FRestoreAfterCleanup:Boolean;
    FLogger: TFileLogger;
    FLogArchive:TSessionDiagnostics;
    FDiagnosticControls:TDiagnosticSharingControls;
    FCrypto: TOpaqueCryptoLibrary;
    FCredential: TDesktopCredential;
    FTransport: TDesktopTransport;
    FTransportPump: TDesktopTransportPump;
    FNextInputStatistics: QWord;
    FInputEmissionTiming,FInputMoveEmissionTiming:TEventTimingAccumulator;
    FSession: TSessionController;
    FNextPing: QWord;
    FAutomaticFlow: TAutomaticSessionFlow;
    FLifecycle:TSessionLifecycle;
    FNetwork: TDesktopNetwork;
    FDiscovery: TDesktopLanDiscovery;
    FSigner: IRendezvousSigner;
    FLocalId, FLanPin: string;
    FIdentityDial: TIdentityDial;
    FDialRetry: TDesktopDialRetry;
    FDialHost: string;
    FDialPort: Word;
    FLibraryDirectory: string;
    FAssistant: Boolean;
    FVideoWindow: TDesktopVideoForm;
    FVideoPipeline: TSessionVideoReceivePipeline;
    FAsyncDecoder: TAsyncVideoDecoder;
    FDecoderRef: IVideoDecoder;
    FLatestFrame: TLatestDecodedVideoFrame;
    FFrameSink: IDecodedVideoFrameSink;
    FVideoReceiverControl:TSessionVideoReceiverControl;

    FNextPresentationLog,FPresentationCalls,FPresentationTime,FPresentationMax:QWord;

    FNextProcessSample:QWord;
    FProcessSnapshot:TProcessResourceSnapshot;
    FProcessSnapshotValid:Boolean;
    FProcessResources:TProcessResourceStatistics;
    procedure WallpaperClicked(Sender:TObject);
    procedure ShowReleaseNotice(const Version: string);
    procedure WallpaperMessageReceived(const Message:UTF8String);
    procedure SyncCodecSelection;
    procedure CodecClicked(Sender:TObject);
    procedure CodecMessageReceived(const Message:UTF8String);
    function CreateSessionEncoder(Profile:TVideoCodecProfile):IVideoEncoder;
    procedure ApplyCodecSelection(Profile:TVideoCodecProfile;Revision:Cardinal);
    function QueryCodecSelection(out Revision:Cardinal;out ErrorText:string):Boolean;
    procedure CodecSelectionChanged(Profile:TVideoCodecProfile);
    function CreateResolutionCapture:IScreenCapture;
    procedure ApplyScreenResolution(NativeId:Cardinal);
    procedure ScreenResolutionMessageReceived(const Message:UTF8String);
    procedure VideoQualityClicked(Sender:TObject);
    procedure VideoQualityMessageReceived(const Message:UTF8String);
    procedure ApplyVideoProfile(Profile:TVideoQualityProfile);
    procedure FilesClicked(Sender:TObject);
    procedure FileMessageReceived(const Packet:UTF8String);
    procedure FilePriority(Foreground:Boolean);
    procedure FileActivity(const Detail:UTF8String);
    function SendFilePacket(const Packet:UTF8String):Boolean;
    procedure CopyBothClicked(Sender:TObject);
    procedure ResumePublicReceiver;
    procedure SuspendPublicReceiver;
    procedure ResumeListening;
    procedure UpdateSessionIndicator{$IFDEF LINUX}(DuringTransition:Boolean=False){$ENDIF};
    procedure ToggleControlFromBanner(Sender:TObject);
    procedure StartScreenSender;
    procedure ApplyCaptureDisplay(const Display:TCaptureDisplayInfo);
    function CaptureIsActive:Boolean;
    procedure SendLocalCursorState;
    procedure UpdateConnectionLeds;
    procedure HoldShellStatus(const AText:string);
    procedure ClosePasswordPrompt;
    procedure PollPasswordPrompt;
    function PasswordRequested:Boolean;
    procedure AuthenticatePassword(const Value:string);
    procedure SyncThemeControls;
    procedure PollInternet;
    procedure CancelPassword;
    function ConnectionAvailability:TConnectionAvailability;
    function ConnectionAction(AAction:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
    procedure InternetStatus(const AText:string;Hold:Boolean);
    procedure InternetConnect(const Host:string;Port:Word;Overlay:Boolean);
    procedure InternetEnded(Dialed:Boolean);
    procedure RetryTarget(const Target:string);
    procedure BeginPublicIdDial(const Target:string);
    procedure PollIdentity;
    procedure SendRemoteInput(const Event: TRemoteInputEvent);
    procedure LogInputEmissionTiming;
    procedure UpdateVideoControl;
    procedure StartVideo;
    procedure StopDesktopForDiagnostics;
    procedure StopVideo;
    procedure ResetProcessResources;
    procedure PollProcessResources;
    procedure PollVideo;
    procedure UpdateSessionControls;
    {$IFDEF LETSASSIST_TEST_ACCESS}
  public
    property SessionController:TSessionController read FSession;
    property RemoteWindow:TDesktopVideoForm read FVideoWindow;
    property DesktopAccess:TDesktopAccess read FCaptureNative;

  private
    {$ENDIF}
    procedure MinimizeReceiverWindow(Data:PtrInt);
    procedure SessionError(const Detail: string);
    procedure RememberRemoteTarget(const Target:string);
    procedure ApplyAppearance;
    procedure RefreshAppearance;
    procedure RecordEvent(const MessageText: string);
    function SessionResources:TSessionResources;
    procedure LifecycleAction(AAction:TSessionLifecycleAction;const T:TSessionTransition);
  end;
const DesktopApplicationName={$IFDEF DARWIN}'LetsAssist Mac'{$ELSE}'LetsAssist Linux'{$ENDIF};
var LetsAssistMainForm: TLetsAssistMainForm;
{$IFDEF LETSASSIST_TEST_ACCESS}
var DesktopPublicReceiverTestDisabled,DesktopInputTestDisabled:Boolean;
{$IFDEF LINUX}var DesktopClipboardTestDisabled,DesktopDisplayTransitionTestPoll,DesktopEmbeddedCursorTest:Boolean;
DesktopDisplayTransitionTestPollCount:Integer;{$ENDIF}
{$ENDIF}
implementation
uses LCLIntf, Dialogs, Math, LetsAssistProxy, LetsAssistProxySettings, LetsAssistNativeProxy, LetsAssistEndpoint, LetsAssistRecentTargets, LetsAssistTheme, {$IFDEF DARWIN}MacConnectButtonStyle,MacControlMetrics,MacAppearance,MacDeviceIdentity,{$ENDIF} LetsAssistHeartbeat, LetsAssistListeningPort, LetsAssistFFmpegH264Encoder{$IFDEF DARWIN},LetsAssistNativeNetBirdSettings{$ENDIF};

constructor TLetsAssistMainForm.Create(AOwner:TComponent);
begin
  inherited Create(AOwner);
  { The original resource includes a Windows screen-sharing preference.
    Keep it in the shared LFM, but do not offer it in the Mac application. }
  GrayscaleFontsCheck.Visible:=False;
  GrayscaleFontsLabel.Visible:=False;
  GrayscaleFontsNote.Visible:=False;
  SectionAdministrator.Visible:=False;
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
{$IFDEF DARWIN}  if Assigned(FRendezvousHint) then FRendezvousHint.Refresh;{$ENDIF}
{$IFDEF DARWIN}  if Assigned(FLanPeerHint) then FLanPeerHint.Refresh;{$ENDIF}
{$IFDEF DARWIN}  ApplyMacTextFocusStyle(Self);{$ENDIF}
  if RemoteCombo.CanFocus then RemoteCombo.SetFocus;
end;
procedure TLetsAssistMainForm.OpenLogClicked(Sender:TObject);
begin FDiagnostics.Show;{$IFDEF DARWIN}ApplyMacTextFocusStyle(FDiagnostics);{$ENDIF}FDiagnostics.BringToFront;end;
function TLetsAssistMainForm.NetworkSettingsActivity:TNetworkSettingsActivity;
begin
  Result:=Default(TNetworkSettingsActivity);
  Result.ProxyApplying:=FProxyApply.Pending;
  Result.PendingOperations:=FClosingRequested or (FileJobsPending<>0) or not Assigned(FSession) or
    Assigned(FInternetControl.Assistant) or Assigned(FTokenCheck) or
    (FInternetControl.PendingTarget<>'') or (Assigned(FInternetControl.Receiver) and FInternetControl.Receiver.Busy);
  Result.SessionActive:=Assigned(FSession) and
    not (FSession.State in [ssIdle,ssListening,ssFailed]);
  Result.AdmissionPending:=(Assigned(FIdentityDial) and FIdentityDial.Pending) or
    (Assigned(FDialRetry) and FDialRetry.Pending) or Assigned(PasswordPrompt);
  Result.SessionCleanup:=Assigned(FLogger) and FLogger.SessionActive;
  Result.DiagnosticTransfers:=Assigned(FLogArchive) and FLogArchive.Active;
end;
procedure TLetsAssistMainForm.RelaysSaving(Sender:TObject);
begin
  CheckNetworkSettingsChange(NetworkSettingsActivity,True);
  SuspendPublicReceiver;
end;
procedure TLetsAssistMainForm.ProxySaving(Sender:TObject);
begin CheckNetworkSettingsChange(NetworkSettingsActivity);SuspendPublicReceiver;end;
procedure TLetsAssistMainForm.ProxySaved(Sender:TObject);
begin FProxyApply.Request;UpdateSessionControls;end;
procedure TLetsAssistMainForm.ApplyPendingProxy;
begin
  if not FProxyApply.Pending or FClosingRequested or (FileJobsPending<>0) or Assigned(FInternetControl.Assistant) or
    Assigned(FTokenCheck) or Assigned(FInternetControl.Receiver) then Exit;
  if Assigned(FSession) and not (FSession.State in [ssIdle,ssListening,ssFailed]) then Exit;
  FProxyApply.BeginApply;
  try
    InitializeProxySettings(LetsAssistDataDirectory+'proxy-v1.txt');
    ConfigureNativeProxy;
    if Assigned(FSession) and (FSession.State=ssListening) then
      FSession.StopListening;
    FProxyApply.Succeeded;
    ProxyStatus.Caption:=StrProxyApplied;
    RecordEvent('Proxy settings applied without restarting the application');
  except on E:Exception do begin
    FProxyApply.Failed;
    ProxyStatus.Caption:=Format(StrProxyApplyFailed,[E.Message]);
    RecordEvent(ProxyStatus.Caption);
  end;end;
  UpdateConnectionLeds;
end;
procedure TLetsAssistMainForm.VerifyTokenRequested(Sender:TObject);
var V:TNetBirdSettings;C:TDesktopNetBirdConfig;
begin
  if FProxyApply.Blocked then begin FSettings.ReportStatus(StrApplyProxyFirst);Exit;end;
  if Assigned(FTokenCheck) then Exit;
  V:=FSettings.CurrentSettings;C:=Default(TDesktopNetBirdConfig);
  C.Kind:=nckToken;C.Secret:=V.PersonalAccessToken;C.ManagementURL:=V.ManagementUrl;
  try
    if C.Secret='' then begin FSettings.ReportStatus(StrEnterTokenFirst);Exit;end;
    FTokenCheck:=TDesktopTokenCheck.Create(FLibraryDirectory+'libletsassist_http'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},C);
    FSettings.ReportStatus(StrCheckInProgress);
  finally ClearNativeSecret(C.Secret);ClearNativeSecret(V.PersonalAccessToken);ClearNativeSecret(V.SetupKey);end;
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
  {$IFDEF LINUX}
  RemoteField.BevelOuter:=bvNone;IdField.BevelOuter:=bvNone;LocalPasswordField.BevelOuter:=bvNone;
  LocalIdEdit.BorderSpacing.Left:=0;LocalIdEdit.BorderSpacing.Right:=0;
  LocalPasswordEdit.BorderSpacing.Left:=0;LocalPasswordEdit.BorderSpacing.Right:=0;
  LocalIdEdit.AutoSize:=False;LocalPasswordEdit.AutoSize:=False;
  LocalIdEdit.Align:=alClient;LocalPasswordEdit.Align:=alClient;
  {$ENDIF}
  { The outer LFM field keeps its 40-point footprint. Center the native
    single-line editor inside it so display and live editing share geometry. }
  RemoteCombo.Align:=alNone;
  RemoteCombo.Anchors:=[akLeft,akTop,akRight];
  RemoteCombo.Constraints.SetInterfaceConstraints(0,LocalIdEdit.Height,0,LocalIdEdit.Height);
  RemoteCombo.SetBounds(0,(RemoteField.ClientHeight-LocalIdEdit.Height) div 2,
    RemoteField.ClientWidth,LocalIdEdit.Height);
{$IFDEF DARWIN}  ApplyMacEntryMetrics(RemoteCombo,RemoteField);{$ENDIF}
{$IFDEF LINUX}
  RemoteCombo.Constraints.SetInterfaceConstraints(0,RemoteField.ClientHeight,0,RemoteField.ClientHeight);
  RemoteCombo.SetBounds(0,0,RemoteField.ClientWidth,RemoteField.ClientHeight);
  RemoteCombo.Font.Assign(LocalIdEdit.Font);
  CenterLinuxCombo(RemoteCombo);
{$ENDIF}
{$IFDEF DARWIN}  StyleMacConnectButton(ConnectButton);{$ENDIF}
{$IFDEF DARWIN}  ShowPermissionsButton.HandleNeeded;StyleMacConnectButton(ShowPermissionsButton);{$ENDIF}
{$IFDEF DARWIN}  StyleMacSettingsButtons(SettingsPanel);{$ENDIF}
  CenterEdit(CredentialEdit,CredentialField);CenterEdit(ManagementEdit,ManagementField);
  CenterEdit(ListeningPortEdit,ListeningPortField);
{$IFDEF DARWIN}  ClearMacEditBackground(CredentialEdit);ClearMacEditBackground(ManagementEdit);{$ENDIF}
{$IFDEF DARWIN}  ClearMacEditBackground(ListeningPortEdit);{$ENDIF}
{$IFDEF DARWIN}  ClearMacEditBackground(ProxyHost);ClearMacEditBackground(ProxyPort);{$ENDIF}
{$IFDEF DARWIN}  ClearMacEditBackground(ProxyUser);ClearMacEditBackground(ProxyPassword);{$ENDIF}
  IdField.Color:=RemoteField.Color;LocalPasswordField.Color:=RemoteField.Color;
  LocalIdEdit.Color:=RemoteField.Color;LocalPasswordEdit.Color:=RemoteField.Color;
  LocalIdEdit.Top:=(IdField.ClientHeight-LocalIdEdit.Height) div 2;
  LocalPasswordEdit.Top:=(LocalPasswordField.ClientHeight-LocalPasswordEdit.Height) div 2;
{$IFDEF DARWIN}  ClearMacEditBackground(LocalIdEdit);ClearMacEditBackground(LocalPasswordEdit);{$ENDIF}
{$IFDEF DARWIN}  if Assigned(FSettingsHint) then FSettingsHint.Refresh;{$ENDIF}
  {$IFDEF LINUX}StyleLinuxButtons(Self);{$ENDIF}
  finally FGuiUpdating:=False;end;
end;
{$IFDEF LINUX}
procedure TLetsAssistMainForm.RemoteIdDropDown(Sender:TObject);
begin CenterLinuxCombo(RemoteCombo);end;
{$ENDIF}
procedure TLetsAssistMainForm.ShowPermissions(Sender:TObject);
begin
  {$IFDEF DARWIN}HomePanel.Visible:=False;FSettings.ShowPage(spPermissions);{$ENDIF}
{$IFDEF DARWIN}  if Assigned(FPermissions) then FPermissions.Refresh;{$ENDIF}
{$IFDEF DARWIN}  ApplyMacTextFocusStyle(Self);{$ENDIF}
end;
procedure TLetsAssistMainForm.SettingsButtonClick(Sender:TObject);
begin
  if FSettings.Visible then begin
    FSettings.Visible:=False;HomePanel.Visible:=True;HomePanel.BringToFront;
  end else begin
    HomePanel.Visible:=False;FSettings.ShowPage(spGeneral);
{$IFDEF DARWIN}    ApplyMacTextFocusStyle(Self);{$ENDIF}
  end;
end;
function TLetsAssistMainForm.GetPasswordPrompt:TPasswordPromptForm;
begin Result:=nil;if Assigned(PasswordEntry) then Result:=PasswordEntry.Prompt;end;
procedure TLetsAssistMainForm.ShowPasswordEntry;
begin
  if FClosingRequested then Exit;
  if Assigned(FSettings) then FSettings.Visible:=False else SettingsPanel.Visible:=False;
  HomePanel.Visible:=True;SettingsButton.Hint:=StrSettingsButton;
  ConnectButton.Default:=False;PasswordEntry.Request;
end;
procedure TLetsAssistMainForm.PasswordPromptClosed(Sender:TObject;var ACloseAction:TCloseAction);
begin ACloseAction:=caHide;PasswordEntry.Close;end;
procedure TLetsAssistMainForm.ClosePasswordPrompt;
begin if Assigned(PasswordEntry) then PasswordEntry.Close;end;
function TLetsAssistMainForm.PasswordRequested:Boolean;
begin
  Result:=not FClosingRequested and FAssistant and Assigned(FSession) and
    FSession.AwaitingTemporaryPassword;
  if Assigned(FInternetControl) and Assigned(FInternetControl.Assistant) and not FInternetControl.Dialed then
    Result:=not FClosingRequested and FInternetControl.PasswordRequested;
end;
procedure TLetsAssistMainForm.PollPasswordPrompt;
begin if Assigned(PasswordEntry) then PasswordEntry.Poll;end;
procedure TLetsAssistMainForm.CancelPassword;
begin StopButtonClick(Self);end;
procedure TLetsAssistMainForm.ApplyAppearance;
begin
  {$IFDEF DARWIN}SetMacApplicationAppearance(FThemeMode);{$ENDIF}
  SetApplicationTheme(FThemeMode);
  RefreshAppearance;
end;
procedure TLetsAssistMainForm.RefreshAppearance;
begin
  ApplyTheme(Self);
  if Assigned(FDiagnostics) then ApplyTheme(FDiagnostics);
  if Assigned(FFiles) then begin ApplyTheme(FFiles);{$IFDEF DARWIN}StyleMacSettingsButtons(FFiles);{$ELSE}StyleLinuxButtons(FFiles);{$ENDIF}end;
  {$IFDEF DARWIN}
  if Assigned(PasswordPrompt) then begin
    ApplyTheme(PasswordPrompt);
    if PasswordPrompt.HandleAllocated then ApplyMacTextFocusStyle(PasswordPrompt);
  end;
  if Assigned(FVideoWindow) then ApplyTheme(FVideoWindow);
  {$ENDIF}
  GuiResized(nil);
{$IFDEF DARWIN}  if HandleAllocated then ApplyMacTextFocusStyle(Self);{$ENDIF}
end;
procedure TLetsAssistMainForm.FormCreate(Sender: TObject);
var Values: TStringList; LibraryDirectory,HevcProbeDetail: string; HevcEncoding,H264Encoding:Boolean;EncodeProfiles:TVideoCodecProfiles;SoftwareCodecs:Cardinal;
begin
  {$IFDEF LINUX}InitializeLinuxApplicationIcon;{$ENDIF}
  FInternetControl:=TInternetController.Create;
  FInternetControl.OnLog:=@RecordEvent;FInternetControl.OnStatus:=@InternetStatus;
  FInternetControl.OnPassword:=@ShowPasswordEntry;FInternetControl.OnConnect:=@InternetConnect;
  FInternetControl.OnEnded:=@InternetEnded;FInternetControl.OnRetryTarget:=@RetryTarget;
  PasswordEntry:=TPasswordEntry.Create(Self,False,@PasswordRequested,@AuthenticatePassword,@CancelPassword,@HoldShellStatus);
  Caption := 'LetsAssist ' + LETSASSIST_VERSION;
  EnableUnifiedSettings(LetsAssistDataDirectory);
  FDiagnostics:=TLetsAssistDiagnosticsForm.Create(Self);
  FRendezvousLedPainter:=TSmoothStatusLed.CreateBound(Self,RendezvousLed);
  FLanPeerLedPainter:=TSmoothStatusLed.CreateBound(Self,LanPeerLed);
{$IFDEF DARWIN}  FRendezvousHint:=TMacGraphicControlHint.CreateBound(Self,RendezvousLed);{$ENDIF}
{$IFDEF DARWIN}  FLanPeerHint:=TMacGraphicControlHint.CreateBound(Self,LanPeerLed);{$ENDIF}
{$IFDEF DARWIN}  FSettingsHint:=TMacGraphicControlHint.CreateBound(Self,SettingsButton);{$ENDIF}
  UpdateConnectionLeds;
  FSettings:=TLetsAssistSettingsPanel.CreateBound(Self,SettingsPanel);
  FSettings.OnShowDiagnostics:=@OpenLogClicked;
  FSettings.OnVerifyToken:=@VerifyTokenRequested;
  FSettings.OnRelaysSaving:=@RelaysSaving;
  FSettings.OnProxySaving:=@ProxySaving;FSettings.OnProxySaved:=@ProxySaved;
  {$IFDEF LINUX}RemoteCombo.OnDropDown:=@RemoteIdDropDown;{$ENDIF}
  SettingsButton.OnClick:=@SettingsButtonClick;
  ConnectButton.OnClick:=@ConnectButtonClick;
  ThemeLight.OnChange:=@ThemeChanged;ThemeDark.OnChange:=@ThemeChanged;ThemeSystem.OnChange:=@ThemeChanged;
  ThemeLightLabel.OnClick:=@ThemeLabelClick;ThemeDarkLabel.OnClick:=@ThemeLabelClick;ThemeSystemLabel.OnClick:=@ThemeLabelClick;
  OnCloseQuery:=@FormCloseQuery;
  ElevationBanner.Visible:=False;HeaderArea.Height:=HeaderPanel.Height;
  { These adapters are not implemented on macOS yet. Keep the original UI. }
  ComboMonitor.Enabled:=False;
  {$IFDEF LINUX}
  { The original selector is populated through the shared monitor adapter. }
  PermissionsTab.Visible:=False;ReceivePermissionsPanel.Visible:=False;ShowPermissionsButton.Visible:=False;
  {$ENDIF}
  CopyDetailsLabel.OnClick:=@CopyBothClicked;CopyDetailsLabel.Enabled:=False;
  { This original setting controls Windows font smoothing, not the Mac viewer. }
  GrayscaleFontsCheck.Enabled:=False;GrayscaleFontsLabel.Enabled:=False;
  SendDiagnosticLogsCheck.Enabled:=True;SendDiagnosticLogsLabel.Enabled:=True;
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
    {$IFDEF DARWIN}LibraryDirectory := ExpandFileName(ExtractFilePath(ParamStr(0)) + '../Frameworks/');{$ELSE}
    LibraryDirectory:=IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));{$ENDIF}
    FLibraryDirectory := LibraryDirectory;
    FProxyApply.Request;ApplyPendingProxy;
    FCrypto := TOpaqueCryptoLibrary.Create(LibraryDirectory + 'libletsassist_crypto'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF});
    FNetwork:=TDesktopNetwork.Create(LibraryDirectory+'libletsassist_network'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF});
    FSigner:=FNetwork.DeviceSigner(FCrypto,LetsAssistDataDirectory+'device-identity');
    FLocalId:=PublicIdentity(FCrypto,FSigner.DeviceKey);
    LocalIdEdit.Text:={$IFDEF DARWIN}DisplayMacIdentity(FLocalId){$ELSE}FLocalId{$ENDIF};
    FCredential := {$IFDEF DARWIN}EnsureMacDeviceIdentity{$ELSE}EnsureLinuxDeviceIdentity{$ENDIF}(LetsAssistDataDirectory, FCrypto);
    FTransport := TDesktopTransport.Create(FLogger,
      LibraryDirectory + 'libmsquic'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF}, FCredential);

    FTransportPump := TDesktopTransportPump.Create(FTransport, @SessionError);

    FCaptureNative:=TDesktopAccess.Create(LibraryDirectory+'libletsassist_capture'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF});
    {$IFDEF DARWIN}FSessionIndicator:=TDesktopSessionIndicator.Create(FCaptureNative);{$ENDIF}
    {$IFDEF DARWIN}FSessionIndicator.OnControlToggleRequested:=@ToggleControlFromBanner;{$ENDIF}
    {$IFDEF DARWIN}
    FMonitorSelection:=TCaptureMonitorSelection.Create(ComboMonitor,@FCaptureNative.CaptureDisplays,
      @ApplyCaptureDisplay,@CaptureIsActive,@FLogger.Log,LetsAssistDataDirectory+'display-v1.txt');
    FMonitorSelection.PopulateMonitorList;FMonitorSelection.SelectRememberedDisplay;
    FMonitorSelection.ConfigureSelectedMonitor;
    ComboMonitor.OnChange:=@FMonitorSelection.SelectionChanged;
    FMacInputInjector:=TDesktopInputInjector.Create(FCaptureNative,FReceiverDisplay);
    {$ELSE}
    FSessionIndicator:=TDesktopSessionIndicator.Create(FCaptureNative,LibraryDirectory+'configure-linux-banner-rule.py',Self);
    FSessionIndicator.OnControlToggleRequested:=@ToggleControlFromBanner;
    FMacInputInjector:=TDesktopInputInjector.Create(FCaptureNative);
    FMonitorSelection:=TCaptureMonitorSelection.Create(ComboMonitor,@EnumerateCaptureDisplays,
      @ApplyCaptureDisplay,@CaptureIsActive,@FLogger.Log,LetsAssistDataDirectory+'display-v1.txt');
    FMonitorSelection.PopulateMonitorList;FMonitorSelection.SelectRememberedDisplay;
    FMonitorSelection.ConfigureSelectedMonitor;ComboMonitor.OnChange:=@FMonitorSelection.SelectionChanged;
    {$ENDIF}
    FInputInjector:=FMacInputInjector;
    H264Encoding:=TDesktopVideoDecoder.HardwareH264Encoding(LibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},HevcProbeDetail);
    FLogger.Log(llInfo,{$IFDEF DARWIN}'VideoToolbox hardware H.264 encoding: '{$ELSE}'VAAPI hardware H.264 encoding: '{$ENDIF}+BoolToStr(H264Encoding,True));
    if not H264Encoding then FLogger.Log(llInfo,'H.264 capture probe: '+HevcProbeDetail);
    SoftwareCodecs:=TDesktopVideoDecoder.SoftwareEncoding(LibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF});
    FLogger.Log(llInfo,'FFmpeg H.264/x264 software encoder: '+BoolToStr((SoftwareCodecs and 1)<>0,True));
    HevcEncoding:=TDesktopVideoDecoder.HardwareHevcEncoding(LibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},HevcProbeDetail);
    FLogger.Log(llInfo,{$IFDEF DARWIN}'VideoToolbox hardware HEVC encoding: '{$ELSE}'VAAPI hardware HEVC encoding: '{$ENDIF}+BoolToStr(HevcEncoding,True));
    if not HevcEncoding then FLogger.Log(llInfo,'HEVC capture probe: '+HevcProbeDetail+'; negotiating H.264');
    FSession := TSessionController.Create(FTransport, FLogger, DesktopApplicationName,
      FCrypto, FTransport, FInputInjector, FTransport,
      HevcEncoding, True, FTransport,
      LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_PROXY_ENABLED or LETSASSIST_CAPABILITY_SCREEN_VIEW or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
      LETSASSIST_CAPABILITY_SCREEN_CAPTURE or LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or
      {$IF DEFINED(LINUX) AND DEFINED(LETSASSIST_TEST_ACCESS)}
      (LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND * Ord(not DesktopEmbeddedCursorTest)) or
      {$ELSE}LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND or{$ENDIF} LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE or
      LETSASSIST_CAPABILITY_CURSOR_IMAGES or
      {$IF DEFINED(LINUX) AND DEFINED(LETSASSIST_TEST_ACCESS)}
      (LETSASSIST_CAPABILITY_CLIPBOARD_TEXT * Ord(not DesktopClipboardTestDisabled)) or
      {$ELSE}LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or{$ENDIF} LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED or
      LETSASSIST_CAPABILITY_SCREEN_RESOLUTION or LETSASSIST_CAPABILITY_VIDEO_QUALITY or
      LETSASSIST_CAPABILITY_DESKTOP_WALLPAPER or
      LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION or
      LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION or
      CodecProfileCapabilities([vcpH264Hardware,vcpH264Software,vcpHevcHardware,vcpHevcSoftware]));
    EncodeProfiles:=[];
    if H264Encoding then Include(EncodeProfiles,vcpH264Hardware);
    if HevcEncoding then Include(EncodeProfiles,vcpHevcHardware);
    if (SoftwareCodecs and 1)<>0 then Include(EncodeProfiles,vcpH264Software);
    FSession.ConfigureCodecSelection(EncodeProfiles,
      [vcpH264Hardware,vcpH264Software,vcpHevcHardware,vcpHevcSoftware],{$IF DEFINED(DARWIN) AND DEFINED(CPUX86_64)}True{$ELSE}False{$ENDIF});
    FCodecSelection:=TSessionCodecSelection.Create(@FSession.SendVideoCodecMessage,
      @ApplyCodecSelection,@QueryCodecSelection,@CodecSelectionChanged,@FLogger.Log);
    FSession.OnVideoCodecMessage:=@CodecMessageReceived;
    {$IFDEF DARWIN}
    try FWallpaper:=TSessionWallpaperReceiver.Create(TMacDesktopWallpaper.Create(FCaptureNative),@FLogger.Log);
    except on E:Exception do FLogger.Log(llWarning,'Wallpaper recovery unavailable: '+E.Message);end;
    {$ELSE}
    try FWallpaper:=TSessionWallpaperReceiver.Create(TLinuxDesktopWallpaper.Create(LetsAssistDataDirectory,@WallpaperCaptureRegion),@FLogger.Log);
    except on E:Exception do FLogger.Log(llWarning,'Wallpaper recovery unavailable: '+E.Message);end;
    {$ENDIF}
    FSession.WallpaperReceiveSupported:=Assigned(FWallpaper);
    FWallpaperRequest:=TSessionWallpaperRequest.Create(@FSession.SendWallpaperMessage,@FLogger.Log);
    FSession.OnWallpaperMessage:=@WallpaperMessageReceived;
    FVideoQuality:=TSessionVideoQuality.Create(@FSession.SendVideoQualityMessage,@ApplyVideoProfile,@FLogger.Log);
    FSession.OnVideoQualityMessage:=@VideoQualityMessageReceived;
    FResolution:=TSessionScreenResolution.Create(@FSession.SendScreenResolutionMessage,@ApplyScreenResolution,@FLogger.Log);
    FSession.OnScreenResolutionMessage:=@ScreenResolutionMessageReceived;
    FSession.ScreenResolutionReceiveSupported:={$IFDEF DARWIN}True{$ELSE}LinuxDisplayModesAvailable{$ENDIF};
    {$IFDEF DARWIN}
    FClipboard:=TSessionClipboard.Create(TMacTextClipboard.Create,@FSession.SendClipboardText,FLogger);
    {$ELSE}
    FClipboard:=TSessionClipboard.Create(TLinuxTextClipboard.Create(FCaptureNative),@FSession.SendClipboardText,FLogger);
    FPortalClipboard:=FClipboard;
    FLocalClipboard:=TSessionClipboard.Create(TLinuxTextClipboard.Create,@FSession.SendClipboardText,FLogger);
    {$ENDIF}
    FFiles:=TFileTransferForm.Create(Self);
    FFiles.OnSendPacket:=@SendFilePacket;
    FFiles.OnActivity:=@FileActivity; FFiles.OnPriority:=@FilePriority;
    FSession.OnFileMessage:=@FileMessageReceived;
    FDiscovery:=TDesktopLanDiscovery.Create(FNetwork,FCrypto,FSigner,FCredential.Sha256Fingerprint);
    FAutomaticFlow:=TAutomaticSessionFlow.Create(FLogger);
    FLifecycle:=TSessionLifecycle.Create(@LifecycleAction,@RecordEvent,@SessionError);
    FReceiverThrottle:=TAuthenticationThrottle.Create;
    FDialRetry:=TDesktopDialRetry.Create;
    FLogArchive:=TSessionDiagnostics.Create(FSession,FLogger,
      LetsAssistDataDirectory+'LogArchive',LetsAssistLogDirectory,@StopDesktopForDiagnostics);
    FLogArchive.SweepOldLogs(LetsAssistDataDirectory);
    FDiagnosticControls:=TDiagnosticSharingControls.Create(SendDiagnosticLogsCheck,
      SendDiagnosticLogsLabel,FSession,LetsAssistDataDirectory+'diagnostics-v1.txt');
    FSession.SetObserver(Self);
    TimerUi.Enabled := True;
    UpdateCheckTimer.Enabled := True;
    RecordEvent('Application opened. LAN screen viewing and receiving are available.');
    {$IFDEF DARWIN}
    FPermissions:=TMacPermissionsPanel.CreateBound(Self,@FCaptureNative.PermissionsSnapshot,
      @FCaptureNative.OpenPermissionSettings,@ShowPermissions);
    {$ENDIF}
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
  UpdateCheckTimer.Enabled := False;
  FreeAndNil(FReleaseCheck);
  FreeAndNil(FTransportPump);
{$IFDEF DARWIN}  FreeAndNil(FPermissions);{$ENDIF}
{$IFDEF DARWIN}  FreeAndNil(FRendezvousHint);FreeAndNil(FLanPeerHint);FreeAndNil(FSettingsHint);{$ENDIF}
  Application.RemoveAsyncCalls(Self);
  ClosePasswordPrompt;
  FreeAndNil(FTokenCheck);
  if Assigned(FSession) then FSession.OnFileMessage:=nil;
  FreeAndNil(FFiles);
  {$IFDEF DARWIN}FreeAndNil(FClipboard);{$ELSE}
  FClipboard:=nil;FreeAndNil(FPortalClipboard);FreeAndNil(FLocalClipboard);{$ENDIF}
  if Assigned(FSession) then FSession.OnWallpaperMessage:=nil;
  FreeAndNil(FWallpaperRequest);
  FreeAndNil(FWallpaper);
  if Assigned(FSession) then FSession.OnVideoCodecMessage:=nil;
  FreeAndNil(FCodecSelection);
  FreeAndNil(FVideoQuality);
  ComboMonitor.OnChange:=nil;FreeAndNil(FMonitorSelection);
  FreeAndNil(FSettings);
  FreeAndNil(FInternetControl);FreeAndNil(FReceiverThrottle);
  FreeAndNil(PasswordEntry);
  FreeAndNil(FScreenSender);
  FreeAndNil(FSessionIndicator);
{$IFDEF DARWIN}  EndMacSessionActivity(FCaptureNative,FSessionActivity);{$ENDIF}
  StopVideo;
  if Assigned(FSession) then FSession.OnScreenResolutionMessage:=nil;
  FreeAndNil(FResolution);
  FResolutionMenu:=nil;
  FreeAndNil(FVideoWindow);
  if Assigned(FSession) then FSession.SetObserver(nil);
  FreeAndNil(FDialRetry);
  FreeAndNil(FAutomaticFlow);
  FreeAndNil(FLifecycle);
  FreeAndNil(FDiagnosticControls);
  FreeAndNil(FLogArchive);
  FreeAndNil(FSession);
  FInputInjector:=nil;FMacInputInjector:=nil;FreeAndNil(FCaptureNative);
  ClearNativeSecret(FTemporaryPassword);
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
  Idle:=ConnectionAvailable(ConnectionAvailability);

  CopyDetailsLabel.Enabled:=(FLocalId<>'') and (FTemporaryPassword<>'') and
    Assigned(FClipboard);
  ConnectButton.Enabled := Idle and Assigned(FSession) and not FProxyApply.Blocked;
  RemoteCombo.Enabled := Idle;
  if Assigned(FMonitorSelection) then FMonitorSelection.UpdateEnabled(Idle);
  ConnectButton.Visible:=True;
  ConnectButton.Default:=Idle and not Assigned(PasswordPrompt);
  if Assigned(PasswordPrompt) and not PasswordRequested then ClosePasswordPrompt;
  SendDiagnosticLogsCheck.Enabled:=Idle;SendDiagnosticLogsLabel.Enabled:=Idle;
  NetworkTab.Enabled:=Idle;NetworkFooter.Enabled:=Idle;
end;
procedure TLetsAssistMainForm.SessionError(const Detail: string);
begin
  if Assigned(FIdentityDial) then FIdentityDial.Cancel;
  FLanPin:='';
  FInternetControl.Cancel;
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
function TLetsAssistMainForm.ConnectionAvailability:TConnectionAvailability;
begin
  Result:=Default(TConnectionAvailability);Result.HasSession:=Assigned(FSession);
  if Result.HasSession then Result.State:=FSession.State;
  Result.Closing:=FClosingRequested;
  Result.ProxyBlocked:=FProxyApply.Blocked;
  Result.LookupPending:=Assigned(FIdentityDial) and FIdentityDial.Pending;
  Result.OperationPending:=Assigned(FInternetControl.Assistant) or FInternetControl.ReceiverBusy or
    (FInternetControl.PendingTarget<>'') or (Assigned(FDialRetry) and FDialRetry.Pending);
end;
function TLetsAssistMainForm.ConnectionAction(AAction:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
var Lookup:TIdentityDialResult;
begin
  Result:=True;
  case AAction of
    csaSuspendReceiver:Result:=FInternetControl.SuspendReceiver(Plan.Target);
    csaPrepare:begin
      FDialRetry.Cancel;FAutomaticFlow.Reset;FAssistant:=True;FLanPin:='';ClosePasswordPrompt;
      FShellStatusHoldTick:=0;
    end;
    csaRemember:RememberRemoteTarget(Plan.Target);
    csaAddress:FSession.Connect(Plan.Endpoint.Host,Plan.Endpoint.Port);
    csaIdentity:begin
      if ProxyConfigured then Lookup:=FIdentityDial.Start(DigitsOnly(Plan.Target),nil)
      else Lookup:=FIdentityDial.Start(DigitsOnly(Plan.Target),FDiscovery);
      if Lookup=idrPublic then BeginPublicIdDial(DigitsOnly(Plan.Target))
      else StatusLabel.Caption:=Format(StrLookingForLanComputer,[Plan.Target]);
    end;
  end;
end;
procedure TLetsAssistMainForm.ConnectButtonClick(Sender:TObject);
var Plan:TConnectionPlan;Problem:string;
begin
  if not PrepareConnection(RemoteCombo.Text,FLocalId,ConnectionAvailability,Plan,Problem) then begin
    HoldShellStatus(Problem);Exit;
  end;
  try StartConnection(Plan,@ConnectionAction);
  except
    on E:EConnectionStartRejected do HoldShellStatus(E.Message);
    on E:Exception do SessionError(E.Message);
  end;
  UpdateSessionControls;
end;
procedure TLetsAssistMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  FClosingRequested:=True;
  if Assigned(FLogArchive) and FLogArchive.BeginClose then begin CanClose:=False;Exit;end;
  if Assigned(FSession) and Assigned(FLogger) and FLogger.SessionActive then begin
    FSession.Disconnect('Application closing');CanClose:=False;Exit;
  end;
  UpdateSessionIndicator;
  FRestoreAfterCleanup:=False;
  ClosePasswordPrompt;
  if Assigned(FFiles) then FFiles.SetConnection(False,'','');
  CanClose:=(not Assigned(FInternetControl.Assistant) or FInternetControl.Assistant.Finished) and
    (not Assigned(FInternetControl.Receiver) or FInternetControl.Receiver.Finished) and (FileJobsPending=0);
  if not CanClose then begin FClosingRequested:=True;StopButtonClick(Self);end;
end;
procedure TLetsAssistMainForm.PollInternet;
begin FInternetControl.Poll(FSession.State,FSessionShellStatus,FClosingRequested);end;
procedure TLetsAssistMainForm.InternetStatus(const AText:string;Hold:Boolean);
begin if Hold then HoldShellStatus(AText) else StatusLabel.Caption:=AText;end;
procedure TLetsAssistMainForm.InternetConnect(const Host:string;Port:Word;Overlay:Boolean);
begin FDialRetry.Cancel;FSession.Connect(Host,Port);end;
procedure TLetsAssistMainForm.InternetEnded(Dialed:Boolean);
begin if Dialed then begin FTransport.Stop;FTransport.Pump;end;end;
procedure TLetsAssistMainForm.RetryTarget(const Target:string);
begin RemoteCombo.Text:=Target;ConnectButtonClick(Self);end;
procedure TLetsAssistMainForm.BeginPublicIdDial(const Target:string);
begin
  FInternetControl.Start(TDesktopInternetSession.Create(FCrypto,FSigner,FLibraryDirectory,Target,FLocalId,
    LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt')),Target);
  StatusLabel.Caption:=Format(StrLookingForComputer,[Target]);
end;
procedure TLetsAssistMainForm.PollIdentity;
var Endpoint:TIdentityDialEndpoint;Result:TIdentityDialResult;Allowed:Boolean;
begin
  if Assigned(FDiscovery) then begin
    if LanAdvertisementAllowed(ConnectionAvailability,ProxyConfigured,FAssistant) then
      FDiscovery.SetListeningPort(FListeningPort)
    else FDiscovery.SetListeningPort(0);
  end;
  if not Assigned(FIdentityDial) then Exit;
  Allowed:=LanLookupAllowed(ConnectionAvailability,ProxyConfigured);
  Result:=FIdentityDial.Poll(Allowed,Endpoint);
  if Result=idrPublic then begin BeginPublicIdDial(FIdentityDial.Target);Exit;end;
  if Result<>idrLan then Exit;
  FLanPin:=Endpoint.Fingerprint; FDialHost:=Endpoint.Host; FDialPort:=Endpoint.Port;
  FDialRetry.BeginAttempt;
  RecordEvent(Format('LAN ID discovery verified; connecting directly to %s:%d',
    [Endpoint.Host,Endpoint.Port]));
  FSession.Connect(Endpoint.Host,Endpoint.Port);
end;
procedure TLetsAssistMainForm.StopDesktopForDiagnostics;
begin
  if Assigned(FVideoWindow) then begin FVideoWindow.SetControlState(False);FVideoWindow.Hide;end;
  if FSession.CanSendRemoteInput or FSession.CanReceiveRemoteInput then
    FSession.RevokeControl('Session ending');
  FreeAndNil(FScreenSender);StopVideo;
  if Assigned(FWallpaper) then FWallpaper.Restore(GetTickCount64);
end;
procedure TLetsAssistMainForm.StopButtonClick(Sender: TObject);
begin
  if Sender<>nil then RecordEvent('Local stop requested by '+Sender.ClassName);
  if Assigned(FLogArchive) and FLogArchive.BeginClose then Exit;
  if Assigned(FIdentityDial) then FIdentityDial.Cancel;
  FLanPin:='';
  FInternetControl.Cancel;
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
begin
  if (FLanPin<>'') and not LanCertificateMatches(FLanPin,FTransport.AuthenticationChannelBinding) then
    raise Exception.Create('The peer certificate does not match the requested ID.');
  if Assigned(FInternetControl.Assistant) and not FInternetControl.Dialed then begin
    if not FInternetControl.SupplyPassword(Value) then
      raise Exception.Create('The Internet connection is not waiting for a password.');
  end else FSession.SupplyTemporaryPassword(Value);
end;
procedure TLetsAssistMainForm.HoldShellStatus(const AText:string);
begin StatusLabel.Caption:=AText;FShellStatusHoldTick:=GetTickCount64+8000;end;
procedure TLetsAssistMainForm.UpdateConnectionLeds;
begin
{$IFDEF DARWIN}  if Assigned(FRendezvousHint) then FRendezvousHint.Refresh;{$ENDIF}
{$IFDEF DARWIN}  if Assigned(FLanPeerHint) then FLanPeerHint.Refresh;{$ENDIF}
  UpdateConnectionLed(RendezvousLed,FRendezvousLedPainter,
    (Assigned(FInternetControl.Assistant) and FInternetControl.Assistant.RendezvousReady) or
    (Assigned(FInternetControl.Receiver) and FInternetControl.Receiver.RendezvousReady),StrRendezvousReady,StrRendezvousUnavailable);
  UpdateConnectionLed(LanPeerLed,FLanPeerLedPainter,
    not ProxyConfigured and Assigned(FDiscovery) and FDiscovery.Available,StrLanPeerReady,StrLanPeerUnavailable);
end;
procedure TLetsAssistMainForm.TimerUiTimer(Sender: TObject);
var Tick: QWord;
begin
  if not Assigned(FSession) then Exit;
  {$IFDEF LINUX}if FDisplayTransitioning then Exit;{$ENDIF}
  try
    if Assigned(FTokenCheck) and FTokenCheck.Finished then begin
      if FTokenCheck.Success then FSettings.ReportStatus(StrTokenValid)
      else FSettings.ReportStatus(Format(StrCheckReportFailed,[StrTokenCannotMint]));
      FreeAndNil(FTokenCheck);
    end;
    ApplyPendingProxy;
    FTransport.Pump;
    FSession.CheckAuthenticationTimeout(GetTickCount64);
    if Assigned(FLogArchive) then FLogArchive.Tick;
    if Assigned(FFiles) then begin
      FFiles.SetConnection(FSession.FilesNegotiated and not FLogArchive.Closing,FSession.PeerName,{$IFDEF DARWIN}DesktopApplicationName{$ELSE}'LetsAssist Linux'{$ENDIF},not FAssistant);
      if Assigned(FVideoWindow) then FVideoWindow.ButtonFiles.Enabled:=FSession.FilesNegotiated;
    end;
    FWallpaperRequest.Poll(GetTickCount64);
    if (FSession.State<>ssReady) and Assigned(FWallpaper) then FWallpaper.Restore(GetTickCount64);
    if Assigned(FVideoWindow) then FVideoWindow.HideWallpaperItem.Enabled:=
      FAssistant and FWallpaperRequest.Available(FSession.WallpaperNegotiated,FSession.CanSendRemoteInput);
    SyncCodecSelection;
    FCodecSelection.Poll(GetTickCount64);
    FVideoQuality.Poll(GetTickCount64);
    if Assigned(FResolutionMenu) then FResolutionMenu.Update(FSession.ScreenResolutionNegotiated,
      FAssistant and FSession.CanSendRemoteInput,GetTickCount64);
    if Assigned(FVideoWindow) then FVideoWindow.VideoQualityMenu.Enabled:=
      FAssistant and FSession.VideoQualityNegotiated and not FVideoQuality.Pending;
    {$IFDEF LINUX}
    SelectClipboardBackend;
    {$ENDIF}
    if Assigned(FClipboard) then FClipboard.Poll(FSession.CanExchangeClipboard{$IFDEF LINUX} and (FAssistant or (FCaptureNative.ClipboardSequence<>0)){$ENDIF},GetTickCount64);
    PollInternet;
    ResumeListening;
    PollProcessResources;
    if Assigned(FScreenSender) then begin
      FScreenSender.SetProcessResources(FProcessResources);FScreenSender.Poll;
      FCodecSelection.ReportBackend(FScreenSender.ActiveCodecProfile);
    end;
    if FDialRetry.Take(GetTickCount64) then begin
      RecordEvent('Retrying the verified peer once with a fresh connection.');
      FSession.Connect(FDialHost,FDialPort);
    end;
    PollIdentity;
    if FClosingRequested and not (Assigned(FLogArchive) and FLogArchive.Closing) then begin
      if not Assigned(FInternetControl.Assistant) and not Assigned(FInternetControl.Receiver) and (FileJobsPending=0) then Close;
      Exit;
    end;
    if FRestoreAfterCleanup and not (Assigned(FLogArchive) and FLogArchive.Closing) and
      not Assigned(FInternetControl.Assistant) and
      not (Assigned(FInternetControl.Receiver) and FInternetControl.Receiver.Busy) then begin
      {$IFDEF DARWIN}FRestoreAfterCleanup:=False;{$ENDIF}
      if not FClosingRequested and (FSession.State in [ssIdle,ssListening,ssFailed]) then begin
        {$IFDEF LINUX}FRestoreAfterCleanup:=False;{$ENDIF}
        UpdateSessionControls;
        RecordEvent(Format('Main-window restore begin: window=%d visible=%s',[Ord(WindowState),BoolToStr(Visible,True)]));
        RestoreMinimizedForm(Self,RemoteCombo{$IFDEF LINUX},True{$ENDIF});
        RecordEvent(Format('Main-window restore end: window=%d visible=%s',[Ord(WindowState),BoolToStr(Visible,True)]));
      end;
    end;
    {$IFDEF DARWIN}
    if not FLogArchive.Closing then FAutomaticFlow.Advance(FSession);
    {$ELSE}
    if not FLogArchive.Closing then begin
      FAutomaticFlow.AcceptSession(FSession);FAutomaticFlow.RequestControl(FSession);
      PollDesktopAuthorization;
    end;
    if Assigned(FLocalClipboard) then FLocalClipboard.ClearCopiedPassword(True,GetTickCount64);
    {$ENDIF}
    UpdateSessionIndicator;
    PollVideo;
    if Assigned(FVideoWindow) then FVideoWindow.RefreshPointerCursor;
    if not FAssistant and (FSession.State=ssReady) and not FLogArchive.Closing then SendLocalCursorState;
    Tick := GetTickCount64;
    if FThemeReady and not FClosingRequested and (FThemeMode=2) and
      (Tick>=FNextThemeCheck) then begin
      FNextThemeCheck:=Tick+2000;
      if SetApplicationTheme(2) then RefreshAppearance;
    end;

    if Tick >= FNextInputStatistics then
    begin
      LogInputEmissionTiming;
      FTransportPump.LogStatistics(FLogger);
{$IFDEF DARWIN}      if Assigned(FMacInputInjector) then FMacInputInjector.LogStatistics(FLogger);{$ENDIF}
      FNextInputStatistics := Tick + 2000;
    end;

    UpdateConnectionLeds;
    if (FShellStatusHoldTick<>0) and (Tick>=FShellStatusHoldTick) then begin
      FShellStatusHoldTick:=0;StatusLabel.Caption:=FInternetControl.CurrentStatus(FSession.State,FSessionShellStatus);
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
    (FSession.State=ssReady) and not (Assigned(FLogArchive) and FLogArchive.Closing) then MinimizeForm(Self);
end;
procedure TLetsAssistMainForm.SessionStateChanged(AState:TSessionState;const ADetail:string);
begin
  if AState in [ssConnecting,ssNegotiating] then
    try
      if not FLogger.SessionActive then ResetProcessResources;
      FLogger.BeginSession(LetsAssistLogDirectory);
      FLogger.Log(llInfo,'Session log: LetsAssist '+LETSASSIST_VERSION+'; '+SessionStateName(AState)+': '+ADetail);
    except on E:Exception do FLogger.Log(llWarning,'Cannot start session log: '+E.Message);end;
  if Assigned(FLifecycle) then FLifecycle.Apply(AState,FSession.State,ADetail);
  UpdateSessionIndicator;UpdateSessionControls;
end;
function TLetsAssistMainForm.SessionResources:TSessionResources;
begin
  Result:=Default(TSessionResources);
  Result.Resolution:=FResolution;
  Result.Clipboard:=FClipboard;Result.Files:=FFiles;Result.Quality:=FVideoQuality;
  Result.Wallpaper:=FWallpaper;Result.WallpaperRequest:=FWallpaperRequest;
  Result.Diagnostics:=FLogArchive;Result.Logger:=FLogger;
  if Assigned(FVideoWindow) then begin
    Result.WallpaperItem:=FVideoWindow.HideWallpaperItem;
    Result.SelectQuality:=@FVideoWindow.SetVideoQualitySelection;
  end;
end;
procedure TLetsAssistMainForm.LifecycleAction(AAction:TSessionLifecycleAction;const T:TSessionTransition);
var Admitted:string;
begin
  ApplySessionResourceAction(AAction,T,FSession,not FAssistant,SessionResources);
  case AAction of
    slaState:begin
      FShellStatusHoldTick:=0;
      FSessionShellStatus:=SessionStateName(T.State)+' - '+T.Detail;
      StatusLabel.Caption:=FSessionShellStatus;RecordEvent(StatusLabel.Caption);
      FInternetControl.SessionChanged(T.State,FAssistant,T.Detail);
      if T.State=ssIdle then FDialRetry.ConnectionClosed(GetTickCount64);
    end;
    slaStopDesktop:begin
      FLocalCursorInitialized:=False;
      try
        try FreeAndNil(FScreenSender);finally StopVideo;end;
      finally {$IFDEF DARWIN}EndMacSessionActivity(FCaptureNative,FSessionActivity);{$ELSE}FCaptureNative.EndSession;FDesktopOpening:=False;FDesktopVideoPending:=False;{$ENDIF}end;
    end;
    slaFinishConnection:begin
      RecordEvent('Main-window session cleanup reached finalization.');

      ClearNativeSecret(FTemporaryPassword);FNextListen:=GetTickCount64+250;
    end;
    slaRestore:begin
      FRestoreAfterCleanup:=not FClosingRequested;
      RecordEvent(Format('Main-window restore requested: pending=%s state=%s window=%d visible=%s',
        [BoolToStr(FRestoreAfterCleanup,True),SessionStateName(FSession.State),Ord(WindowState),BoolToStr(Visible,True)]));
    end;
    slaPassword:begin
    FDialRetry.ReachedPeer;
    if (FLanPin<>'') and not LanCertificateMatches(FLanPin,FTransport.AuthenticationChannelBinding) then begin
      FSession.Disconnect('The peer certificate does not match the requested ID.');
      Exit;
    end;
    if FLanPin<>'' then RecordEvent('Peer TLS certificate matches the signed LAN identity.');

    Admitted:=FInternetControl.TakeAdmittedPassword;
    PasswordEntry.RequestWithAdmitted(Admitted);

    end;
    slaClosePrompt:begin LocalPasswordEdit.Clear;ClosePasswordPrompt;end;
    slaStartDiagnostics:begin
      FInputEmissionTiming.Reset;FInputMoveEmissionTiming.Reset;
{$IFDEF DARWIN}      BeginMacSessionActivity(FCaptureNative,FSessionActivity);{$ENDIF}
      {$IFDEF DARWIN}RecordEvent('macOS interactive session activity started (idle sleep unchanged).');{$ENDIF}
      FRestoreAfterCleanup:=False;FNextPing:=GetTickCount64;
      FInternetControl.MarkActive;
    end;
    slaStartDesktop:if FAssistant then StartVideo
      else Application.QueueAsyncCall(@MinimizeReceiverWindow,0);
  end;
end;
procedure TLetsAssistMainForm.UpdateVideoControl;
begin
  if Assigned(FVideoWindow) and Assigned(FSession) then
    FVideoWindow.SetControlState(FSession.CanSendRemoteInput and not FLogArchive.Closing);
end;
procedure TLetsAssistMainForm.LogInputEmissionTiming;
var AllEvents,Moves:TEventTimingWindow;
begin
  AllEvents:=FInputEmissionTiming.Take;Moves:=FInputMoveEmissionTiming.Take;
  try
    if AllEvents.Events<>0 then FLogger.Log(llInfo,EventTimingText('Input emission',AllEvents));
    if Moves.Events<>0 then FLogger.Log(llInfo,EventTimingText('Input emission moves',Moves));
  except { Diagnostics do not change session state. } end;
end;
procedure TLetsAssistMainForm.SendRemoteInput(const Event: TRemoteInputEvent);
var StartTick,EndTick:QWord;
begin
 {$IFDEF LETSASSIST_TEST_ACCESS}if DesktopInputTestDisabled then Exit;{$ENDIF}
  if not Assigned(FSession) or not FSession.CanSendRemoteInput then Exit;
  StartTick:=GetTickCount64;FInputEmissionTiming.Arrival(StartTick);
  if Event.Kind=riekPointerMove then FInputMoveEmissionTiming.Arrival(StartTick);
  try
    try FSession.SendRemoteInput(Event);
    finally
      EndTick:=GetTickCount64;FInputEmissionTiming.CallElapsed(StartTick,EndTick);
      if Event.Kind=riekPointerMove then FInputMoveEmissionTiming.CallElapsed(StartTick,EndTick);
    end;
  except on E: Exception do begin
    FVideoWindow.Input.SetPermission(False);
    SessionError(E.Message);
  end; end;
end;
procedure TLetsAssistMainForm.SuspendPublicReceiver;
begin FInternetControl.SuspendReceiver;end;
procedure TLetsAssistMainForm.ResumePublicReceiver;
begin
 {$IFDEF LETSASSIST_TEST_ACCESS}if DesktopPublicReceiverTestDisabled then Exit;{$ENDIF}
  if not FInternetControl.CanListen(GetTickCount64) or FAssistant or FClosingRequested or
    FProxyApply.Blocked or (FSession.State<>ssListening) or
    (FTemporaryPassword='') then Exit;
  FInternetControl.Listen(TDesktopPublicReceiver.Create(FCrypto,FSigner,FReceiverThrottle,
    FLibraryDirectory,FLocalId,FNetwork.LocalIPv4Address,FTemporaryPassword,
    LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'),FListeningPort));
end;
procedure TLetsAssistMainForm.ResumeListening;
var Port:Word;ScreenAllowed,InputAllowed:Boolean;PermissionState:string;
begin
  if FClosingRequested or not Assigned(FSession) or not Assigned(FCaptureNative) or
    (GetTickCount64<FNextListen) or Assigned(FInternetControl.Assistant) or FProxyApply.Blocked or (FInternetControl.PendingTarget<>'') or
    (Assigned(FInternetControl.Receiver) and FInternetControl.Receiver.Busy) then Exit;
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
  {$IFDEF DARWIN}
  ScreenAllowed:=FCaptureNative.ScreenPermission(False);
  InputAllowed:=FCaptureNative.InputPermission(False);
  PermissionState:=Format('macOS receiver permissions: screen=%s input=%s',
    [BoolToStr(ScreenAllowed,True),BoolToStr(InputAllowed,True)]);
  if PermissionState<>FReceiverPermissionState then begin
    FReceiverPermissionState:=PermissionState;RecordEvent(PermissionState);
  end;
  if not ScreenAllowed or not InputAllowed then Exit;
  {$ENDIF}
  FAssistant:=False;
  if FTemporaryPassword='' then FTemporaryPassword:=FCrypto.GenerateTemporaryPassword;
  FListeningPort:=LoadListeningPort(LetsAssistDataDirectory+'listening-port.txt');
  FSession.Listen(FListeningPort,FTemporaryPassword);
  LocalPasswordEdit.Text:=FTemporaryPassword;LocalPasswordEdit.Enabled:=True;
  ResumePublicReceiver;
end;
procedure TLetsAssistMainForm.SendLocalCursorState;
var State:TRemoteCursorState;Diagnostic:string;
begin
  {$IF DEFINED(LINUX) AND DEFINED(LETSASSIST_TEST_ACCESS)}if DesktopEmbeddedCursorTest then Exit;{$ENDIF}
  if (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)=0 then Exit;
 {$IFDEF DARWIN}
  if not FCaptureNative.ReadCursor(FReceiverDisplay,State) then Exit;
  Diagnostic:=FCaptureNative.CursorDiagnostic;
  if (Diagnostic<>'') and Assigned(FLogger) then FLogger.Log(llInfo,Diagnostic);
 {$ELSE}
  if not FCaptureNative.ReadCursor(State) then Exit;
 {$ENDIF}
  if FLocalCursorInitialized and RemoteCursorStatesEqual(State,FLastLocalCursorState) then Exit;
  FSession.SendRemoteCursorState(State);
  FLastLocalCursorState:=State;FLocalCursorInitialized:=True;
end;
function TLetsAssistMainForm.CaptureIsActive:Boolean;
begin Result:=Assigned(FScreenSender){$IFDEF LINUX} or FDesktopOpening{$ENDIF};end;
procedure TLetsAssistMainForm.ApplyCaptureDisplay(const Display:TCaptureDisplayInfo);
begin
{$IFDEF DARWIN}  if Assigned(FMacInputInjector) then FMacInputInjector.SetTargetDisplay(Display.NativeId);{$ENDIF}
  {$IFDEF LINUX}FCaptureNative.SetTargetMonitor(Display.Region);{$ENDIF}
  FReceiverDisplay:=Display.NativeId;
  FLocalCursorInitialized:=False;
end;
procedure TLetsAssistMainForm.ToggleControlFromBanner(Sender:TObject);
begin
  try
    if ToggleSessionIndicatorControl(FSession) then
      FLogger.Log(llInfo,'Local user toggled remote control; suspended='+BoolToStr(FSession.IsRemoteControlSuspended,True)+'; video session remains active');
  except on E:Exception do FLogger.Log(llError,'Cannot toggle remote control: '+E.Message);end;
  UpdateSessionIndicator;UpdateSessionControls;
end;
procedure TLetsAssistMainForm.UpdateSessionIndicator{$IFDEF LINUX}(DuringTransition:Boolean){$ENDIF};
{$IFDEF LINUX}var Detail:string;{$ENDIF}
begin
{$IFDEF DARWIN}  if Assigned(FSessionIndicator) then FSessionIndicator.SetTargetDisplay(FReceiverDisplay);{$ENDIF}
  {$IFDEF LINUX}if FDisplayTransitioning and not DuringTransition then Exit;{$ENDIF}
  try
    if Assigned(FSessionIndicator) then FSessionIndicator.Update(not FAssistant,
      {$IFDEF LINUX}FDesktopOpening and (FCaptureNative.State(Detail)=1) and {$ENDIF}not FClosingRequested and Assigned(FSession) and (FSession.State=ssReady) and
        not (Assigned(FLogArchive) and FLogArchive.Closing),
      Assigned(FSession) and FSession.CanReceiveRemoteInput,
      Assigned(FSession) and FSession.IsRemoteControlSuspended);
  except on E:{$IFDEF DARWIN}EMacSessionIndicatorInput{$ELSE}Exception{$ENDIF} do begin
    {$IFDEF LINUX}
    { A visible safety banner is required for this desktop session. }
    raise;
    {$ELSE}
    if Assigned(FSession) and FSession.CanReceiveRemoteInput then begin
      FSession.ToggleRemoteControlSuspension;
      FLogger.Log(llError,'Remote control suspended: '+E.Message);
    end;
    {$ENDIF}
  end;end;
end;
{$IFDEF LINUX}
function TLetsAssistMainForm.EnumerateCaptureDisplays:TCaptureDisplayList;
var I:Integer;
begin
  Result:=EnumerateLclCaptureDisplays;
  for I:=0 to High(Result) do Result[I].NativeId:=I+1;
end;
function TLetsAssistMainForm.WallpaperCaptureRegion:TCaptureRegion;
begin FCaptureNative.GetLogicalGeometry(Result.Left,Result.Top,Result.Width,Result.Height);end;
procedure TLetsAssistMainForm.SelectClipboardBackend;
begin
    if FAssistant and (FClipboard<>FLocalClipboard) then begin
      FClipboard.SetActive(False);FClipboard:=FLocalClipboard;
    end else if not FAssistant and (FClipboard<>FPortalClipboard) then begin
      FClipboard.SetActive(False);FClipboard:=FPortalClipboard;
    end;
end;
procedure TLetsAssistMainForm.PollDesktopAuthorization;
var Detail:string;State_,I:Integer;L,T:LongInt;W,H:Cardinal;Found:Boolean;Bounds:TRect;Verified:TCaptureRegion;
begin
  if FAssistant or FDisplayTransitioning or (FSession.State<>ssReady) then Exit;
  if not FDesktopOpening then begin
    FMonitorSelection.ConfigureSelectedMonitor;
    if Assigned(FLocalClipboard) then FLocalClipboard.ClearCopiedPassword(False,GetTickCount64);
    FCaptureNative.BeginSession('',ScreenVideoProfileConfiguration(vqpQuality).FramesPerSecond,True,
      {$IFDEF LETSASSIST_TEST_ACCESS}(not DesktopEmbeddedCursorTest) and {$ENDIF}((FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)<>0) and
      ((FSession.PeerCapabilities and LETSASSIST_CAPABILITY_CURSOR_IMAGES)<>0));
    FDesktopOpening:=True;
  end;
  State_:=FCaptureNative.State(Detail);
  if State_<0 then begin FLogger.Log(llError,'Desktop authorization ended: '+Detail);FSession.Disconnect('Desktop authorization ended: '+Detail);Exit;end;
  if State_<>1 then Exit;
  FCaptureNative.GetLogicalGeometry(L,T,W,H);
  if GetTickCount64>=FDisplayTransitionUntil then begin
    Found:=False;
    for I:=0 to Screen.MonitorCount-1 do begin
      Bounds:=Screen.Monitors[I].BoundsRect;
      if (Bounds.Left=L) and (Bounds.Top=T) and (Bounds.Width=W) and (Bounds.Height=H) then Found:=True;
    end;
    if not Found then begin
      { LCL retains TMonitor instances across Qt output-mode notifications.
        Re-enumerate before treating a cached pre-transition rectangle as an
        external layout change. The refreshed geometry must still match exactly. }
      Screen.UpdateMonitors;
      for I:=0 to Screen.MonitorCount-1 do begin
        Bounds:=Screen.Monitors[I].BoundsRect;
        if (Bounds.Left=L) and (Bounds.Top=T) and (Bounds.Width=W) and (Bounds.Height=H) then Found:=True;
      end;
    end;
    if not Found and Assigned(FResolution.Backend) then begin
      { KScreen is the authority used for this output's acknowledged mode
        transaction. Qt can retain an older rectangle while it processes the
        Wayland output notifications; require the same exact region from the
        selected, still-active KScreen output before continuing. }
      Verified:=LinuxDisplayLogicalRegion(FResolution.Backend);
      Found:=(Verified.Left=L) and (Verified.Top=T) and (Verified.Width=W) and (Verified.Height=H);
      if Found then FLogger.Log(llDebug,Format('Qt monitor geometry pending: portal %d,%d %dx%d, Qt %d,%d %dx%d, KScreen confirms exact portal region',
        [L,T,W,H,Bounds.Left,Bounds.Top,Bounds.Width,Bounds.Height]));
    end;
    if not Found then raise Exception.CreateFmt('The shared monitor layout changed: portal %d,%d %dx%d, Qt %d,%d %dx%d. Reconnect to select it again.',
      [L,T,W,H,Bounds.Left,Bounds.Top,Bounds.Width,Bounds.Height]);
  end;
  UpdateSessionIndicator;
  if FDesktopVideoPending then StartScreenSender;
  if FCaptureNative.InputCapabilities=31 then FAutomaticFlow.AcceptControl(FSession)
  else if FSession.CanGrantControl then FSession.DenyControl('The desktop did not grant remote input');
end;
{$ENDIF}

procedure TLetsAssistMainForm.StartScreenSender;
var Capture:IScreenCapture;Encoder:IVideoEncoder;Codec:TVideoCodec;{$IFDEF LINUX}Detail:string;Region:TCaptureRegion;{$ENDIF}
begin
  if Assigned(FScreenSender) or not FSession.CanStartVideoSend or
    (Assigned(FLogArchive) and FLogArchive.Closing) then Exit;
  {$IFDEF DARWIN}
  FMonitorSelection.ConfigureSelectedMonitor;
  UpdateSessionIndicator; { Materialize the visible window before SCShareableContent. }
  if FSession.NegotiatedVideoCodec=nvcHevc then Codec:=vcHevc else Codec:=vcH264;
  Capture:=TMacScreenCapture.Create(FCaptureNative,FReceiverDisplay,
    ScreenVideoProfileConfiguration(vqpQuality).FramesPerSecond,
    (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)=0,
    FSessionIndicator.WindowId,FLogger);
  {$ELSE}
  if not FDesktopOpening then begin
    FMonitorSelection.ConfigureSelectedMonitor;
    if Assigned(FLocalClipboard) then FLocalClipboard.ClearCopiedPassword(False,GetTickCount64);
    FCaptureNative.BeginSession('',ScreenVideoProfileConfiguration(vqpQuality).FramesPerSecond,True,
      {$IFDEF LETSASSIST_TEST_ACCESS}(not DesktopEmbeddedCursorTest) and {$ENDIF}((FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)<>0) and
      ((FSession.PeerCapabilities and LETSASSIST_CAPABILITY_CURSOR_IMAGES)<>0));
    FDesktopOpening:=True;
  end;
  FDesktopVideoPending:=True;
  if FCaptureNative.State(Detail)<>1 then Exit;
  UpdateSessionIndicator;
  if FSession.NegotiatedVideoCodec=nvcHevc then Codec:=vcHevc else Codec:=vcH264;
  Capture:=TLinuxScreenCapture.Create(FCaptureNative);FDesktopVideoPending:=False;
  {$ENDIF}
  if FSession.InitialCodecProfile<>vcpNone then Encoder:=CreateSessionEncoder(FSession.InitialCodecProfile)
  else if Codec=vcHevc then Encoder:=CreateSessionEncoder(vcpHevcHardware)
  else Encoder:=CreateSessionEncoder(vcpH264Hardware);
  ResetProcessResources;
  FScreenSender:=TScreenSender.Create(FSession,Capture,Encoder,Codec,FLogger);
  {$IFDEF DARWIN}
  try FResolution.SetBackend(CreateMacDisplayModeControl(FReceiverDisplay));
  except on E:Exception do FLogger.Log(llWarning,'Screen resolution control unavailable: '+E.Message);end;
  {$ELSE}
  try
    FCaptureNative.GetLogicalGeometry(Region.Left,Region.Top,Region.Width,Region.Height);
    FResolution.SetBackend(CreateLinuxDisplayModeControl(Region));
  except on E:Exception do FLogger.Log(llWarning,'Screen resolution control unavailable: '+E.Message);end;
  {$ENDIF}
end;
procedure TLetsAssistMainForm.StartVideo;
var Native: IVideoDecoder; Codec: TVideoCodec;
begin
  if (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0 then begin

    Exit;
  end;
  StopVideo;ResetProcessResources;
  if FSession.NegotiatedVideoCodec = nvcNone then begin

    Exit;
  end;
  if FSession.NegotiatedVideoCodec = nvcHevc then Codec := vcHevc else Codec := vcH264;
  Native := TDesktopVideoDecoder.Create(FLibraryDirectory + 'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},True,FLogger);
  FAsyncDecoder := TAsyncVideoDecoder.Create(Native);
  FDecoderRef := FAsyncDecoder;
  FLatestFrame := TLatestDecodedVideoFrame.Create;
  FFrameSink := FLatestFrame;
  if not Assigned(FVideoWindow) then begin
    FVideoWindow := TDesktopVideoForm.Create(Self);
    FResolutionMenu:=TSessionResolutionMenu.Create(FVideoWindow,FVideoWindow.ScreenResolutionMenu,FResolution);
    FVideoWindow.DisplayMenu.OnPopup:=@FResolutionMenu.MenuOpening;
    FVideoWindow.DisplayMenu.OnClose:=@FResolutionMenu.MenuClosed;
    FVideoWindow.OnDisconnect := @StopButtonClick;
    FVideoWindow.HideWallpaperItem.OnClick:=@WallpaperClicked;
    FVideoWindow.QualityItem.OnClick:=@VideoQualityClicked;
    FVideoWindow.BalancedItem.OnClick:=@VideoQualityClicked;
    FVideoWindow.DataSaverItem.OnClick:=@VideoQualityClicked;
    FVideoWindow.ButtonFiles.OnClick:=@FilesClicked;
    FVideoWindow.Input.OnInput := @SendRemoteInput;
  end;
  FVideoWindow.ClearVideo;

  {$IFDEF DARWIN}
  FVideoWindow.InitializeGpuVideo(FLibraryDirectory+'libletsassist_gpu_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},FFrameSink);
  if Assigned(FVideoWindow.GpuPresenter) then FFrameSink:=FVideoWindow.GpuPresenter;
  {$ELSE}
  FVideoWindow.InitializeGpuVideo(FLibraryDirectory+'libletsassist_video.so',FFrameSink);
  {$ENDIF}

  FVideoPipeline := TSessionVideoReceivePipeline.Create(FDecoderRef,FFrameSink,Codec,
    FSession.CodecSelectionNegotiated,
    (FSession.AvailableCodecProfiles*[vcpH264Hardware,vcpH264Software])<>[],
    (FSession.AvailableCodecProfiles*[vcpHevcHardware,vcpHevcSoftware])<>[]);
  UpdateVideoControl;

  FNextPresentationLog:=0;FPresentationCalls:=0;FPresentationTime:=0;FPresentationMax:=0;

  FVideoReceiverControl:=TSessionVideoReceiverControl.Create(GetTickCount64,
    @FSession.RequestVideoKeyFrame,@FSession.SendVideoReceiverFeedback,@FLogger.Log);
  FSession.SetVideoObserver(FVideoPipeline);
  FSession.AnnounceVideoReceiveReady;

end;
procedure TLetsAssistMainForm.StopVideo;
begin
  FreeAndNil(FVideoReceiverControl);
  if Assigned(FTransport) then FTransport.SetVideoObserver(nil);
  FreeAndNil(FVideoPipeline);
  FDecoderRef := nil; FAsyncDecoder := nil;
  FFrameSink := nil; FLatestFrame := nil;
  if Assigned(FVideoWindow) then begin FVideoWindow.Hide; FVideoWindow.ClearVideo; end;
end;
procedure TLetsAssistMainForm.ResetProcessResources;
begin
 FProcessSnapshotValid:=Assigned(FCaptureNative) and {$IFDEF DARWIN}CaptureMacProcessResourceSnapshot(FCaptureNative,{$ELSE}CaptureLinuxProcessResourceSnapshot({$ENDIF}FProcessSnapshot);
 FProcessResources:=Default(TProcessResourceStatistics);
 FNextProcessSample:=GetTickCount64+VIDEO_TELEMETRY_INTERVAL_MS;
end;
procedure TLetsAssistMainForm.PollProcessResources;
var Snapshot:TProcessResourceSnapshot;Tick:QWord;
begin
 if not Assigned(FCaptureNative) or not Assigned(FSession) or (FSession.State<>ssReady) then Exit;
 Tick:=GetTickCount64;if Tick<FNextProcessSample then Exit;
 FNextProcessSample:=Tick+VIDEO_TELEMETRY_INTERVAL_MS;
 FProcessResources:=Default(TProcessResourceStatistics);
 if {$IFDEF DARWIN}CaptureMacProcessResourceSnapshot(FCaptureNative,{$ELSE}CaptureLinuxProcessResourceSnapshot({$ENDIF}Snapshot) then begin
  if FProcessSnapshotValid and CalculateProcessResourceStatistics(FProcessSnapshot,Snapshot,FProcessResources) then
    FLogger.Log(llInfo,Format('Process resources: CPU %d.%d%%, resident %d KiB, physical footprint %d KiB',
      [FProcessResources.CpuPercentTenths div 10,FProcessResources.CpuPercentTenths mod 10,
       FProcessResources.WorkingSetBytes div 1024,FProcessResources.PrivateBytes div 1024]));
  FProcessSnapshot:=Snapshot;FProcessSnapshotValid:=True;
 end else FProcessSnapshotValid:=False;
end;
procedure TLetsAssistMainForm.PollVideo;
var Frame: TDecodedVideoFrame; Generation: QWord; Statistics: TAsyncVideoDecoderStatistics;
    Tick:QWord;
     Started,Elapsed:QWord;
    Frames: TLatestVideoFrameStatistics;
    NetBird,Rendezvous:string;
     Presenter:TVideoPresentationFeedback;{$IFDEF DARWIN}Gpu:TMacGpuVideoStatistics;GpuWindow:TMacGpuVideoDiagnostics;{$ENDIF}
begin
  if not Assigned(FVideoPipeline) then Exit;
  if FVideoPipeline.Failed then raise EVideoDecoder.Create(FVideoPipeline.ErrorDetail);
  FVideoWindow.RefreshGpuVideo;
  Statistics := FAsyncDecoder.Statistics;
  if Statistics.LastError <> '' then raise EVideoDecoder.Create(Statistics.LastError);

  Presenter:=FVideoWindow.GpuFeedback;
  {$IFDEF DARWIN}
  if Assigned(FVideoWindow.GpuPresenter) and FVideoWindow.GpuPresenter.TryFallbackFrame(Frame) then
    try FVideoWindow.DisplayFrame(Frame);finally ClearDecodedVideoFrame(Frame);end;

  {$ENDIF}
  if FLatestFrame.TryTakeLatest(Frame, Generation) then begin
     Started:=GetTickCount64;
    { The first surface and a new decoded geometry recreate the native
      presentation target. Reuse the shared one-sample accounting deferral;
      pre-visible mailbox replacements do not measure steady viewer capacity. }
    if Assigned(FVideoReceiverControl) and
      ((FVideoWindow.ImageRemoteVideo.Picture.Width<>Frame.Width) or
       (FVideoWindow.ImageRemoteVideo.Picture.Height<>Frame.Height)) then
      FVideoReceiverControl.TargetRecreated;
    try FVideoWindow.DisplayFrame(Frame); finally ClearDecodedVideoFrame(Frame); end;

    Elapsed:=GetTickCount64-Started;Inc(FPresentationCalls);Inc(FPresentationTime,Elapsed);
    if Elapsed>FPresentationMax then FPresentationMax:=Elapsed;

  end;
  Tick := GetTickCount64;

  if ((FPresentationCalls>0) {$IFDEF DARWIN}or Assigned(FVideoWindow.GpuPresenter){$ENDIF}) and
    (Tick>=FNextPresentationLog) then begin
    FLogger.Log(llInfo,Format('Video presentation: %d frames, bitmap/UI average/max %d/%d ms; decoder last/smoothed/max %d/%d/%d ms, decode queue budget %d packets, lost %d',
      [FPresentationCalls,FPresentationTime div (FPresentationCalls+Ord(FPresentationCalls=0)),FPresentationMax,
       Statistics.LastDecodeCallMilliseconds,Statistics.SmoothedDecodeCallMilliseconds,
       Statistics.MaximumDecodeCallMilliseconds,Statistics.AdmissibleQueuedCommands,
       Statistics.PacketsDroppedOnOverflow]));

    {$IFDEF DARWIN}
    if Assigned(FVideoWindow.GpuPresenter) then begin
      Gpu:=FVideoWindow.GpuPresenter.Statistics;
      FLogger.Log(llInfo,Format('Metal presentation: submitted=%d replaced=%d enqueued=%d completed=%d presented=%d skipped=%d; queue last/max=%d/%d ms, present interval last/max=%d/%d us; pending=%d in-flight=%d; GPU average/max=%d/%d us; failed=%d',
        [Gpu.Submitted,Gpu.Replaced,Gpu.Enqueued,Gpu.Completed,Gpu.Presented,Gpu.Skipped,
         Gpu.LastQueueMs,Gpu.MaxQueueMs,Gpu.LastPresentIntervalUs,Gpu.MaxPresentIntervalUs,Gpu.Pending,Gpu.InFlight,
         Gpu.GpuTotalUs div (Gpu.Completed+Ord(Gpu.Completed=0)),Gpu.MaxGpuUs,Gpu.Failed]));
      if FVideoWindow.GpuPresenter.ReadDiagnostics(GpuWindow) then begin
        FLogger.Log(llInfo,Format('Metal window: %d us; render/shown %d/%d, mailbox replacements %d, drawable unavailable %d, zero-time callbacks %d; '+
          'render wait average/max %d/%d us, drawable acquisition average/max %d/%d us, decoded-to-present average/max %d/%d us; '+
          'present intervals count/average/max %d/%d/%d us, histogram <=8.33/16.67/25/33.33/50/100/250/>250 ms %d/%d/%d/%d/%d/%d/%d/%d',
          [GpuWindow.ElapsedUs,GpuWindow.RenderStarted,GpuWindow.Shown,GpuWindow.MailboxReplaced,
           GpuWindow.DrawableUnavailable,GpuWindow.ZeroTime,
           GpuWindow.RenderWaitTotalUs div (GpuWindow.RenderStarted+Ord(GpuWindow.RenderStarted=0)),GpuWindow.RenderWaitMaxUs,
           GpuWindow.DrawableWaitTotalUs div (GpuWindow.RenderStarted+Ord(GpuWindow.RenderStarted=0)),GpuWindow.DrawableWaitMaxUs,
           GpuWindow.PresentDelayTotalUs div (GpuWindow.Shown+Ord(GpuWindow.Shown=0)),GpuWindow.PresentDelayMaxUs,
           GpuWindow.IntervalCount,GpuWindow.IntervalTotalUs div (GpuWindow.IntervalCount+Ord(GpuWindow.IntervalCount=0)),GpuWindow.IntervalMaxUs,
           GpuWindow.IntervalBins[0],GpuWindow.IntervalBins[1],GpuWindow.IntervalBins[2],GpuWindow.IntervalBins[3],
           GpuWindow.IntervalBins[4],GpuWindow.IntervalBins[5],GpuWindow.IntervalBins[6],GpuWindow.IntervalBins[7]]));
        FLogger.Log(llInfo,Format('Metal geometry: layout calls/geometry/visibility/source changes %d/%d/%d/%d; '+
          'view %.2f,%.2f %.2fx%.2f logical, contentsScale %.2f, drawable %.0fx%.0f pixels, visible %d; '+
          'decoded %.0fx%.0f, texture %.0fx%.0f, CoreImage scale %.4fx%.4f',
          [GpuWindow.LayoutCalls,GpuWindow.GeometryChanges,GpuWindow.VisibilityChanges,GpuWindow.SourceChanges,
           GpuWindow.ViewX,GpuWindow.ViewY,GpuWindow.ViewWidth,GpuWindow.ViewHeight,GpuWindow.ContentsScale,
           GpuWindow.DrawableWidth,GpuWindow.DrawableHeight,GpuWindow.Visible,
           GpuWindow.SourceWidth,GpuWindow.SourceHeight,GpuWindow.TextureWidth,GpuWindow.TextureHeight,GpuWindow.ScaleX,GpuWindow.ScaleY]));
      end;
    end;

    {$ENDIF}
    {$IFDEF LINUX}
    if Presenter.Active then FLogger.Log(llInfo,Format('Video renderer: VAAPI/EGL DMA-BUF; presented=%d replaced=%d queue_ms=%d',
      [Presenter.FramesPresented,Presenter.FramesReplaced,Presenter.LastQueueAgeMilliseconds]))
    else FLogger.Log(llInfo,'Video renderer: CPU bitmap compatibility path');
    {$ENDIF}
    FNextPresentationLog:=Tick+VIDEO_FEEDBACK_INTERVAL_MS;FPresentationCalls:=0;FPresentationTime:=0;FPresentationMax:=0;
  end;

  if FVideoWindow.QualityMonitorSampleDue(Tick) then begin
    Frames:=FLatestFrame.Statistics;

    Presenter:=FVideoWindow.GpuFeedback;
    if Presenter.Active then Frames.FramesDisplayed:=Presenter.FramesPresented;

    NetBird:='Not used';Rendezvous:='--';
    if FLanPin<>'' then Rendezvous:='LAN';
    if Assigned(FInternetControl.Assistant) and FInternetControl.Dialed then FInternetControl.Assistant.MonitorStatus(NetBird,Rendezvous);
    FVideoWindow.UpdateQualityMonitor(Tick,Statistics.BytesReceived,Frames.FramesDisplayed,
      CodecMonitorName(FSession.NegotiatedVideoCodec,FCodecSelection.BackendProfile),NetBird,Rendezvous,
      VideoQualityProxyLabel(FSession.PeerCapabilities,FSession.LocalCapabilities),
      DecoderMonitorName(Statistics.DecoderBackend));
  end;
  Frames:=FLatestFrame.Statistics;
  Presenter:=FVideoWindow.GpuFeedback;
  {$IFDEF LINUX}
  if Presenter.Active then begin
    Inc(Presenter.FramesReplaced,Frames.FramesReplaced);
    Inc(Presenter.LastQueueAgeMilliseconds,Frames.LastDisplayQueueLatencyMilliseconds);
  end;
  {$ENDIF}
  if Assigned(FVideoReceiverControl) and (FSession.State=ssReady) then
    FVideoReceiverControl.Poll(Tick,Frames,FAsyncDecoder,Presenter,
      Min(QWord(High(Word)),FProcessResources.CpuPercentTenths),FSession.CanSendVideoReceiverFeedback);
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
procedure TLetsAssistMainForm.WallpaperClicked(Sender:TObject);
begin
  if not FAssistant or not Assigned(FSession) then Exit;
  if FWallpaperRequest.Request(FSession.WallpaperNegotiated,FSession.CanSendRemoteInput,GetTickCount64) then
    FVideoWindow.HideWallpaperItem.Enabled:=False;
end;
procedure TLetsAssistMainForm.WallpaperMessageReceived(const Message:UTF8String);
begin
  if not FAssistant then begin
    if Assigned(FWallpaper) and not FLogArchive.Closing then
      FWallpaper.Receive(FSession.WallpaperNegotiated,FSession.CanReceiveRemoteInput,
        Message,@FSession.SendWallpaperMessage);
    Exit;
  end;
  if not FAssistant or not Assigned(FVideoWindow) then Exit;
  if FWallpaperRequest.Receive(FSession.WallpaperNegotiated,Message) then
    MessageDlg(StrWallpaperFailed,mtWarning,[mbOK],0);
  FVideoWindow.HideWallpaperItem.Checked:=FWallpaperRequest.Hidden;
end;
procedure TLetsAssistMainForm.SyncCodecSelection;
begin
 if not Assigned(FCodecSelection) then Exit;
 FCodecSelection.Synchronize(FSession.CodecSelectionNegotiated,not FAssistant,
   FSession.AvailableCodecProfiles,FSession.InitialCodecProfile);
 if Assigned(FVideoWindow) then UpdateSessionCodecMenu(FVideoWindow.CodecMenu,
   FCodecSelection.Available,FCodecSelection.BackendProfile,FCodecSelection.Pending,@CodecClicked);
end;
procedure TLetsAssistMainForm.CodecClicked(Sender:TObject);
begin
 SyncCodecSelection;
 FCodecSelection.Request(TVideoCodecProfile(TMenuItem(Sender).Tag),GetTickCount64);
 SyncCodecSelection;
end;
procedure TLetsAssistMainForm.CodecMessageReceived(const Message:UTF8String);
begin SyncCodecSelection;FCodecSelection.Receive(Message,GetTickCount64);SyncCodecSelection;end;
function TLetsAssistMainForm.CreateSessionEncoder(Profile:TVideoCodecProfile):IVideoEncoder;
var Hevc,H264,Software:IVideoEncoder;Guard:TFallbackVideoEncoder;AllowChange:Boolean;
begin
  if not (Profile in [vcpH264Hardware,vcpH264Software,vcpHevcHardware]) then
    raise EVideoEncoder.Create('Unsupported encoder profile');
  Software:=TFFmpegH264Encoder.Create(FLibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},FLogger,False,vcH264,True);
  if Profile=vcpH264Software then Exit(Software);
  if (FSession.LocalCapabilities and LETSASSIST_CAPABILITY_H264_HARDWARE)<>0 then
    H264:=TFFmpegH264Encoder.Create(FLibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},FLogger,False,vcH264);
  if Profile=vcpHevcHardware then
    Hevc:=TFFmpegH264Encoder.Create(FLibraryDirectory+'libletsassist_video'+{$IFDEF DARWIN}'.dylib'{$ELSE}'.so'{$ENDIF},FLogger,False,vcHevc);
  AllowChange:=FSession.CodecSelectionNegotiated and (vcpH264Software in FSession.AvailableCodecProfiles);
  Result:=BuildCodecFallbackChain(Hevc,H264,Software,AllowChange,Guard);
end;
procedure TLetsAssistMainForm.ApplyCodecSelection(Profile:TVideoCodecProfile;Revision:Cardinal);
var Codec:TVideoCodec;
begin
 if not Assigned(FScreenSender) then raise EVideoEncoder.Create('Video sender is not ready');
 if CodecProfileCodec(Profile)=nvcHevc then Codec:=vcHevc else Codec:=vcH264;
 FScreenSender.RequestEncoder(CreateSessionEncoder(Profile),Codec,Revision);
end;
function TLetsAssistMainForm.QueryCodecSelection(out Revision:Cardinal;out ErrorText:string):Boolean;
begin
 Revision:=0;ErrorText:='';Result:=Assigned(FScreenSender);
 if Result then Result:=FScreenSender.EncoderSelectionResult(Revision,ErrorText);
end;
procedure TLetsAssistMainForm.CodecSelectionChanged(Profile:TVideoCodecProfile);
begin FSession.ConfirmCodecProfile(Profile);SyncCodecSelection;end;
function TLetsAssistMainForm.CreateResolutionCapture:IScreenCapture;
begin
 {$IFDEF DARWIN}
{$IFDEF DARWIN}  FMacInputInjector.SetTargetDisplay(FReceiverDisplay);{$ENDIF}
  Result:=TMacScreenCapture.Create(FCaptureNative,FReceiverDisplay,
    ScreenVideoProfileConfiguration(FVideoQuality.Profile).FramesPerSecond,
    (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE)=0,
    FSessionIndicator.WindowId,FLogger);
 {$ELSE}
 {$IFDEF LETSASSIST_TEST_ACCESS}
 if DesktopDisplayTransitionTestPoll then begin
   TimerUiTimer(nil);Inc(DesktopDisplayTransitionTestPollCount);
 end;
 {$ENDIF}
 FSessionIndicator.Hide;
 FCaptureNative.UpdateDisplayGeometry(LinuxDisplayLogicalRegion(FResolution.Backend),FResolution.Backend.CaptureRegion);
 FDisplayTransitionUntil:=GetTickCount64+500; { Qt screen notifications follow the acknowledged KScreen transaction. }
 UpdateSessionIndicator(True);
 Result:=TLinuxScreenCapture.Create(FCaptureNative);
 {$ENDIF}
end;
procedure TLetsAssistMainForm.ApplyScreenResolution(NativeId:Cardinal);
begin
  if not Assigned(FScreenSender) then raise Exception.Create('Video sender is unavailable');
  {$IFDEF LINUX}FDisplayTransitioning:=True;try{$ENDIF}
  FScreenSender.ChangeDisplayMode(FResolution.Backend,NativeId,FInputInjector,
    @FSession.CanReceiveRemoteInput,@CreateResolutionCapture,FVideoQuality.Profile);
  FLocalCursorInitialized:=False;
  {$IFDEF LINUX}finally FDisplayTransitioning:=False;end;{$ENDIF}
end;
procedure TLetsAssistMainForm.ScreenResolutionMessageReceived(const Message:UTF8String);
begin
  if FResolution.Receive(FSession.ScreenResolutionNegotiated and
    ((FAssistant and FSession.CanSendRemoteInput) or (not FAssistant and FSession.CanReceiveRemoteInput)),
    not FAssistant,Message) then MessageDlg(StrScreenResolutionFailed,mtWarning,[mbOK],0);
  if Assigned(FVideoWindow) then FVideoWindow.SetRemoteDesktopLayout(FResolution.DesktopLayout);
  if Assigned(FResolutionMenu) then FResolutionMenu.Update(FSession.ScreenResolutionNegotiated,
    FAssistant and FSession.CanSendRemoteInput,GetTickCount64);
end;
procedure TLetsAssistMainForm.VideoQualityClicked(Sender:TObject);
var Profile:TVideoQualityProfile;
begin
  if Sender=FVideoWindow.BalancedItem then Profile:=vqpBalanced
  else if Sender=FVideoWindow.DataSaverItem then Profile:=vqpDataSaver else Profile:=vqpQuality;
  if FVideoQuality.Request(FAssistant and FSession.VideoQualityNegotiated,Profile,GetTickCount64) then
    FVideoWindow.VideoQualityMenu.Enabled:=False;
end;
procedure TLetsAssistMainForm.ApplyVideoProfile(Profile:TVideoQualityProfile);
begin
  if not Assigned(FScreenSender) then raise Exception.Create('Video sender is not ready');
  FScreenSender.ApplyProfile(Profile);
end;
procedure TLetsAssistMainForm.VideoQualityMessageReceived(const Message:UTF8String);
begin
  if FVideoQuality.Receive(FSession.VideoQualityNegotiated,not FAssistant,Message) then
    MessageDlg(StrVideoQualityFailed,mtWarning,[mbOK],0);
  if Assigned(FVideoWindow) then FVideoWindow.SetVideoQualitySelection(Ord(FVideoQuality.Profile));
end;
procedure TLetsAssistMainForm.FilesClicked(Sender:TObject);
begin
  if Assigned(FFiles) and Assigned(FSession) and FSession.FilesNegotiated then FFiles.OpenBrowser;
end;
function TLetsAssistMainForm.SendFilePacket(const Packet:UTF8String):Boolean;
begin Result:=Assigned(FSession) and FSession.SendFileMessage(Packet);end;
procedure TLetsAssistMainForm.FileMessageReceived(const Packet:UTF8String);
begin
  { MacSessionTransport dispatches the shared session's file callback on the
    GUI thread, in order with state changes and cleared on reconnect. }
  if not Assigned(FFiles) or not Assigned(FSession) then Exit;
  FFiles.SetConnection(FSession.FilesNegotiated and not FLogArchive.Closing,FSession.PeerName,{$IFDEF DARWIN}DesktopApplicationName{$ELSE}'LetsAssist Linux'{$ENDIF},not FAssistant);
  FFiles.ReceivePacket(Packet);
end;
procedure TLetsAssistMainForm.FilePriority(Foreground:Boolean);
begin if Assigned(FTransport) then FTransport.SetFileForeground(Foreground);end;
procedure TLetsAssistMainForm.FileActivity(const Detail:UTF8String);
begin RecordEvent('File transfer: '+Detail);end;
procedure TLetsAssistMainForm.SessionClipboardTextReceived(const AText: UTF8String);
begin
 {$IFDEF LINUX}SelectClipboardBackend;{$ENDIF}
  if Assigned(FClipboard) and Assigned(FSession) then
    FClipboard.ApplyRemote(FSession.CanExchangeClipboard,AText);
end;
procedure TLetsAssistMainForm.CopyBothClicked(Sender:TObject);
begin
  if not Assigned(FClipboard) or not CopyDetailsLabel.Enabled then Exit;
  try {$IFDEF DARWIN}FClipboard{$ELSE}FLocalClipboard{$ENDIF}.CopyConnectionDetails(LocalIdEdit.Text,FTemporaryPassword,GetTickCount64);
  except on E:Exception do RecordEvent('ID and password could not be copied: '+E.Message);end;
end;
procedure TLetsAssistMainForm.SessionLogLinesReceived(const ALines: UTF8String);
begin if Assigned(FLogArchive) then FLogArchive.Receive(ALines);end;
procedure TLetsAssistMainForm.SessionRemoteCursorStateReceived(const AState: TRemoteCursorState);
begin if Assigned(FVideoWindow) then FVideoWindow.SetRemoteCursorState(AState);end;
procedure TLetsAssistMainForm.SessionVideoReceiverFeedbackReceived(const AFeedback: TVideoReceiverFeedback);
begin if Assigned(FScreenSender) then FScreenSender.ReceiverFeedback(AFeedback);end;
procedure TLetsAssistMainForm.SessionVideoSenderActivityReceived(const AActivity: TVideoSenderActivity);
begin
 if FAssistant and Assigned(FVideoReceiverControl) and (FSession.State=ssReady) then
   FVideoReceiverControl.NoteSenderActivity(AActivity,GetTickCount64);
end;
