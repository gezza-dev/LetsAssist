unit MainForm;

{$mode objfpc}{$H+}
{$interfaces corba}

{$IFDEF DARWIN}
{$R MainForm.lfm}
{$I macos/MacMainForm.inc}
{$ELSE}
interface

uses
  WindowsDisplayModes,LetsAssistDisplayModes,LetsAssistSessionScreenResolution,GuiSessionScreenResolution,
  GuiSessionResources,GuiConnectionStart,GuiInternetController,GuiPasswordEntry,WindowsInternetSession,
  Classes,
  Windows,
  WindowsElevation,
  Clipbrd,
  Controls, Menus,
  ExtCtrls,
  GuiStatusLed,
  ComCtrls,
  Forms,
  GraphType,
  Graphics,
  IntfGraphics,
  LMessages,
  LCLType,
  LetsAssistAdmission, LetsAssistAdmissionSession, LetsAssistReceiverRendezvous,
  LetsAssistStrings,
  LetsAssistAuthenticationThrottle,
  LetsAssistHttpIntf,
  LetsAssistNetBirdApi,
  LetsAssistNetBirdTasks,
  LetsAssistNetworkCredential,
  LetsAssistOverlayNetwork,
  LetsAssistOverlaySession, LetsAssistSessionLifecycle, LetsAssistInternetBootstrap, LetsAssistOverlayEndpoint,
  WindowsNetBirdSettings,
  LetsAssistCaptureIntf,
  LetsAssistCaptureActivity,
  LetsAssistTransportPressure,
  LetsAssistTransportQueueEstimate,
  LetsAssistCaptureWorker,
  GuiSessionCodecMenu, LetsAssistSessionCodecSelection,
  LetsAssistSessionClipboard, LetsAssistSessionVideoQuality, LetsAssistSessionWallpaper, LetsAssistVideoReceiverControl, LetsAssistSessionTelemetry,
  LetsAssistCredentialIntf,
  LetsAssistCrypto,
  LetsAssistCursorProtocol,
  LetsAssistIdentityStore,
  LetsAssistInputProtocol,
  LetsAssistEndpoint,
  LetsAssistFallbackVideoEncoder,
  LetsAssistHeartbeat,
  LetsAssistRemoteInputCoordinates,
  LetsAssistRemoteInputIntf,
  LetsAssistLog,
  LetsAssistSessionDiagnostics,
  LetsAssistDisplayPreference, GuiCaptureMonitorSelection,
  LetsAssistLogMerge,
  LetsAssistLogPaths,
  LetsAssistLogShare,
  LetsAssistTheme,
  LetsAssistDeviceSigner, LetsAssistLanIdentity,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIdentity,
  LetsAssistRendezvousPresence,
  LetsAssistRendezvousIntf, LetsAssistRendezvousRouter, LetsAssistRendezvousFactory, LetsAssistNetworkSettingsGuard, LetsAssistProxyApplyState, LetsAssistPublicRendezvous,LetsAssistNostrRelays, LetsAssistPublicRendezvousCodec,
  LetsAssistRetiringThreads,
  SettingsPanel,
  ShellMetrics,
  GuiLayout,
  LetsAssistRecentTargets,
  LetsAssistVersion,
  LetsAssistListeningPort,
  GuiDiagnosticSharing,
  LetsAssistSettingsStore, LetsAssistProxySettings, LetsAssistProxy,
  WindowsFaultReport,
  WindowsLocalAddress, WindowsNetworkAvailability,
  WindowsProtectedSecret,
  WindowsWinHttpTransport, WindowsProxyAdapter,
  LetsAssistProtocol,
  LetsAssistProcessMetrics,
  LetsAssistSecurityAudit,
  LetsAssistSession,
  LetsAssistAutomaticSessionFlow, LetsAssistIdentityDial,
  LetsAssistTransportIntf,
  LetsAssistAsyncVideoDecoder,
  LetsAssistDecodedVideoFrameFanout,
  LetsAssistLatestVideoFrame,
  LetsAssistLatestFrameVideoEncoder,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoEncodingPipeline,
  LetsAssistVideoFramePreparation,
  WindowsD3D11FrameScaler,
  LetsAssistVideoProtocol,
  LetsAssistVideoRecovery,
  LetsAssistVideoSenderPressure, LetsAssistVideoSenderAdaptation,
  LetsAssistStaticVideoRecovery,
  LetsAssistVideoSessionPipeline,
  LetsAssistScreenSender,
  MsQuicCredentialIntf,
  Buttons,
  DiagnosticsForm,
  Dialogs,
  MsQuicTransportWindows,
  PasswordPromptForm,
  Math,
  RemoteSessionForm,
  StdCtrls,
  SysUtils,
  Types,
  WindowsMediaFoundationH264Decoder,
  WindowsMediaFoundationH264Encoder,
  WindowsMediaFoundationEncoderDiscovery,
  WindowsMediaFoundationHardwareH264Encoder,
  LetsAssistFFmpegH264Encoder,
  LetsAssistFFmpegH264Decoder,
  LetsAssistVideoBackendPolicy,
  WindowsPlatformCompatibility,
  WindowsProcessMetrics,
  WindowsCertificate,
  WindowsClipboardSecurity,
  WindowsCursorState,
  WindowsDeviceCredential,
  WindowsRemoteCursorOverlay,
  WindowsRemoteInputInjector,
  WindowsScreenCaptureFactory,
  WindowsSessionIndicator,
  FileTransferForm, FileTransferDisk, WindowsDesktopWallpaper, WindowsFontSmoothing, LetsAssistScreenSharingSettings;

type
  TCaptureRegionArray = array of TCaptureRegion;

  TUiEventKind = (
    uekLog,
    uekState,
    uekMessage,
    uekClipboard,
    uekRemoteCursor,
    uekVideoReceiverFeedback,
    uekVideoSenderActivity,
    uekVideoCodecMessage,
    uekScreenResolutionMessage,
    uekVideoQualityMessage,
    uekWallpaperMessage,
    uekFileMessage
  );

  TUiSessionRole = (
    urNone,
    urReceiver,
    urAssistant
  );

  TUiEvent = class
  public
    ClipboardText: UTF8String;
    CursorState: TRemoteCursorState;
    VideoFeedback: TVideoReceiverFeedback;
    VideoSenderActivity: TVideoSenderActivity;
    ReceivedTick: QWord;
    FileEpoch: LongInt;
    Detail: string;
    EventKind: TUiEventKind;
    LogLevel: TLogLevel;
    MessageType: TMessageType;
    SessionState: TSessionState;
    destructor Destroy; override;
  end;

  TUiEventQueue = class
  private
    FItems: TList;
    FLock: TRTLCriticalSection;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Enqueue(AEvent: TUiEvent);
    function Dequeue: TUiEvent;
  end;

  TLetsAssistMainForm = class(TForm, ILogger, ILetsAssistSessionObserver)

    PublicRendezvousStatus:TLabel;
    ComboMonitor: TComboBox;
    MemoLog: TMemo;
    TimerUi: TTimer;
    HeaderPanel: TPanel;
    HeaderArea: TPanel;
    ElevationBanner: TPanel;
    ElevationLabel: TLabel;
    FFiles: TFileTransferForm;
    SettingsButton: TSpeedButton;
    SettingsIconArea: TPanel;
    SettingsIconBackground, SettingsDivider: TShape;
    StatusPanel: TPanel;
    StatusLabel: TLabel;
    RendezvousLed, LanPeerLed: TPaintBox;
    SettingsPanel: TPanel;
    SettingsMenu: TListBox;
    ThemeLight, ThemeDark, ThemeSystem: TRadioButton;
    ThemeLightLabel, ThemeDarkLabel, ThemeSystemLabel: TLabel;
    SettingsContent: TPanel;
    NetworkFooter: TPanel;
    FooterRule: TShape;
    NetworkStatus: TLabel;
    SaveNetworkButton: TButton;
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
    ProxyTab: TPage;
    ProxyFooter: TPanel;
    ProxyFooterRule: TShape;
    ProxyScroll: TScrollBox;
    ProxyScrollTrack: TPaintBox;
    ProxyContent, SectionProxyMode, SectionProxyServer, ProxyHostField, ProxyPortField, ProxyUserField, ProxyPasswordField: TPanel;
    ProxyDirect, ProxySystem, ProxyManual: TRadioButton;
    ProxyModeTitle, ProxyDirectLabel, ProxySystemLabel, ProxyManualLabel, ProxyServerTitle, ProxyHostLabel, ProxyPortLabel, ProxyHelp, ProxyStatus, ProxyUserLabel, ProxyPasswordLabel: TLabel;
    ProxyType: TComboBox;
    ProxyVerifyCertificate:TCheckBox;
    ProxyVerifyCertificateLabel:TLabel;
    ProxyTypeLabel:TLabel;
    ProxyHost, ProxyPort, ProxyUser, ProxyPassword: TEdit;
    SaveProxyButton: TButton;
    GeneralTab: TPage;
    GeneralScroll: TScrollBox;
    GeneralScrollTrack: TPaintBox;
    NetworkScrollTrack: TPaintBox;
    DiagnosticsScrollTrack: TPaintBox;
    GeneralIntro: TLabel;
    PortLabel: TLabel;
    ListeningPortEdit: TEdit;
    ListeningPortField: TPanel;
    SavePortButton: TButton;
    PortStatus: TLabel;
    GrayscaleFontsCheck: TCheckBox;
    GrayscaleFontsLabel, GrayscaleFontsNote: TLabel;
    SectionAdministrator: TPanel;
    SectionAdministratorTitle, AlwaysAdministratorLabel, AlwaysAdministratorNote: TLabel;
    AlwaysAdministratorCheck: TCheckBox;
    MonitorLabel: TLabel;
    NetworkTab: TPage;
    NetworkScroll: TScrollBox;
    NetworkIntro: TLabel;
    MethodLabel: TLabel;
    MethodToken, MethodSetupKey: TRadioButton;
    MethodTokenLabel, MethodSetupKeyLabel: TLabel;
    MethodDescription: TLabel;
    CredentialEdit: TEdit;
    CredentialField: TPanel;
    VerifyButton: TButton;
    ManagementLabel: TLabel;
    ManagementEdit: TEdit;
    ManagementField: TPanel;
    NostrRelaysTab: TPage;
    RelaysScroll: TScrollBox;
    RelaysScrollTrack: TPaintBox;
    RelaysContent,SectionProjectRelays,SectionCustomRelays:TPanel;
    ProjectRelaysTitle,CustomRelaysTitle,RelaysHint,RelayStatus:TLabel;
    ProjectRelaysMemo,CustomRelaysMemo:TMemo;
    SaveRelaysButton:TButton;
    DiagnosticsTab: TPage;
    DiagnosticsScroll: TScrollBox;
    DiagnosticsIntro: TLabel;
    OpenLogButton: TButton;
    SendDiagnosticLogsCheck: TCheckBox;
    SendDiagnosticLogsLabel: TLabel;
    DiagnosticSharingNote: TLabel;
  published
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

    procedure GuiShown(Sender: TObject);
    procedure SyncCodecSelection;
    procedure CodecClicked(Sender:TObject);
    procedure CodecMessageReceived(const Message:UTF8String);
    function SendCodecCommand(const Message:UTF8String):Boolean;
    procedure ApplyCodecSelection(Profile:TVideoCodecProfile;Revision:Cardinal);
    function QueryCodecSelection(out Revision:Cardinal;out ErrorText:string):Boolean;
    procedure CodecSelectionChanged(Profile:TVideoCodecProfile);
    function CreateSessionEncoder(Profile:TVideoCodecProfile):IVideoEncoder;
    procedure ApplyVideoProfile(Profile:TVideoQualityProfile);
    function SendVideoQuality(const Message:UTF8String):Boolean;
    procedure VideoQualityClicked(Sender: TObject);
    function CreateResolutionCapture:IScreenCapture;
    procedure ApplyScreenResolution(NativeId:Cardinal);
    procedure ScreenResolutionMessageReceived(const Message:UTF8String);
    procedure ApplyScreenResolutionMessage(const Message:UTF8String);
    procedure VideoQualityMessageReceived(const AMessage: UTF8String);
    procedure ApplyVideoQualityMessage(const AMessage: string);
    procedure WallpaperClicked(Sender: TObject);
    function SendWallpaperCommand(const Message:UTF8String):Boolean;
    procedure WallpaperMessageReceived(const AMessage: UTF8String);
    procedure ApplyWallpaperMessage(const AMessage: string);
    procedure RestoreWallpaper;
    procedure RestoreFontSmoothing;
    procedure GrayscaleFontsChanged(Sender:TObject);
    procedure GrayscaleFontsLabelClicked(Sender:TObject);
    procedure AlwaysAdministratorChanged(Sender: TObject);
    procedure AlwaysAdministratorLabelClicked(Sender: TObject);
    procedure FilesClicked(Sender: TObject);
    procedure FileMessageReceived(const AMessage: UTF8String);
    procedure FilePriority(Foreground:Boolean);
    procedure FileActivity(const AMessage: UTF8String);
    function SendFilePacket(const AMessage: UTF8String): Boolean;
    procedure SettingsIconPaint(Sender: TObject);
    procedure SettingsIconEnter(Sender: TObject);
    procedure SettingsIconLeave(Sender: TObject);
    procedure SettingsMenuDrawItem(Control: TWinControl; Index: Integer; ARect: TRect; State: TOwnerDrawState);
    procedure GuiResized(Sender: TObject);
    procedure DisconnectAssistantSession(Sender: TObject);
    procedure RemoteSessionDisconnectRequested(ASender: TObject);
    procedure StartListening(Sender: TObject);
    procedure RotateOneTimePassword(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FormTextTyped(Sender: TObject; var UTF8Key: TUTF8Char);
    function KeystrokeTravelsAsText(AKey: Word;
      AShift: TShiftState): Boolean;
    procedure ImageRemoteScreenMouseDown(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteScreenMouseMove(Sender: TObject;
      Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteScreenMouseUp(Sender: TObject;
      Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ImageRemoteScreenMouseWheel(Sender: TObject;
      Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
      var Handled: Boolean);
    procedure TimerUiTimer(Sender: TObject);
  {$IFDEF LETSASSIST_TEST_ACCESS}
  public
  {$ELSE}
  private
  {$ENDIF}
    FCodecSelection:TSessionCodecSelection;
    FPendingCodecMessages:LongInt;
    FVideoQuality:TSessionVideoQuality;
    FPendingVideoQualityMessages: LongInt;
    FFontSmoothing: TFontSmoothingGuard;
    FFontRestoreRetry: QWord;
    FWallpaper: TSessionWallpaperReceiver;
    FWallpaperRequest: TSessionWallpaperRequest;
    FPendingWallpaperMessages: LongInt;
    FCapture: IScreenCapture;
    FListeningPort: Word;
    FConsentExpiryTick: QWord;
    FDeviceId: string;
    FDeviceKeyIdentity: string;
    FEmergencyHotkeyRegistered: Boolean;
    FNextPingTick: QWord;
    FInputInjector: IRemoteInputInjector;
    FWindowsInputInjector: TWindowsRemoteInputInjector;
    FLastAuthenticationFailureCount: Cardinal;
    FLastPointerTick: QWord;
    FLastLocalCursorState: TRemoteCursorState;
    FLocalCursorInitialized: Boolean;
    FLocalCursorPresentationLogged: Boolean;
    FClipboard:TSessionClipboard;
    FProcessResourceSnapshot: TProcessResourceSnapshot;
    FProcessResourceSnapshotValid: Boolean;
    FCrypto: TOpaqueCryptoLibrary;
    FQueue: TUiEventQueue;
    FRemoteFrameBuffer: TLatestDecodedVideoFrame;
    FRemoteFrameFanout: TDecodedVideoFrameFanout;
    FRemoteAcceleratedPresentationLogged: Boolean;
    FRemotePresenterResizeCountLogged: QWord;
    FRemotePresenterTargetRebindsLogged: QWord;
    FRemotePresentationFailureLogged: Boolean;
    FRemoteFirstFrameLogged: Boolean;
    FGuiComboLayout: TEditableComboLayout;
    FGuiUpdating: Boolean;
    FConnectButton: TButton;
    FConnectTitle: TLabel;
    FCopyBothLabel: TLabel;
    FCrashLogger: TFileLogger;
    { The same lines, kept for the other machine while a session wants them.
      Every log call goes through this; the file underneath still gets
      everything first. }
    FLogShare: TLetsAssistLogShare;
    FLogArchive: TSessionDiagnostics;
    FDiagnosticControls:TDiagnosticSharingControls;
    FCloseAfterArchive: Boolean;
    { When the next batch may go. A session's log must never be the thing
      competing with the screen for a slow uplink. }
    FLogSendTick: QWord;
    FDeferredLogBatch: UTF8String;
    FPeerLogPath: string;
    { This session's peer lines, kept for the merged file. The file beside
      them survives a crash; this survives a session. }
    FPeerLines: TStringList;
    { How far the peer's clock is behind this one, in milliseconds, and
      whether it was ever measured. The smallest difference seen is the one
      kept: it is the one least inflated by a batch that waited. }
    FPeerOffsetMs: Int64;
    FPeerOffsetMeasured: Boolean;
    FPeerLogLock: TRTLCriticalSection;
    FDiagnostics: TLetsAssistDiagnosticsForm;
    FHomePanel: TPanel;
    FRendezvousLedPainter, FLanPeerLedPainter: TSmoothStatusLed;
    FSettings: TLetsAssistSettingsPanel;
    FMyIdEdit: TEdit;
    FMyPasswordEdit: TEdit;
    FReceiveTitle: TLabel;
    FRemoteIdEdit: TComboBox;
    FSettingsButton: TSpeedButton;
    FSettingsIconHovered: Boolean;
    FThemePoll: QWord;
    FThemeMode: Integer;
    FNetworkAvailability: TNetworkAvailabilityMonitor;
    FIdentityDial:TIdentityDial;
    FLanCertificatePin:string;
    FShellStatusLabel: TLabel;
    FRemoteCursorAvailable: Boolean;
    FRemoteCursorState: TRemoteCursorState;
    FRemoteCursorOverlay: TWindowsRemoteCursorOverlay;
    FRemoteFrameSink: IDecodedVideoFrameSink;
    FRemotePresenterSink: IDecodedVideoFrameSink;
    FRemoteInputCapture: Boolean;
    FRemoteSessionForm: TRemoteSessionForm;
    FSession: TSessionController;
    FAutomaticFlow: TAutomaticSessionFlow;
    FLifecycle:TSessionLifecycle;
    FSessionRole: TUiSessionRole;
    FSessionState: TSessionState;
    FMonitorSelection:TCaptureMonitorSelection;
    { Which side of Shift, Control and Alt is currently held, resolved when
      the key went down. Zero when nothing is held. }
    FHeldModifierSide: array[0..2] of Word;
    { True while the capture is being pointed at a screen. Rebuilding the list
      sets the selected index, which is indistinguishable from a person
      choosing, and without this the two would call each other. }
    FResolution:TSessionScreenResolution;
    FResolutionMenu:TSessionResolutionMenu;
    FPendingResolutionMessages:LongInt;
    FSelectedCaptureRegion: TCaptureRegion;
    FAutomaticListening: Boolean;
    FIdentityStorePath: string;
    FInternetControl:TInternetController;
    FPasswordEntry:TPasswordEntry;
    FAdmissionThrottle:TAuthenticationThrottle;
    FFileEpoch,FPendingFileMessages:LongInt;
    FSessionShellStatus:string;
    FShellStatusHoldTick:QWord;
    { Native HTTP client for the explicit Settings token check. Internet
      sessions own independent clients in their shared workers. }
    FNetBirdHttp: IHttpClient;
    FNetBirdCheck: TNetBirdCheckTask;
    FLocalName: UTF8String;
    FRendezvousIdentityTask: TRendezvousIdentityTask;
    FSessionRendezvous:string;
    FProxyApply: TProxyApplyState;
    FRetiringThreads: TRetiringThreads;
    FBackgroundClosing: Boolean;
    FElevated: Boolean;
    FElevationKnown: Boolean;
    FElevationBusy: Boolean;
    FElevationClosing: Boolean;
    FElevationRestart: TElevationRestart;
    FRestoreAfterCleanup: Boolean;
    FRendezvousSigningSecret: TBytes;
    FNextAutomaticListenTick: QWord;
    FSessionIndicator: TWindowsSessionIndicator;
    FTemporaryPassword: string;
    FTransport: TMsQuicTransportWindows;
    FVideoCaptureSink: ICaptureFrameSink;
    FVideoCaptureWorker: TCaptureWorker;
    FVideoBackpressureSink: TBackpressureVideoFrameSink;
    FVideoBitrateController: TVideoBitrateAdaptationController;
    FVideoAdaptation:TVideoSenderAdaptationState;
    FVideoChangeSink: TDesktopChangeVideoFrameSink;
    FVideoConfigurationSink: IVideoEncoderConfigurationSink;
    FVideoAsyncDecoder: TAsyncVideoDecoder;
    FVideoDecoderNameLogged: string;
    FVideoBackendPolicy: TVideoBackendPolicy;
    FFFmpegH264Profiles, FMftH264Profiles: Byte;
    FVideoDecoder: IVideoDecoder;
    FVideoEncoder: IVideoEncoder;
    FVideoFallbackEncoder: TFallbackVideoEncoder;
    FVideoLatestFrameEncoder: TLatestFrameVideoEncoder;
    FVideoCaptureBackendNameLogged: string;
    FVideoEncoderNameLogged: string;
    FVideoEncodingPipeline: TAdaptiveVideoEncodingPipeline;
    FVideoFramer: IEncodedVideoPacketSink;
    FVideoFramerObject: TVideoPacketFramer;
    FVideoFirstFrameLogged: Boolean;
    { Whether the reason this video session is ending has already been said.

      Set by whoever saw the worker fail and is about to take the session
      down, so that the tearing-down itself does not report the same fault a
      second time. }
    FVideoFailureReported: Boolean;
    FVideoNoOutputFallbackRequestTick: QWord;
    FVideoNoOutputFallbackRequested: Boolean;
    FVideoReceivePipeline: TSessionVideoReceivePipeline;
    FVideoReceiverControl: TSessionVideoReceiverControl;
    FVideoResolutionController: TVideoResolutionAdaptationController;
    FVideoLastPresenterFramesPresented: QWord;
    FVideoLastPresenterFramesQueued: QWord;
    FVideoLastUiTimerTick: QWord;
    FVideoMaximumUiTimerGapMilliseconds: QWord;
    FVideoStartTick: QWord;
    FNextVideoTelemetryTick: QWord;
    FNextVideoSenderActivityTick: QWord;
    FVideoLastCpuPercentTenths: Word;
    { Which rule last said the machine being helped is under pressure, and how
      often each of them has said it this session.

      The level alone was all the log carried, and it was not enough: nine
      conditions over five measurements can reach the same answer, and the
      0.3.179 session reported pressure in ten samples of thirteen while the
      network measurement stayed clear throughout. Which of the nine is
      speaking decides whether a threshold is wrong or the machine really is
      struggling, and it cannot be worked out afterwards from the answer. }
    FVideoLastReceiverCongestionReason: TVideoReceiverCongestionReason;
    FVideoReceiverCongestionReasonCounts:
      array[TVideoReceiverCongestionReason] of QWord;
    { Key frames counted at the previous sample, so the periodic line can say
      how many arrived in between and they can be lined up against the drops
      reported in the line above it. }
    FVideoLastKeyFramesProduced: QWord;
    { The pressure tally as it was last written. It changes rarely, so it
      goes out when it changes rather than every five seconds repeating
      itself. }
    FVideoReasonTallyLogged: string;
    FNextVideoFlowTelemetryTick: QWord;
    FVideoSubmissionLogged: Boolean;
    FVideoWireSink: IVideoWireSink;
    function SelectedVideoProfileConfiguration: TVideoProfileConfiguration;
    function EnumerateCaptureDisplays:TCaptureDisplayList;
    procedure ApplyCaptureDisplay(const Display:TCaptureDisplayInfo);
    function CaptureIsActive:Boolean;
    procedure ConfigureSelectedMonitor;
    procedure MonitorSelectionChanged(Sender: TObject);
    procedure PopulateMonitorList;
    procedure SelectRememberedDisplay;
    procedure ClearCopiedPassword(AOnlyIfExpired: Boolean);
    procedure DrainUiEvents;
    procedure EmergencyStopControl;
    function MapVirtualKeyToHid(AKey: Word; AIsPress: Boolean;
      out AUsageId: Word): Boolean;
    function NormalizeRemotePoint(Sender: TObject; X, Y: Integer;
      out ANormalizedX, ANormalizedY: Word): Boolean;
    procedure LogRemoteInputPrivilegeBoundary;
    procedure RecordSecurityEvent(AEvent: TSecurityAuditEvent);
    procedure RemoteSessionInputCaptureLost(Sender: TObject);
    procedure ResetProcessResourceTelemetry;
    function ReceiverPresentationFeedback:TVideoPresentationFeedback;
    procedure SendPointerButton(AButton: TMouseButton;
      AAction: TRemoteInputAction);
    procedure SendPing;
    procedure BuildMainShell;
    function CanRestartElevated: Boolean;
    procedure UpdateElevationBanner;
    procedure ElevationClicked(Sender: TObject);
    procedure ArrangeSettingsAndDiagnostics;
    procedure PollLanIdentity;
    procedure BeginPublicIdDial(const Target:string);
    procedure ConnectClicked(ASender: TObject);
    function ConnectionAvailability:TConnectionAvailability;
    function ConnectionAction(AAction:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
    procedure PollInternet;
    procedure ResumePublicReceiver;
    procedure InternetLog(const AText:string);
    procedure InternetStatus(const AText:string;Hold:Boolean);
    procedure InternetConnect(const Host:string;Port:Word;Overlay:Boolean);
    procedure InternetEnded(Dialed:Boolean);
    procedure InternetIdentityLost;
    procedure RetryTarget(const Target:string);
    procedure SubmitPassword(const Value:string);
    procedure CancelPassword;
    function SessionResources:TSessionResources;
    procedure CopyBothClicked(ASender: TObject);
    procedure UpdateConnectionLeds;
    procedure ThemeChanged(Sender: TObject);
    procedure ThemeCaptionClicked(Sender: TObject);
    procedure RefreshApplicationTheme;
    procedure SettingsClicked(ASender: TObject);
    procedure RememberRemoteTarget(const Target: string);
    procedure ShowHomePage;
    procedure ShowDiagnosticsClicked(ASender: TObject);
    procedure StartListeningAutomatically;
    procedure MaintainAutomaticListening;
    { Asks the rendezvous for the nine-digit identity, without waiting for it. }
    procedure StartRendezvousIdentity(const ASigningSecret: TBytes);

    { Joining the private network, and the waiting that follows. }

    function QualityMonitorNetBird: string;
    function QualityMonitorProxy:string;

    { Minting a session's keys from the personal access token, and taking them
      back out of the account afterwards. }
    function NetBirdHttp: IHttpClient;

    procedure VerifyTokenRequested(ASender: TObject);
    procedure CollectTokenVerification;
    procedure HoldShellStatus(const AText: string);
    procedure RestoreMainWindow;
    procedure ReturnToBeingReachable;
    procedure ReportRendezvousPresence;

    procedure RestoreShellStatus;
    procedure CollectRendezvousIdentity;
    { Being reachable by identity, and reaching a machine by one. }
    function StartRendezvousPresence(ARole: TRendezvousRole;
      const AIdentity: string): Boolean;
    procedure StopRendezvousPresence;
    procedure RelaysSaving(Sender:TObject);
    procedure RelaysSaved(Sender:TObject);
    procedure ProxySaving(Sender:TObject);
    procedure ProxySaved(Sender:TObject);
    procedure ApplyPendingProxy;
    procedure LogProxyConfiguration;

    procedure UpdateShellStatus(const AText: string);
    function PasswordPromptStillValid:Boolean;
    procedure PromptForTemporaryPassword;
    procedure RenderLatestRemoteFrame;
    procedure HandleUnhandledException(ASender: TObject; AException: Exception);
    procedure SendLocalCursorState;
    procedure UpdateRemoteControlCursorOverlay;
    procedure UpdateSessionIndicator;
    procedure ToggleControlFromBanner(Sender:TObject);
    procedure StartVideoReceive;
    function SenderVideoParts:TVideoSenderParts;
    procedure StartVideoSend;
    function SessionVideoCodec: TVideoCodec;
    procedure StopVideoSession(AGraceful: Boolean);
    procedure LifecycleAction(AAction:TSessionLifecycleAction;const T:TSessionTransition);
    procedure LifecycleFailure(const Detail:string);
    procedure LifecycleStartFailure(const Detail:string);
    procedure UpdateButtons;
  protected
    procedure DoAutoAdjustLayout(const AMode: TLayoutAdjustmentPolicy;
      const AXProportion, AYProportion: Double); override;
    procedure WndProc(var TheMessage: TLMessage); override;
  public
    procedure Log(ALevel: TLogLevel; const AMessage: string);
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure SessionClipboardTextReceived(const AText: UTF8String);
    procedure SessionLogLinesReceived(const ALines: UTF8String);
    procedure StopDesktopForDiagnostics;
    procedure TickLogArchive;
    procedure ArchiveCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure CloseAfterArchive(Data: PtrInt);
    function BeginArchiveDisconnect: Boolean;
    procedure FlushPendingLogLines;
    procedure NoteReceiverCongestion(const AFeedback: TVideoReceiverFeedback);
    { The two measurements, written with the rest of the periodic telemetry
      because that is what reaches the other machine. }
    procedure LogVideoMeasurements(
      const AEncoding: TVideoEncodingStatistics;
      const ABackpressure: TVideoBackpressureStatistics);
    procedure FinalizeDiagnosticLogs;
    procedure SweepOldMergedLogs;
    procedure SessionRemoteCursorStateReceived(
      const AState: TRemoteCursorState);
    procedure SessionVideoReceiverFeedbackReceived(
      const AFeedback: TVideoReceiverFeedback);
    procedure SessionVideoSenderActivityReceived(
      const AActivity: TVideoSenderActivity);
  end;

var
  LetsAssistMainForm: TLetsAssistMainForm;

implementation

uses WindowsBannerText, WindowsBannerLabel;

{$R *.lfm}

const
  CONSENT_TIMEOUT_MS = 60 * 1000;
  { How long a path is given to settle before it is written down unsettled.

    A path that never settles is itself worth knowing - and worth not
    confusing with one that did, which is why the line says which it is. }
  OVERLAY_PATH_SETTLE_TIMEOUT_MS = 30 * 1000;
  { How often the assisted machine may hand a batch of its log to the
    technician. Its ordinary output is far below one batch a second, so in
    practice a line goes as it is written; a backfill is spread out rather
    than arriving in front of a video frame. }
  LOG_SEND_INTERVAL_MS = 1000;
  { What the merged file may hold from the other machine. A session that
    somehow produced more than this has a problem the merged file will not
    help with. }
  PEER_LINE_LIMIT = 50000;

  { Bootstrap watermarks only. They are replaced by the latency-derived budget
    (VideoQueueBudgetForBitrate) as soon as the profile bitrate is known, and
    rescaled again on every bitrate adaptation. }
  REMOTE_VIDEO_MAXIMUM_UNACKNOWLEDGED_BYTES = 512 * 1024;
  REMOTE_VIDEO_CONGESTION_CLEAR_BYTES = 128 * 1024;
  REMOTE_VIDEO_CONGESTION_ELEVATED_BYTES = 384 * 1024;
  REMOTE_VIDEO_CONGESTION_SEVERE_BYTES = 768 * 1024;
  REMOTE_VIDEO_MAXIMUM_UNCHANGED_SILENCE_MS = 0;
  { The receiver feedback is a control signal, not telemetry: at the 5 second
    telemetry cadence the sender reacts a whole bitrate step behind whatever
    the receiver is actually experiencing. }
  { Hardware MFTs can take several asynchronous submissions before their
    first output while the D3D11 converter/device is warming up. }
  VIDEO_ENCODER_NO_OUTPUT_PRIMARY_FRAME_LIMIT = 45;
  VIDEO_ENCODER_NO_OUTPUT_FALLBACK_GRACE_MS = 5000;
  EMERGENCY_HOTKEY_ID = $4C41;
  EMERGENCY_HOTKEY_MODIFIERS = $0001 or $0002 or $0004 or $4000;
  EMERGENCY_HOTKEY_VIRTUAL_KEY = $7B;

function ClampToWord(AValue: QWord): Word;
begin
  if AValue > High(Word) then
    Result := High(Word)
  else
    Result := Word(AValue);
end;

destructor TUiEvent.Destroy;
begin
  if Length(ClipboardText) > 0 then
  begin
    UniqueString(ClipboardText);
    FillChar(ClipboardText[1], Length(ClipboardText), 0);
    ClipboardText := '';
  end;
  inherited Destroy;
end;

constructor TUiEventQueue.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FItems := TList.Create;
end;

destructor TUiEventQueue.Destroy;
var
  Index: Integer;
begin
  EnterCriticalSection(FLock);
  try
    for Index := 0 to FItems.Count - 1 do
      TObject(FItems[Index]).Free;
    FItems.Free;
  finally
    LeaveCriticalSection(FLock);
  end;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TUiEventQueue.Enqueue(AEvent: TUiEvent);
begin
  EnterCriticalSection(FLock);
  try
    FItems.Add(AEvent);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TUiEventQueue.Dequeue: TUiEvent;
begin
  EnterCriticalSection(FLock);
  try
    if FItems.Count = 0 then
      Exit(nil);
    Result := TUiEvent(FItems[0]);
    FItems.Delete(0);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TLetsAssistMainForm.FormCreate(Sender: TObject);
var
  CryptoLibraryName: string;
  IdentityDirectory: string;
  Identity: TDeviceIdentity;
  IdentityStore: TFileDeviceIdentityStore;
  SigningPublic: TBytes;
  SigningSecret: TBytes;
  InputSender: IWindowsInputSender;
  LibraryName: string;
  LocalName: UTF8String;
  HevcCapabilities: Cardinal;
  MftProbe: TWindowsMediaFoundationH264Encoder;
  MftProbeError: string;
  EncodeProfiles,DecodeProfiles:TVideoCodecProfiles;
  DeviceCredential: IMsQuicCredentialSource;
  PlatformCompatibility: TWindowsCompatibility;
  HardwareEncoderCount: DWORD;
  HardwareEncoderActivatedCount: DWORD;
  HardwareEncoderAsyncCount: DWORD;
  HardwareEncoderEventDrivenCount: DWORD;
  HardwareEncoderError: string;
begin
  FInternetControl:=TInternetController.Create;
  FInternetControl.OnLog:=@InternetLog;FInternetControl.OnStatus:=@InternetStatus;
  FInternetControl.OnPassword:=@PromptForTemporaryPassword;FInternetControl.OnConnect:=@InternetConnect;
  FInternetControl.OnIdentityLost:=@InternetIdentityLost;
  FInternetControl.OnEnded:=@InternetEnded;FInternetControl.OnRetryTarget:=@RetryTarget;
  FPasswordEntry:=TPasswordEntry.Create(Self,True,@PasswordPromptStillValid,@SubmitPassword,@CancelPassword,@HoldShellStatus);
  FQueue := TUiEventQueue.Create;
  FAutomaticFlow := TAutomaticSessionFlow.Create(Self);
  FLifecycle:=TSessionLifecycle.Create(@LifecycleAction,@LifecycleFailure,@LifecycleStartFailure);
  FIdentityDial := TIdentityDial.Create(Self);
  FRetiringThreads := TRetiringThreads.Create;
  { The admission runs outside the session and therefore outside the session's
    own throttle. Without one of its own, the rendezvous would be a place to
    guess passwords at full speed from anywhere in the world, which is a good
    deal worse than guessing them over a connection that has to be made
    first. }
  FAdmissionThrottle := TAuthenticationThrottle.Create;
  FRemoteFrameBuffer := TLatestDecodedVideoFrame.Create;
  FRemoteFrameFanout := TDecodedVideoFrameFanout.Create(FRemoteFrameBuffer);
  FRemoteFrameSink := FRemoteFrameFanout;
  { The two directories, made before anything wants to write in them.

    Both may fail and neither failure is fatal. A machine where the data
    directory cannot be created is a machine where the logger will quietly
    write nothing, which is what it already does when a write fails: a
    session that could not start because a log directory was unwritable would
    cost the whole point of the application. }
  EnsureDirectory(LetsAssistDataDirectory);
  EnsureDirectory(LetsAssistLogDirectory);
  { Every log line also goes to a file, flushed line by line, because the memo
    that normally holds them dies with the process. The 0.3.102 and 0.3.103
    assistant crashes left no record at all: the only evidence was a fragment
    read off the screen before the window closed. }
  FCrashLogger := TFileLogger.Create(NewApplicationLogPath);
  { Wrapped from the first line, not from the first session.

    What is worth reading about a session that went wrong happens before the
    session exists: the password being proved, a key being minted, the overlay
    coming up, a dial nobody answered. Collecting only once a session is ready
    would keep exactly the part nobody needs. So the copy is kept from launch,
    in a bounded ring, and a session that becomes ready finds the history
    already there and sends it as its first batches.

    Nothing leaves this machine until a session is ready and consent has been
    given. Until then it is a quarter of a megabyte of local memory. }
  InitCriticalSection(FPeerLogLock);
  FPeerLogPath := PeerLogPath;
  FPeerLines := TStringList.Create;
  OnCloseQuery := @ArchiveCloseQuery;
  FLogShare := TLetsAssistLogShare.Create(FCrashLogger);
  FLogShare.StartSharing(llInfo);
  Application.OnException := @HandleUnhandledException;
  { Covers what OnException cannot: a worker thread that raises, and a runtime
    error, which is not an exception and has no console to print to here. }
  InstallLastResortLogging(FLogShare);
  { And one layer below that: a structured exception no handler claimed, which
    is what the assisted peer has been dying of past all the others. }
  InstallWindowsFaultReport(FLogShare);
  { Said once at every launch, because there is nothing in the window that
    says it. The files used to be beside the executable, where somebody
    looking for them would find them by accident; they are now somewhere
    nobody would guess, so the log has to say where. }
  Log(llInfo, 'Session logs are kept in ' + LetsAssistLogDirectory);
  EnableUnifiedSettings(LetsAssistDataDirectory);
  try InitializeProxySettings(LetsAssistDataDirectory + 'proxy-v1.txt');
  except on E: Exception do
  begin
    Windows.SetEnvironmentVariableW('LETSASSIST_PAC_URL', '');
    Windows.SetEnvironmentVariableW('LETSASSIST_PROXY_ERROR', PWideChar(UTF8Decode(E.Message)));
    Windows.SetEnvironmentVariableW('LETSASSIST_HTTP_PROXY', 'invalid-proxy-configuration');
    Log(llError, 'Proxy settings require attention in Settings > Proxy: ' + E.Message);
  end; end;
  try FWallpaper := TSessionWallpaperReceiver.Create(
    TDesktopWallpaperGuard.Create(LetsAssistDataDirectory),@Log);
  except on E: Exception do Log(llWarning, 'Wallpaper recovery unavailable: ' + E.Message); end;
  try FFontSmoothing:=TFontSmoothingGuard.Create(LetsAssistDataDirectory);
  except on E:Exception do Log(llWarning,'Font smoothing recovery unavailable: '+E.Message);end;
  RestoreFontSmoothing;
  SweepOldMergedLogs;
  if AnotherInstanceIsRunning then
    Log(llWarning, 'Another copy of LetsAssist is already running for this ' +
      'user; they will fight over the listening port and a stale one keeps ' +
      'its own session indicator on screen');
  FRemoteCursorOverlay := TWindowsRemoteCursorOverlay.Create;
  FAutomaticListening := True;
  FNextAutomaticListenTick := 0;
  FSessionIndicator := TWindowsSessionIndicator.Create(Self);
  FSessionIndicator.OnControlToggleRequested:=@ToggleControlFromBanner;
  FRemoteSessionForm := TRemoteSessionForm.Create(Self);
  FRemoteSessionForm.OnDisconnectRequested := @RemoteSessionDisconnectRequested;
  FRemoteSessionForm.OnInputCaptureLost := @RemoteSessionInputCaptureLost;
  FRemoteSessionForm.OnRemoteKeyDown := @FormKeyDown;
  FRemoteSessionForm.OnRemoteKeyUp := @FormKeyUp;
  FRemoteSessionForm.OnRemoteTextTyped := @FormTextTyped;
  { And on this window too, which is where the preview lives before the
    session gets a window of its own. }
  OnUTF8KeyPress := @FormTextTyped;
  FRemoteSessionForm.OnRemoteMouseDown := @ImageRemoteScreenMouseDown;
  FRemoteSessionForm.OnRemoteMouseMove := @ImageRemoteScreenMouseMove;
  FRemoteSessionForm.OnRemoteMouseUp := @ImageRemoteScreenMouseUp;
  FRemoteSessionForm.OnRemoteMouseWheel := @ImageRemoteScreenMouseWheel;
  FSessionRole := urNone;
  FSessionState := ssIdle;
  FListeningPort := DEFAULT_LETSASSIST_PORT;
  try
    FListeningPort := LoadListeningPort(ListeningPortSettingsPath);
  except
    on E: Exception do Log(llWarning, 'Using the default listening port: ' + E.Message);
  end;
  FVideoQuality:=TSessionVideoQuality.Create(@SendVideoQuality,@ApplyVideoProfile,@Log);
  FWallpaperRequest:=TSessionWallpaperRequest.Create(@SendWallpaperCommand,@Log);
  FMonitorSelection:=TCaptureMonitorSelection.Create(ComboMonitor,@EnumerateCaptureDisplays,
    @ApplyCaptureDisplay,@CaptureIsActive,@Log,LetsAssistDataDirectory+'display-v1.txt');
  PopulateMonitorList;
  { Between building the list and configuring the capture, so that the screen
    chosen last time is the one this run starts on rather than one it changes
    to a moment later. }
  SelectRememberedDisplay;
  ConfigureSelectedMonitor;
  { Assigned after the list has been filled and the first screen configured,
    so that filling it is not itself read as somebody choosing. }
  ComboMonitor.OnChange := @MonitorSelectionChanged;
  FDiagnostics := TLetsAssistDiagnosticsForm.Create(Self);
  MemoLog := FDiagnostics.LogMemo;
  MemoLog.Clear;
  if not FRemoteCursorOverlay.CaptureExcluded then
    Log(llWarning,
      'Assisted-screen cursor overlay could not be excluded from capture');
  if not FSessionIndicator.CaptureExcluded then
    Log(llWarning,
      'Session indicator could not be excluded from capture');
  TimerUi.Enabled := True;
  CryptoLibraryName := IncludeTrailingPathDelimiter(
    ExtractFilePath(ParamStr(0))) + 'letsassist_crypto.dll';
  try
    PlatformCompatibility := CurrentWindowsCompatibility;
    LibraryName := IncludeTrailingPathDelimiter(
      ExtractFilePath(ParamStr(0))) + WindowsMsQuicLibraryName(
      PlatformCompatibility.MsQuicBackend);
    FCrypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
    IdentityDirectory := GetEnvironmentVariable('LOCALAPPDATA');
    if IdentityDirectory = '' then
      IdentityDirectory := GetAppConfigDir(False);
    FIdentityStorePath := IncludeTrailingPathDelimiter(IdentityDirectory) +
      'LetsAssist' + DirectorySeparator + 'identity-v2.txt';
    IdentityStore := TFileDeviceIdentityStore.Create(
      FIdentityStorePath,
      IncludeTrailingPathDelimiter(IdentityDirectory) + 'LetsAssist' +
      DirectorySeparator + 'identity-v1.txt');
    try
      { The locator is still generated here because the rendezvous server does
        not exist yet; it will be assigned centrally, which is what makes it
        unique and non-enumerable. The key identity is local by design and
        stays local. }
      Identity := Default(TDeviceIdentity);
      if not IdentityStore.Load(Identity) then
        { Still generated locally, and still the number shown, because the
          application has to be usable before the rendezvous answers and on a
          machine that can never reach it. The rendezvous replaces it below if
          it will not give this one back. }
        Identity.RendezvousLocator := FCrypto.GenerateDeviceId;
      if Identity.KeyIdentity = '' then
      begin
        Identity.KeyIdentity := FCrypto.GenerateDeviceKeyIdentity;
        CreateDeviceSigningKey(FCrypto, SigningSecret, SigningPublic);
        Identity.SigningSecret := BytesToBase64(
          ProtectSecret(SigningSecret));
        IdentityStore.Save(Identity);
      end
      else if Identity.SigningSecret = '' then
      begin
        { An identity written by an older build. The rendezvous knows a
          machine only by a signing key, so one is added rather than the
          identity being replaced - the key identity and the number both
          survive. }
        CreateDeviceSigningKey(FCrypto, SigningSecret, SigningPublic);
        Identity.SigningSecret := BytesToBase64(
          ProtectSecret(SigningSecret));
        IdentityStore.Update(Identity);
        Log(llInfo, 'A signing key was added to this device identity');
      end
      else
      begin
        SigningSecret := Base64ToBytes(Identity.SigningSecret);
        if IsProtectedSecret(SigningSecret) then
          SigningSecret := UnprotectSecret(SigningSecret)
        else
        begin
          { Written in the clear by 0.3.120, the one build that stored it that
            way. Rewritten protected, in place, keeping the same key - the
            identity it claimed depends on it. }
          IdentityStore.RewrapSigningSecret(
            BytesToBase64(ProtectSecret(SigningSecret)));
          Log(llWarning, 'The device signing key was stored in the clear by ' +
            'an earlier build and has been protected in place');
        end;
      end;
      IdentityStore.Load(Identity);
      Identity.RendezvousLocator := NormalizeDeviceId(PublicIdentity(FCrypto,
        BytesToBase64(FCrypto.SigningPublicKey(SigningSecret))));
      IdentityStore.Update(Identity);
      FDeviceId := Identity.RendezvousLocator;
      FDeviceKeyIdentity := Identity.KeyIdentity;
    finally
      IdentityStore.Free;
    end;
  { Asked for only when this machine has no number.

    It used to ask at every start, to confirm the one it held. That is traffic
    for nothing: attaching to the rendezvous as this identity already proves
    the key and refreshes the claim, so a number in use never falls out of
    circulation. And it was not free - the allowance is ten requests an hour
    per address, both peers of a pair usually share one, and a morning of
    restarts spent it: the rendezvous answered "too many requests" and the
    machine fell back to a local number nobody can dial.

    A number that has been given away in the meantime is found out by
    attaching, which is refused, and asked for again then. }
    FRendezvousSigningSecret := Copy(SigningSecret);
    Log(llInfo,'Rendezvous policy: LAN ID discovery first without proxy; Nostr primary public service; ntfy backup; proxy settings honored; no Cloudflare Tunnel');
    if FDeviceId = '' then StartRendezvousIdentity(SigningSecret);
    RecordSecurityEvent(saeApplicationStarted);
    FTemporaryPassword := FCrypto.GenerateTemporaryPassword;
    if Assigned(FMyIdEdit) then
      FMyIdEdit.Text := FDeviceId;
    if Assigned(FMyPasswordEdit) then
      FMyPasswordEdit.Text := FTemporaryPassword;
    { The OpenSSL backend cannot take a Windows certificate context, so the
      credential must be exportable there; the provider owns that decision. }
    DeviceCredential := EnsureWindowsDeviceCredential(FDeviceKeyIdentity,
      PlatformCompatibility.MsQuicBackend = wqbOpenSsl);
    FTransport := TMsQuicTransportWindows.Create(Self, LibraryName,
      DeviceCredential);
    InputSender := TWindowsSendInputSender.Create;
    FWindowsInputInjector := TWindowsRemoteInputInjector.Create(InputSender);
    FInputInjector := FWindowsInputInjector;
    FWindowsInputInjector.SetTargetRegion(FSelectedCaptureRegion);
    LocalName := UTF8String(GetEnvironmentVariable('COMPUTERNAME'));
    if LocalName = '' then
      LocalName := 'LetsAssist-Windows';
    FLocalName := LocalName;
    LogProxyConfiguration;
    HevcCapabilities:=0;
    FVideoBackendPolicy:=ResolveVideoBackendPolicy(
      GetEnvironmentVariable('LETSASSIST_VIDEO_CODEC'),
      GetEnvironmentVariable('LETSASSIST_VIDEO_BACKEND'),
      GetEnvironmentVariable('LETSASSIST_VIDEO_DECODER'));
    Log(llInfo,Format('Video selection: FFmpeg encoder %s, decoder %s, forced x264 %s, HEVC probe %s',
      [BoolToStr(FVideoBackendPolicy.UseFFmpegEncoder,True),
       BoolToStr(FVideoBackendPolicy.UseFFmpegDecoder,True),
       BoolToStr(FVideoBackendPolicy.ForceSoftware,True),
       BoolToStr(FVideoBackendPolicy.ProbeHEVC,True)]));
    if FVideoBackendPolicy.ProbeHEVC then
      HevcCapabilities:=ProbeFFmpegHevc(Self);
    FSession := TSessionController.Create(FTransport, Self, LocalName,
      FCrypto, FTransport, FInputInjector, FTransport,
      (HevcCapabilities and 1)<>0,(HevcCapabilities and 6)<>0,FTransport);
    EncodeProfiles:=[];DecodeProfiles:=[vcpH264Hardware,vcpH264Software];
    if (HevcCapabilities and 6)<>0 then DecodeProfiles:=DecodeProfiles+[vcpHevcHardware,vcpHevcSoftware];
    if FVideoBackendPolicy.UseFFmpegEncoder then begin
      FFFmpegH264Profiles:=ProbeFFmpegH264Profiles(Self);
      if not FVideoBackendPolicy.ForceSoftware and ((FFFmpegH264Profiles and 1)<>0) then Include(EncodeProfiles,vcpH264Hardware);
      if (FFFmpegH264Profiles and 2)<>0 then Include(EncodeProfiles,vcpH264Software);
      if (HevcCapabilities and 1)<>0 then Include(EncodeProfiles,vcpHevcHardware);
    end;
    { Compatibility encoders remain selectable without FFmpeg. Keep hardware
      and software groups separate: an explicit hardware choice never silently
      selects x264 or the software MFT. These probes do not capture the desktop. }
    if not FVideoBackendPolicy.ForceSoftware then
    begin
      MftProbe := TWindowsMediaFoundationHardwareH264Encoder.Create;
      try
        if MftProbe.ProbeAvailability(MftProbeError) then
        begin
          FMftH264Profiles := FMftH264Profiles or 1;
          Include(EncodeProfiles, vcpH264Hardware);
        end
        else Log(llInfo, 'Codec catalog: MFT hardware H.264 unavailable: ' + MftProbeError);
      finally MftProbe.Free; end;
      MftProbe := TWindowsMediaFoundationH264Encoder.Create;
      try
        if MftProbe.ProbeAvailability(MftProbeError) then
        begin
          FMftH264Profiles := FMftH264Profiles or 2;
          Include(EncodeProfiles, vcpH264Software);
        end
        else Log(llInfo, 'Codec catalog: MFT software H.264 unavailable: ' + MftProbeError);
      finally MftProbe.Free; end;
    end;
    FSession.ConfigureCodecSelection(EncodeProfiles,DecodeProfiles,
      PreferH264OnWindows(PlatformCompatibility.MajorVersion,PlatformCompatibility.BuildNumber));
    FCodecSelection:=TSessionCodecSelection.Create(@SendCodecCommand,@ApplyCodecSelection,
      @QueryCodecSelection,@CodecSelectionChanged,@Log);
    FSession.OnVideoCodecMessage:=@CodecMessageReceived;
    FClipboard := TSessionClipboard.Create(TWindowsTextClipboard.Create,
      @FSession.SendClipboardText, Self);
    FLogArchive := TSessionDiagnostics.Create(FSession, FCrashLogger,
      LetsAssistDataDirectory + 'LogArchive', LetsAssistLogDirectory, @StopDesktopForDiagnostics, @Log);
    FSession.SetObserver(Self);
    FFiles := TFileTransferForm.Create(Self);
    FFiles.OnSendPacket := @SendFilePacket;
    FFiles.OnActivity := @FileActivity;
    FFiles.OnPriority := @FilePriority;
    FSession.OnVideoQualityMessage := @VideoQualityMessageReceived;
    FResolution:=TSessionScreenResolution.Create(@FSession.SendScreenResolutionMessage,@ApplyScreenResolution,@Log);
    FSession.OnScreenResolutionMessage:=@ScreenResolutionMessageReceived;
    FSession.ScreenResolutionReceiveSupported:=True;
    FResolutionMenu:=TSessionResolutionMenu.Create(FRemoteSessionForm,FRemoteSessionForm.ScreenResolutionMenu,FResolution);
    FRemoteSessionForm.DisplayMenu.OnPopup:=@FResolutionMenu.MenuOpening;
    FRemoteSessionForm.DisplayMenu.OnClose:=@FResolutionMenu.MenuClosed;
    FRemoteSessionForm.QualityItem.OnClick := @VideoQualityClicked;
    FRemoteSessionForm.BalancedItem.OnClick := @VideoQualityClicked;
    FRemoteSessionForm.DataSaverItem.OnClick := @VideoQualityClicked;
    FSession.OnWallpaperMessage := @WallpaperMessageReceived;
    FRemoteSessionForm.HideWallpaperItem.OnClick := @WallpaperClicked;
    FSession.OnFileMessage := @FileMessageReceived;
    FRemoteSessionForm.ButtonFiles.OnClick := @FilesClicked;
    FEmergencyHotkeyRegistered := RegisterHotKey(Handle,
      EMERGENCY_HOTKEY_ID, EMERGENCY_HOTKEY_MODIFIERS,
      EMERGENCY_HOTKEY_VIRTUAL_KEY);
    if FEmergencyHotkeyRegistered then
      Log(llInfo, 'Emergency control hotkey registered: Ctrl+Alt+Shift+F12')
    else
      Log(llWarning,
        'Emergency control hotkey unavailable: Ctrl+Alt+Shift+F12');
    Log(llInfo,
      'LetsAssist ' + LETSASSIST_VERSION +
      ' ready');
    Log(llInfo, Format('Windows display session: %s',
      [WindowsDisplaySessionKindName]));
    Log(llInfo, Format('Windows build %d; MsQuic/%s TLS backend selected',
      [PlatformCompatibility.BuildNumber, WindowsMsQuicBackendName(
      PlatformCompatibility.MsQuicBackend)]));
    if TryProbeHardwareH264Encoders(HardwareEncoderCount,
      HardwareEncoderActivatedCount, HardwareEncoderAsyncCount,
      HardwareEncoderEventDrivenCount,
      HardwareEncoderError) then
    begin
      if HardwareEncoderCount > 0 then
        Log(llInfo, Format(
          'Media Foundation hardware H.264 capability: %d detected, %d activated, %d asynchronous, %d event-driven; hardware preferred with automatic software fallback',
          [HardwareEncoderCount, HardwareEncoderActivatedCount,
          HardwareEncoderAsyncCount, HardwareEncoderEventDrivenCount]))
      else
        Log(llInfo,
          'Media Foundation hardware H.264 capability: none detected; software encoder fallback selected');
    end
    else
      Log(llWarning,
        'Media Foundation hardware H.264 capability: discovery unavailable (' +
        HardwareEncoderError + '); software encoder fallback selected');
    Log(llInfo,
      'Persistent local device ID loaded; temporary password generated for this run');
    if DeviceCredential.WasCreated then
      Log(llInfo, 'Persistent TLS credential created automatically (' +
        DeviceCredential.Describe + ')')
    else
      Log(llInfo, 'Persistent TLS credential loaded automatically (' +
        DeviceCredential.Describe + ')');
  except
    on E: Exception do
      Log(llError, E.Message);
  end;
  BuildMainShell;
  if Assigned(FCrypto) and Assigned(DeviceCredential) and (Length(FRendezvousSigningSecret)>0) then
    FNetworkAvailability := TNetworkAvailabilityMonitor.Create(FCrypto,
      TLetsAssistDeviceSigner.Create(FCrypto,FRendezvousSigningSecret),DeviceCredential.Sha256Fingerprint)
  else FNetworkAvailability := TNetworkAvailabilityMonitor.Create;
  Log(llInfo, Format('Main window: %dx%d at %d dpi (%d%% scaling)',
    [ClientWidth, ClientHeight, Screen.PixelsPerInch,
    MulDiv(Screen.PixelsPerInch, 100, 96)]));
  ArrangeSettingsAndDiagnostics;
  FMyIdEdit.Text := FDeviceId;
  FMyPasswordEdit.Text := FTemporaryPassword;
  UpdateButtons;
  StartListeningAutomatically;
  if (FDeviceId<>'') and not StartRendezvousPresence(rrReceiver,DigitsOnly(FDeviceId)) then
    Log(llWarning,'This machine could not attach to the rendezvous and cannot be reached by its number until it does');
  ActiveControl := FRemoteIdEdit;
end;

procedure TLetsAssistMainForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FIdentityDial);
  FreeAndNil(FNetworkAvailability);
  FBackgroundClosing := True;
  FreeAndNil(FGuiComboLayout);
  Application.RemoveAsyncCalls(Self);
  TimerUi.Enabled := False;
  FreeAndNil(FInternetControl);FreeAndNil(FPasswordEntry);
  if Assigned(FRendezvousIdentityTask) then
  begin
    FRendezvousIdentityTask.Cancel;
    FRetiringThreads.Add(FRendezvousIdentityTask);
    FRendezvousIdentityTask := nil;
  end;
  { All signers borrow FCrypto. Join even on nonstandard destruction paths. }
  FreeAndNil(FRetiringThreads);
  StopVideoSession(False);
  FreeAndNil(FFontSmoothing);
  FreeAndNil(FWallpaper);
  FreeAndNil(FRemoteSessionForm);
  FreeAndNil(FRemoteCursorOverlay);
  FreeAndNil(FSessionIndicator);
  FreeAndNil(FClipboard);
  if Assigned(FSession) then FSession.OnVideoCodecMessage:=nil;
  FreeAndNil(FCodecSelection);
  FreeAndNil(FVideoQuality);
  if Assigned(FSession) then FSession.OnScreenResolutionMessage:=nil;
  FreeAndNil(FResolution);
  FResolutionMenu:=nil;
  FreeAndNil(FWallpaperRequest);
  FreeAndNil(FMonitorSelection);
  if FSessionState = ssReady then
    RecordSecurityEvent(saeSessionClosed);
  RecordSecurityEvent(saeApplicationStopped);
  if FEmergencyHotkeyRegistered then
  begin
    UnregisterHotKey(Handle, EMERGENCY_HOTKEY_ID);
    FEmergencyHotkeyRegistered := False;
  end;
  if Assigned(FSession) then
    FSession.SetObserver(nil);
  if Assigned(FSession) then FSession.OnVideoQualityMessage := nil;
  if Assigned(FSession) then FSession.OnWallpaperMessage := nil;
  if Assigned(FSession) then FSession.OnFileMessage := nil;
  FreeAndNil(FFiles);
  FreeAndNil(FAutomaticFlow);
  FreeAndNil(FLifecycle);
  FreeAndNil(FDiagnosticControls);
  FreeAndNil(FSession);
  FInputInjector := nil;
  FWindowsInputInjector := nil;
  FreeAndNil(FTransport);
  SecureClearString(FTemporaryPassword);
  { Preserve the received snapshot if the session was still closing.
    An archive already finalized is inactive and is not exported twice. }
  FinalizeDiagnosticLogs;
  if Assigned(FLogShare) then
  begin
    FLogShare.StopSharing;
    FreeAndNil(FLogShare);
  end;
  FreeAndNil(FLogArchive);
  FreeAndNil(FPeerLines);
  DoneCriticalSection(FPeerLogLock);
  if Assigned(FNetBirdCheck) then
  begin
    FNetBirdCheck.WaitFor;
    FreeAndNil(FNetBirdCheck);
  end;
  FNetBirdHttp := nil;
  FreeAndNil(FCrypto);
  FreeAndNil(FAdmissionThrottle);
  FCapture := nil;
  FRemoteFrameSink := nil;
  FRemoteFrameFanout := nil;
  FRemoteFrameBuffer := nil;
  InstallLastResortLogging(nil);
  FreeAndNil(FCrashLogger);
  FQueue.Free;
  if Assigned(FElevationRestart) and FElevationClosing then FElevationRestart.Accept;
  FreeAndNil(FElevationRestart);
end;

{ The screens this machine has, and the list a person chooses one from.

  What it finds is written to the log, which it did not do until a second
  monitor was attached to a machine and the answer to "does LetsAssist see
  it?" turned out to be nowhere on record. The log named the monitor that was
  selected - always the primary, because that is the default - and never how
  many there were to select from, so it looked like an answer and was not.

  One line, at every start, whatever the number. A machine with one screen is
  the ordinary case and is exactly the case where this has to say so. }
function TLetsAssistMainForm.EnumerateCaptureDisplays:TCaptureDisplayList;
begin Result:=EnumerateLclCaptureDisplays;end;
function TLetsAssistMainForm.CaptureIsActive:Boolean;
begin Result:=Assigned(FVideoCaptureWorker);end;
procedure TLetsAssistMainForm.ApplyCaptureDisplay(const Display:TCaptureDisplayInfo);
begin
  FSelectedCaptureRegion:=Display.Region;
  FCapture:=CreateWindowsScreenCaptureForRegion(FSelectedCaptureRegion,FLogShare);
  if Assigned(FWindowsInputInjector) then FWindowsInputInjector.SetTargetRegion(FSelectedCaptureRegion);
  if Assigned(FRemoteCursorOverlay) then FRemoteCursorOverlay.SetTargetRegion(FSelectedCaptureRegion);
end;
procedure TLetsAssistMainForm.PopulateMonitorList;
begin FMonitorSelection.PopulateMonitorList;end;
procedure TLetsAssistMainForm.ConfigureSelectedMonitor;
begin FMonitorSelection.ConfigureSelectedMonitor;end;
procedure TLetsAssistMainForm.SelectRememberedDisplay;
begin FMonitorSelection.SelectRememberedDisplay;end;
procedure TLetsAssistMainForm.MonitorSelectionChanged(Sender:TObject);
begin FMonitorSelection.SelectionChanged(Sender);end;

procedure TLetsAssistMainForm.ResetProcessResourceTelemetry;
begin
  FProcessResourceSnapshot := Default(TProcessResourceSnapshot);
  FProcessResourceSnapshotValid := CaptureCurrentProcessResourceSnapshot(FProcessResourceSnapshot);
end;

procedure TLetsAssistMainForm.ClearCopiedPassword(AOnlyIfExpired: Boolean);
begin
  if Assigned(FClipboard) then FClipboard.ClearCopiedPassword(AOnlyIfExpired,GetTickCount64);
end;

procedure TLetsAssistMainForm.EmergencyStopControl;
begin
  if not Assigned(FSession) then
    Exit;
  try
    if FSession.CanSendRemoteInput or FSession.CanReceiveRemoteInput then
    begin
      FRemoteInputCapture := False;
      FSession.RevokeControl('Emergency hotkey activated');
      Log(llWarning,
        'Emergency hotkey activated: remote control disabled');
    end
    else
      Log(llInfo,
        'Emergency hotkey activated: remote control was already disabled');
  except
    on E: Exception do
      Log(llError, 'Emergency control stop failed: ' + E.Message);
  end;
  UpdateButtons;
end;

procedure TLetsAssistMainForm.RecordSecurityEvent(AEvent: TSecurityAuditEvent);
begin
  Log(llInfo, 'Security event: ' + SecurityAuditEventName(AEvent));
end;

procedure TLetsAssistMainForm.WndProc(var TheMessage: TLMessage);
begin
  if (TheMessage.Msg = $0312) and
    (TheMessage.WParam = EMERGENCY_HOTKEY_ID) then
  begin
    EmergencyStopControl;
    TheMessage.Result := 0;
    Exit;
  end;
  inherited WndProc(TheMessage);
end;

procedure TLetsAssistMainForm.LogRemoteInputPrivilegeBoundary;
begin
  Log(llWarning, 'Windows may block remote input to elevated applications, ' +
    'UAC prompts, and the secure desktop; control remains granted');
end;

function TLetsAssistMainForm.MapVirtualKeyToHid(AKey: Word;
  AIsPress: Boolean; out AUsageId: Word): Boolean;
var
  Slot: Integer;
begin
  Slot := -1;
  case AKey of
    VK_SHIFT: Slot := 0;
    VK_CONTROL: Slot := 1;
    VK_MENU: Slot := 2;
  end;
  if Slot < 0 then
    Exit(MapWindowsVirtualKeyToHid(AKey, AUsageId));
  if AIsPress then
    FHeldModifierSide[Slot] := ResolveWindowsModifierSide(AKey)
  else if FHeldModifierSide[Slot] = 0 then
    { Released without this end having seen the press - a key held while the
      window took focus, say. The undifferentiated key resolves to the left,
      which is what was sent if anything was. }
    FHeldModifierSide[Slot] := AKey;
  Result := MapWindowsVirtualKeyToHid(FHeldModifierSide[Slot], AUsageId);
  if not AIsPress then
    FHeldModifierSide[Slot] := 0;
end;

function TLetsAssistMainForm.NormalizeRemotePoint(Sender: TObject;
  X, Y: Integer; out ANormalizedX, ANormalizedY: Word): Boolean;
var
  RemoteImage: TImage;
begin
  if Assigned(FRemoteSessionForm) and
    (Sender = FRemoteSessionForm.PanelVideo) then
  begin
    Result := NormalizePreviewPoint(FRemoteSessionForm.PanelVideo.Width,
      FRemoteSessionForm.PanelVideo.Height, FRemoteSessionForm.VideoWidth,
      FRemoteSessionForm.VideoHeight, X, Y, ANormalizedX, ANormalizedY);
    Exit;
  end;
  { Remote input arrives from the session window's video panel, handled above.
    An image sender is still mapped for the bench; anything else has no surface
    to measure against and cannot be turned into a remote coordinate. }
  if not (Sender is TImage) then
  begin
    Result := False;
    Exit;
  end;
  RemoteImage := TImage(Sender);
  Result := NormalizePreviewPoint(RemoteImage.Width, RemoteImage.Height,
    RemoteImage.Picture.Width, RemoteImage.Picture.Height, X, Y,
    ANormalizedX, ANormalizedY);
end;

procedure TLetsAssistMainForm.ImageRemoteScreenMouseMove(Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
var
  Event: TRemoteInputEvent;
  NormalizedX: Word;
  NormalizedY: Word;
  Tick: QWord;
begin
  if Sender is TImage then
    if ShouldHideLocalPreviewCursor(Assigned(FSession) and
      FSession.CanSendRemoteInput, TImage(Sender).Width,
      TImage(Sender).Height, TImage(Sender).Picture.Width,
      TImage(Sender).Picture.Height, X, Y) then
      TImage(Sender).Cursor := crNone
    else
      TImage(Sender).Cursor := crDefault;
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  if not NormalizeRemotePoint(Sender, X, Y, NormalizedX, NormalizedY) then
    Exit;
  if Assigned(FRemoteSessionForm) and
    ((Sender = FRemoteSessionForm.ImageRemoteVideo) or
    (Sender = FRemoteSessionForm.PanelVideo)) then
  begin
    FRemoteSessionForm.ActivateLocalCursorPresentation;
    if not FLocalCursorPresentationLogged then
    begin
      Log(llInfo, 'Native local cursor presentation active inside the remote image');
      FLocalCursorPresentationLogged := True;
    end;
  end;
  Tick := GetTickCount64;
  if Tick < FLastPointerTick + 16 then
    Exit;
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerMove;
  Event.NormalizedX := NormalizedX;
  Event.NormalizedY := NormalizedY;
  try
    FSession.SendRemoteInput(Event);
    FLastPointerTick := Tick;
  except
    on E: Exception do
    begin
      FRemoteInputCapture := False;
      Log(llError, 'Remote pointer send failed: ' + E.Message);
    end;
  end;
end;

procedure TLetsAssistMainForm.SendPointerButton(AButton: TMouseButton;
  AAction: TRemoteInputAction);
var
  Event: TRemoteInputEvent;
begin
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerButton;
  Event.Action := AAction;
  case AButton of
    mbLeft: Event.Button := rpbLeft;
    mbRight: Event.Button := rpbRight;
    mbMiddle: Event.Button := rpbMiddle;
    mbExtra1: Event.Button := rpbBack;
    mbExtra2: Event.Button := rpbForward;
  else
    Exit;
  end;
  FSession.SendRemoteInput(Event);
end;

procedure TLetsAssistMainForm.ImageRemoteScreenMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  NormalizedX: Word;
  NormalizedY: Word;
begin
  if not Assigned(FSession) or not FSession.CanSendRemoteInput then
    Exit;
  if not NormalizeRemotePoint(Sender, X, Y, NormalizedX, NormalizedY) then
    Exit;
  if not FRemoteInputCapture then
    Log(llInfo, 'Remote input capture activated inside the preview');
  FRemoteInputCapture := True;
  FLastPointerTick := 0;
  ImageRemoteScreenMouseMove(Sender, Shift, X, Y);
  try
    SendPointerButton(Button, riaPress);
  except
    on E: Exception do Log(llError, 'Remote mouse press failed: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.RemoteSessionInputCaptureLost(Sender: TObject);
begin
  FRemoteInputCapture := False;
  if Assigned(FRemoteSessionForm) then
    FRemoteSessionForm.ClearLocalCursorPresentation;
end;

procedure TLetsAssistMainForm.ImageRemoteScreenMouseUp(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  ImageRemoteScreenMouseMove(Sender, Shift, X, Y);
  try
    SendPointerButton(Button, riaRelease);
  except
    on E: Exception do Log(llError, 'Remote mouse release failed: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.ImageRemoteScreenMouseWheel(Sender: TObject;
  Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint;
  var Handled: Boolean);
var
  Event: TRemoteInputEvent;
begin
  Handled := False;
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekPointerWheel;
  Event.WheelDelta := EnsureRange(WheelDelta, -INPUT_WHEEL_DELTA_LIMIT,
    INPUT_WHEEL_DELTA_LIMIT);
  if Event.WheelDelta = 0 then
    Exit;
  try
    FSession.SendRemoteInput(Event);
    Handled := True;
  except
    on E: Exception do Log(llError, 'Remote wheel send failed: ' + E.Message);
  end;
end;

{ Whether this keystroke is being left to the character handler.

  The decision has to be made here, because a key press is reported before
  the character it composes. A keystroke that will arrive as text must not
  also arrive as a key, or it would be typed twice; and one that will not
  produce text must still travel as a key, or it would not travel at all. }
function TLetsAssistMainForm.KeystrokeTravelsAsText(AKey: Word;
  AShift: TShiftState): Boolean;
begin
  Result := RemoteKeystrokeIsText(AKey, ssCtrl in AShift, ssAlt in AShift);
end;

procedure TLetsAssistMainForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  Event: TRemoteInputEvent;
  UsageId: Word;
begin
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  { Left to the character handler, which will send what the layout composed.

    The key is deliberately not consumed here. Setting it to zero is how a
    key is swallowed, and a swallowed key never reaches the step that turns
    it into a character - so suppressing the position suppressed its
    replacement too, and nothing at all could be typed. The character handler
    consumes the character instead, which is the point in the chain where
    doing so costs nothing. }
  if KeystrokeTravelsAsText(Key, Shift) then
    Exit;
  if not MapVirtualKeyToHid(Key, True, UsageId) then
    Exit;
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaPress;
  Event.HidUsagePage := 7;
  Event.HidUsageId := UsageId;
  try
    FSession.SendRemoteInput(Event);
    Key := 0;
  except
    on E: Exception do Log(llError, 'Remote key press failed: ' + E.Message);
  end;
end;

{ A character, as the assistant's own layout composed it.

  This is where two machines on different layouts stop disagreeing. The key
  press that produced this was suppressed above; what travels is the
  character, and the assisted machine writes it whatever its own layout would
  have made of that position.

  Nothing is sent while a dead key waits for its partner, because this does
  not fire until there is a character - which is the behaviour wanted, and
  came free. }
procedure TLetsAssistMainForm.FormTextTyped(Sender: TObject;
  var UTF8Key: TUTF8Char);
var
  Codes: UnicodeString;
  Event: TRemoteInputEvent;
  Index: Integer;
  Typed: UTF8String;
begin
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  Typed := UTF8String(UTF8Key);
  if Typed = '' then
    Exit;
  { Through UTF-16 and back out as code points, so that a character beyond the
    basic plane arrives as one character rather than as two halves. }
  Codes := UnicodeString(Typed);
  Index := 1;
  while Index <= Length(Codes) do
  begin
    Event := Default(TRemoteInputEvent);
    Event.Kind := riekText;
    if (Word(Codes[Index]) >= $D800) and (Word(Codes[Index]) <= $DBFF) and
      (Index < Length(Codes)) then
    begin
      Event.CodePoint := $10000 +
        ((Cardinal(Word(Codes[Index])) - $D800) shl 10) +
        (Cardinal(Word(Codes[Index + 1])) - $DC00);
      Inc(Index, 2);
    end
    else
    begin
      Event.CodePoint := Cardinal(Word(Codes[Index]));
      Inc(Index);
    end;
    { Control characters are not text. A shortcut that slipped past the
      classification would arrive here as one, and the far end refuses them -
      so it is refused at this end too, quietly, rather than sent to be
      rejected. }
    if (Event.CodePoint < $20) or (Event.CodePoint = $7F) then
      Continue;
    try
      FSession.SendRemoteInput(Event);
    except
      on E: Exception do
        Log(llError, 'Remote text failed: ' + E.Message);
    end;
  end;
  UTF8Key := '';
end;

procedure TLetsAssistMainForm.FormKeyUp(Sender: TObject; var Key: Word;
  Shift: TShiftState);
var
  Event: TRemoteInputEvent;
  UsageId: Word;
begin
  if not FRemoteInputCapture or not Assigned(FSession) or
    not FSession.CanSendRemoteInput then
    Exit;
  { The same keys that went as text send no release, because they sent no
    press. A release without a press would be refused by the far end's held
    key bookkeeping and would say nothing true.

    Not consumed here either, for the same reason it is not consumed on the
    way down: a key handled on one edge and swallowed on the other leaves the
    local window with half a keystroke. }
  if KeystrokeTravelsAsText(Key, Shift) then
    Exit;
  if not MapVirtualKeyToHid(Key, False, UsageId) then
    Exit;
  Event := Default(TRemoteInputEvent);
  Event.Kind := riekKey;
  Event.Action := riaRelease;
  Event.HidUsagePage := 7;
  Event.HidUsageId := UsageId;
  try
    FSession.SendRemoteInput(Event);
    Key := 0;
  except
    on E: Exception do Log(llError, 'Remote key release failed: ' + E.Message);
  end;
end;

function TLetsAssistMainForm.SelectedVideoProfileConfiguration: TVideoProfileConfiguration;
begin Result := ScreenVideoProfileConfiguration(FVideoQuality.Profile); end;
procedure TLetsAssistMainForm.StartListening(Sender: TObject);
begin
  FAutomaticListening := True;
  try
    if not Assigned(FSession) then
      raise Exception.Create('MsQuic transport is not available');
    if FTemporaryPassword = '' then
      raise Exception.Create('Temporary password is not available');
    ConfigureSelectedMonitor;
    Log(llInfo, Format('Selected capture monitor: %dx%d at %d,%d',
      [FSelectedCaptureRegion.Width, FSelectedCaptureRegion.Height,
      FSelectedCaptureRegion.Left, FSelectedCaptureRegion.Top]));
    FSessionRole := urReceiver;
    FSession.Listen(FListeningPort,
      FTemporaryPassword);
  except
    on E: Exception do
    begin
      FSessionRole := urNone;
      Log(llError, E.Message);
    end;
  end;
end;

procedure TLetsAssistMainForm.RotateOneTimePassword(Sender: TObject);
var
  NewPassword: string;
begin
  NewPassword := '';
  try
    if not Assigned(FCrypto) or not Assigned(FSession) then
      raise Exception.Create('Password generation is not available');
    if FSessionState <> ssIdle then
      raise Exception.Create(
        'The temporary password can change only while the session is idle');
    NewPassword := FCrypto.GenerateReplacementTemporaryPassword(
      FTemporaryPassword);
    ClearCopiedPassword(False);
    SecureClearString(FTemporaryPassword);
    FTemporaryPassword := NewPassword;
    NewPassword := '';
    Log(llInfo,
      'Temporary password regenerated; the previous value is invalid');
    if Assigned(FMyPasswordEdit) then
      FMyPasswordEdit.Text := FTemporaryPassword;
    RecordSecurityEvent(saePasswordRotated);
  except
    on E: Exception do
      Log(llError, 'Temporary password was not regenerated: ' + E.Message);
  end;
  SecureClearString(NewPassword);
  UpdateButtons;
end;

procedure TLetsAssistMainForm.SendPing;
begin
  try
    if not Assigned(FSession) then
      raise Exception.Create('Session is not available');
    FSession.Ping(GetTickCount64);
    FNextPingTick := GetTickCount64 + LETSASSIST_HEARTBEAT_INTERVAL_MS;
  except
    on E: Exception do
      Log(llError, E.Message);
  end;
end;

{ The viewer window was closed. That is a request to end the session, not to
  hide a window: 0.3.110 renamed this action to Disconnect without changing
  what it did, so the operator disconnected, the window went away, and both
  peers stayed connected until the assistant's process was killed. }
procedure TLetsAssistMainForm.RemoteSessionDisconnectRequested(
  ASender: TObject);
begin
  if not Assigned(FSession) then
    Exit;
  if not (FSession.State in [ssNegotiating, ssAwaitingPassword,
    ssAuthenticating, ssAwaitingConsent, ssReady]) then
    Exit;
  DisconnectAssistantSession(nil);
end;

procedure TLetsAssistMainForm.DisconnectAssistantSession(Sender:TObject);
begin
  if Assigned(FInternetControl.Assistant) and not FInternetControl.Dialed then begin
    FInternetControl.Cancel;FPasswordEntry.Close;Exit;
  end;
  if Assigned(FRemoteSessionForm) then FRemoteSessionForm.BeginSessionClose;
  if Assigned(FSession) then begin
    if BeginArchiveDisconnect then Exit;
    StopVideoSession(True);FSession.Disconnect('User requested disconnect');
  end;
end;
procedure TLetsAssistMainForm.StartVideoReceive;
var
  StartTick: QWord;
begin
  if Assigned(FVideoReceivePipeline) then
    Exit;
  try
    { A Remote Desktop session sends every present through GDI - Microsoft's
      driver documentation says so of the RemoteSession flag in
      D3DKMT_OUTPUTDUPLPRESENTFLAGS - so 0.3.102 stopped building the D3D11
      presenter there and let the GUI path carry the picture instead. The
      reasoning held; the throughput did not.

      The GUI path converts NV12 to BGRA one pixel at a time on the UI thread.
      At 2304x1440 that is 3.3 million pixels per frame, and at the twenty
      frames a second the decoder delivers the UI thread never comes back: the
      remote window never opened and Disconnect stopped responding, while the
      session itself carried on because only the UI was starved. That is the
      same bottleneck 0.3.66 replaced with the D3D11 presenter in the first
      place, and it is worse than what it was meant to fix.

      So the presenter is built in every display session again. In a Remote
      Desktop session it is emulated over GDI and gives about ten frames a
      second with visible stutter, which is poor but usable; the GUI path at
      this resolution is not usable at all. DisableDirectPresentation stays,
      tested, for a future attempt that can afford the conversion - on the GPU
      or off the UI thread - since neither option available today is good. }
    try
      FRemotePresenterSink := FRemoteSessionForm.PrepareVideoPresenter;
      FRemoteFrameFanout.SetSecondary(FRemotePresenterSink);
    except
      on E: Exception do
      begin
        FRemotePresenterSink := nil;
        FRemoteFrameFanout.SetSecondary(nil);
        Log(llWarning, 'Assistant direct presentation startup unavailable; ' +
          'using the GUI/GDI compatibility path: ' + E.Message);
      end;
    end;
    { The asynchronous output gate this was waiting for is in place: decoding
      runs on its own worker instead of the MsQuic receive callback, and the
      presenter consumes decoded GPU surfaces zero-copy. Software decoding of a
      1440p desktop costs around 60 ms per frame, which caps the assistant near
      13 FPS and makes it drop most of what the sender produces, so hardware
      decoding is now preferred. The decoder falls back to the CPU path on its
      own if D3D11 or DXVA is unavailable, and reports which path is active
      through DecoderName. }
    if FVideoBackendPolicy.UseFFmpegDecoder then
    begin
      Log(llInfo, 'FFmpeg decoder selected; hardware preferred, software fallback available');
      FVideoAsyncDecoder := TAsyncVideoDecoder.Create(
        TFFmpegH264Decoder.Create('', Self, TWindowsMediaFoundationH264Decoder.Create(True)));
    end
    else
      FVideoAsyncDecoder := TAsyncVideoDecoder.Create(
        TWindowsMediaFoundationH264Decoder.Create(True));
    FVideoDecoderNameLogged := '';
    FVideoDecoder := FVideoAsyncDecoder;
    FVideoReceivePipeline := TSessionVideoReceivePipeline.Create(
      FVideoDecoder, FRemoteFrameSink, SessionVideoCodec,FSession.CodecSelectionNegotiated,
      (FSession.AvailableCodecProfiles*[vcpH264Hardware,vcpH264Software])<>[],
      (FSession.AvailableCodecProfiles*[vcpHevcHardware,vcpHevcSoftware])<>[]);

    FSession.SetVideoObserver(FVideoReceivePipeline);
    Log(llInfo, 'Waiting for the receiver video stream');
    FSession.AnnounceVideoReceiveReady;
    StartTick := GetTickCount64;
    FVideoStartTick := StartTick;
    FVideoReceiverControl:=TSessionVideoReceiverControl.Create(StartTick,
      @FSession.RequestVideoKeyFrame,@FSession.SendVideoReceiverFeedback,@Log);
    FVideoAdaptation.RateSnapshot := Default(TVideoRateSnapshot);
    FVideoAdaptation.RateSnapshot.TimestampMilliseconds := StartTick;
    FVideoAdaptation.RateSnapshotValid := True;
    FNextVideoTelemetryTick := StartTick + VIDEO_TELEMETRY_INTERVAL_MS;
    FVideoLastCpuPercentTenths := 0;
    FVideoAdaptation.LastReceiverCongestionLevel := vclClear;
    FVideoLastReceiverCongestionReason := vrcrClear;
    FVideoLastKeyFramesProduced := 0;
    FVideoReasonTallyLogged := '';
    FillChar(FVideoReceiverCongestionReasonCounts,
      SizeOf(FVideoReceiverCongestionReasonCounts), 0);
    FVideoAdaptation.LastSenderCongestionLevel := vclClear;
    FVideoAdaptation.LastSenderBitrateCongestionLevel := vclClear;
    FVideoAdaptation.EncoderPacingState := Default(TSenderEncoderPacingState);
    FVideoAdaptation.LastPressureFramesEncoded := 0;
    FVideoAdaptation.BitratePressureState := Default(TSenderBitratePressureState);
    FVideoAdaptation.StaticRecoveryState := Default(TStaticVideoRecoveryState);
    FVideoAdaptation.RemoteVideoFeedbackReceivedTick := 0;
    FNextVideoFlowTelemetryTick := 0;
    FVideoLastUiTimerTick := StartTick;
    FVideoMaximumUiTimerGapMilliseconds := 0;
    ResetProcessResourceTelemetry;
    Log(llInfo, 'Remote H.264 video receiver ready');
  except
    on E: Exception do
    begin
      if Assigned(FSession) then
        FSession.SetVideoObserver(nil);
      FreeAndNil(FVideoReceivePipeline);
      FreeAndNil(FVideoReceiverControl);
      FVideoAsyncDecoder := nil;
      FVideoDecoder := nil;
      FRemoteFrameFanout.SetSecondary(nil);
      FRemotePresenterSink := nil;
      FRemoteSessionForm.ReleaseVideoPresenter;
      Log(llError, 'Cannot start remote video receiver: ' + E.Message);
    end;
  end;
end;

function TLetsAssistMainForm.SessionVideoCodec: TVideoCodec;
begin
  case FSession.NegotiatedVideoCodec of
    nvcH264: Result:=vcH264;
    nvcHevc: Result:=vcHevc;
  else raise EVideoEncoder.Create('No common video codec');end;
end;

function TLetsAssistMainForm.SenderVideoParts:TVideoSenderParts;
begin
  Result.Session:=FSession;
  Result.Worker:=FVideoCaptureWorker;
  Result.Pipeline:=FVideoEncodingPipeline;
  Result.Latest:=FVideoLatestFrameEncoder;
  Result.Pressure:=FVideoBackpressureSink;
  Result.Changes:=FVideoChangeSink;
  Result.Rate:=FVideoBitrateController;
  Result.Resolution:=FVideoResolutionController;
end;

procedure TLetsAssistMainForm.StartVideoSend;
var
  Profile: TVideoProfileConfiguration;
  ProfileName: string;
  InitialBitrate: Cardinal;
  RawEncoder: IVideoEncoder;
  StartupGate: ICaptureStartupGate;
begin
  if Assigned(FVideoCaptureWorker) then
    Exit;
  try
    ConfigureSelectedMonitor;
    if not Assigned(FResolution.Backend) then
      try FResolution.SetBackend(CreateWindowsDisplayModeControl(FSelectedCaptureRegion));
      except on E:Exception do Log(llWarning,'Screen resolution control unavailable: '+E.Message);end;
    Profile := SelectedVideoProfileConfiguration;
    ProfileName := VideoQualityProfileName(FVideoQuality.Profile);
    FSession.StartVideoSend;
    if (FSessionRole=urReceiver) and GrayscaleFontsCheck.Checked and Assigned(FFontSmoothing) then
      try
        FFontSmoothing.Restore;
        FFontSmoothing.Apply;
        StartupGate:=FFontSmoothing.CaptureStartupGate;
        if FFontSmoothing.Pending then Log(llInfo,'Font smoothing: temporary grayscale enabled for screen sharing');
        if Assigned(StartupGate) then Log(llInfo,'Font smoothing: desktop redraw requested; capture waits for paint completion (maximum 1000 ms)');
      except on E:Exception do begin
        Log(llWarning,'Font smoothing change unavailable: '+E.Message);
        RestoreFontSmoothing;
      end;end;
    FVideoWireSink := TSessionVideoWireSink.Create(FSession);
    FVideoFramerObject := TVideoPacketFramer.Create(FVideoWireSink,FSession.CodecSelectionNegotiated);
    FVideoFramer := FVideoFramerObject;
    FVideoConfigurationSink := FVideoFramerObject;
    if FSession.CodecSelectionNegotiated then
      RawEncoder:=CreateSessionEncoder(FSession.InitialCodecProfile)
    else if FVideoBackendPolicy.ForceSoftware then
    begin
      Log(llInfo,'Forced FFmpeg x264 software encoding selected');
      RawEncoder:=TFFmpegH264Encoder.Create('',Self,False,vcH264,True);
    end else begin
    if SessionVideoCodec=vcHevc then
    begin
      Log(llInfo,'HEVC selected; FFmpeg automatic hardware GPU/memory input, no H.264 MFT fallback within HEVC stream');
      FVideoFallbackEncoder:=TFallbackVideoEncoder.Create(
        TFFmpegH264Encoder.Create('',Self,True,vcHevc),
        TFFmpegH264Encoder.Create('',Self,False,vcHevc));
    end
    else if FVideoBackendPolicy.UseFFmpegEncoder then
    begin
      Log(llInfo, 'FFmpeg H264 automatic hardware selected; x264 and compatibility encoders remain available as fallback');
      FVideoFallbackEncoder := TFallbackVideoEncoder.Create(
        TFallbackVideoEncoder.Create(TFFmpegH264Encoder.Create('', Self, True),
          TFFmpegH264Encoder.Create('', Self)),
        TFallbackVideoEncoder.Create(TFFmpegH264Encoder.Create('',Self,False,vcH264,True),
        TFallbackVideoEncoder.Create(
          TWindowsMediaFoundationHardwareH264Encoder.Create,
          TWindowsMediaFoundationH264Encoder.Create)));
    end
    else
      FVideoFallbackEncoder := TFallbackVideoEncoder.Create(
        TWindowsMediaFoundationHardwareH264Encoder.Create,
        TWindowsMediaFoundationH264Encoder.Create);
    RawEncoder:=FVideoFallbackEncoder;
    end;
    FVideoLatestFrameEncoder := TLatestFrameVideoEncoder.Create(RawEncoder);
    FVideoEncoder := FVideoLatestFrameEncoder;
    FVideoBitrateController := TVideoBitrateAdaptationController.Create(
      Profile.TargetBitrateBitsPerSecond,
      Max(300000, Profile.TargetBitrateBitsPerSecond div 4), 20000, True,
      VIDEO_INITIAL_TARGET_BITRATE);
    InitialBitrate := FVideoBitrateController.Statistics.CurrentBitrateBitsPerSecond;
    FVideoResolutionController := TVideoResolutionAdaptationController.Create(
      Profile.MaxWidth, Profile.MaxHeight,
      Profile.TargetBitrateBitsPerSecond);
    FVideoAdaptation.LastBackpressureDropped := 0;
    FVideoAdaptation.LastEncoderFramesReplaced := 0;
    FVideoAdaptation.HealthySamples := 0;
    BuildScreenCapturePipeline(FSession, FCapture, FVideoEncoder,
      FVideoConfigurationSink, FVideoFramer, Profile, InitialBitrate, SessionVideoCodec,
      TWindowsD3D11FrameScaler.Create, StartupGate, FVideoEncodingPipeline,
      FVideoBackpressureSink, FVideoChangeSink, FVideoCaptureSink, FVideoCaptureWorker);
    FVideoCaptureWorker.StartCapture;
    FVideoStartTick := GetTickCount64;
    FVideoAdaptation.RateSnapshot := Default(TVideoRateSnapshot);
    FVideoAdaptation.RateSnapshot.TimestampMilliseconds := FVideoStartTick;
    FVideoAdaptation.RateSnapshotValid := True;
    FNextVideoTelemetryTick := GetTickCount64 + VIDEO_TELEMETRY_INTERVAL_MS;
    FVideoAdaptation.FlowRateSnapshot := FVideoAdaptation.RateSnapshot;
    FVideoAdaptation.FlowRateSnapshotValid := True;
    FVideoAdaptation.FlowTransportSnapshot := FSession.VideoTransportSendStatistics;
    FVideoAdaptation.FlowTransportSnapshotValid := True;
    FNextVideoFlowTelemetryTick := FVideoStartTick +
      VIDEO_FLOW_TELEMETRY_INTERVAL_MS;
    ResetProcessResourceTelemetry;
    FVideoFirstFrameLogged := False;
    FVideoFailureReported := False;
    FVideoNoOutputFallbackRequested := False;
    FVideoNoOutputFallbackRequestTick := 0;
    FVideoSubmissionLogged := False;
    FVideoCaptureBackendNameLogged := '';
    FVideoEncoderNameLogged := FVideoEncoder.EncoderName;
    Log(llInfo, 'Negotiated video codec: ' +
      NegotiatedVideoCodecName(FSession.NegotiatedVideoCodec));
    Log(llInfo, Format(
      'Screen video profile %s started with adaptive %d FPS peak/%d FPS idle polling (initial target %d bit/s, ceiling %d bit/s, maximum %dx%d) using %s; capture session %s',
      [ProfileName, Profile.FramesPerSecond, Profile.IdleFramesPerSecond,
      InitialBitrate, Profile.TargetBitrateBitsPerSecond, Profile.MaxWidth,
      Profile.MaxHeight, FVideoEncoderNameLogged,
      WindowsDisplaySessionKindName]));
  except
    on E: Exception do
    begin
      Log(llError, 'Cannot start screen video: ' + E.Message);
      FVideoFailureReported := True;
      StopVideoSession(False);
      if Assigned(FSession) and (FSessionState = ssReady) then
        FSession.Disconnect('Screen video startup failed');
    end;
  end;
  UpdateButtons;
end;

procedure TLetsAssistMainForm.StopVideoSession(AGraceful: Boolean);
var
  BackpressureStatistics: TVideoBackpressureStatistics;
  Configured: Boolean;
  ChangeStatistics: TVideoChangeStatistics;
  Deadline: QWord;
  DecodeOverflowRequests, DecodeBackendRequests: QWord;
  DisplayedFrameCount: QWord;
  DurationMilliseconds: QWord;
  EncodingStatistics: TVideoEncodingStatistics;
  LatestFrameStatistics: TLatestVideoFrameStatistics;
  LatestEncoderStatistics: TLatestFrameVideoEncoderStatistics;
  PresenterReplacedCount: QWord;
  RecoveryStatistics: TVideoRecoveryStatistics;
  Statistics: TCaptureWorkerStatistics;
begin
  RestoreFontSmoothing;
  Configured := False;
  DurationMilliseconds := 0;
  if FVideoStartTick > 0 then
    DurationMilliseconds := GetTickCount64 - FVideoStartTick;
  if Assigned(FVideoCaptureWorker) then
  begin
    FVideoCaptureWorker.StopAndWait(AGraceful);
    Statistics := FVideoCaptureWorker.Statistics;
    Log(llInfo, CaptureActivityStatisticsText(Statistics.Activity,
      Default(TCaptureActivityStatistics), 'session'));
    if Assigned(FVideoEncodingPipeline) then
      Configured := FVideoEncodingPipeline.IsConfigured;
    { A fault already reported is not reported again.

      Whoever sees the worker fail logs the reason and then calls this to take
      the session down, so this line said the same sentence, at the same
      level, a moment later - and one unplugged screen looked like a cascade
      of separate faults. What is still worth saying here is how far the
      session got, which the failure line does not carry. }
    if (Statistics.State = cwsFailed) and not FVideoFailureReported then
      Log(llError, 'Screen video worker failed: ' + Statistics.LastError)
    else
      Log(llInfo, Format('Screen video stopped after %d captured frames',
        [Statistics.FramesCaptured]));
    if Assigned(FVideoEncodingPipeline) and Assigned(FVideoChangeSink) and
      Assigned(FVideoBackpressureSink) then
    begin
      EncodingStatistics := FVideoEncodingPipeline.Statistics;
      Log(llInfo, FramePreparationStatisticsText(EncodingStatistics.Preparation));
      LatestEncoderStatistics := FVideoLatestFrameEncoder.Statistics;
      ChangeStatistics := FVideoChangeSink.Statistics;
      BackpressureStatistics := FVideoBackpressureSink.Statistics;
      Log(llInfo, Format('Video session summary: duration %d ms, captured %d, '
        + 'capture calls/backend changes %d/%d, capture call avg/max %d/%d ms, '
        + 'submitted/encoded %d/%d, stale encoder frames replaced %d, '
        + 'GPU surfaces captured/queued/encoded/replaced %d/%d/%d/%d, '
        + 'payload %d KiB, max capture-to-output/encoder-call/queue-age '
        + '%d/%d/%d ms, max QUIC pending %d '
        + 'bytes, duplicate/backpressure drops %d/%d, bitrate changes %d '
        + '(dynamic %d, encoder rebuilds %d), '
        + 'resolution changes %d, key-frame requests %d '
        + '(dynamic %d, encoder rebuilds %d)',
        [DurationMilliseconds, Statistics.FramesCaptured,
        Statistics.CaptureCalls, Statistics.BackendChanges,
        Statistics.TotalCaptureCallMilliseconds div
          QWord(Max(Statistics.CaptureCalls, 1)),
        Statistics.MaximumCaptureCallMilliseconds,
        EncodingStatistics.FramesSubmitted,
        LatestEncoderStatistics.CumulativeFramesEncoded,
        LatestEncoderStatistics.CumulativeFramesReplaced,
        Statistics.GpuSurfaceFramesCaptured,
        LatestEncoderStatistics.CumulativeGpuSurfaceFramesQueued,
        LatestEncoderStatistics.CumulativeGpuSurfaceFramesEncoded,
        LatestEncoderStatistics.CumulativeGpuSurfaceFramesReplaced,
        EncodingStatistics.BytesProduced div 1024,
        EncodingStatistics.MaximumEncodeLatencyMilliseconds,
        LatestEncoderStatistics.MaximumEncoderCallMilliseconds,
        LatestEncoderStatistics.MaximumQueueAgeMilliseconds,
        ChangeStatistics.MaximumPendingBytes,
        ChangeStatistics.DuplicateFramesDropped,
        BackpressureStatistics.FramesDropped,
        EncodingStatistics.DynamicBitrateChanges +
          EncodingStatistics.BitrateReconfigurations,
        EncodingStatistics.DynamicBitrateChanges,
        EncodingStatistics.BitrateReconfigurations,
        EncodingStatistics.ResolutionReconfigurations,
        EncodingStatistics.KeyFrameRequests,
        EncodingStatistics.DynamicKeyFrames,
        EncodingStatistics.KeyFrameReconfigurations]));
    end;
    FreeAndNil(FVideoCaptureWorker);
  end;
  if (FVideoStartTick > 0) and (FSessionRole = urAssistant) and
    Assigned(FRemoteFrameBuffer) then
  begin
    LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
    RecoveryStatistics := Default(TVideoRecoveryStatistics);
    if Assigned(FVideoReceiverControl) then
      RecoveryStatistics := FVideoReceiverControl.Statistics;
    DisplayedFrameCount := LatestFrameStatistics.FramesDisplayed;
    PresenterReplacedCount := 0;
    if Assigned(FRemoteSessionForm) and
      (FRemoteSessionForm.VideoPresenterFramesQueued > 0) then
    begin
      DisplayedFrameCount := FRemoteSessionForm.VideoPresenterFramesPresented;
      PresenterReplacedCount := FRemoteSessionForm.VideoPresenterFramesReplaced;
    end;
    { Both roads that ask the other machine for a key frame, named separately.

      This said 'automatic key-frame requests' and counted only the stall
      recovery controller. The decode queue asks by its own road, calling the
      session directly, and was counted nowhere - so a session that logged
      four overflow warnings, each one saying a key frame had been requested,
      closed by reporting zero requests. Reading that log afterwards, the
      obvious conclusion was that the requests were never sent. They were:
      the other machine scheduled a fresh key frame within forty
      milliseconds of each one. A summary that contradicts the lines above it
      is worse than one that says nothing, because it is believed. }
    DecodeOverflowRequests := 0;
    DecodeBackendRequests := 0;
    if Assigned(FVideoAsyncDecoder) then
    begin
      DecodeBackendRequests := FVideoAsyncDecoder.Statistics.BackendRecoveryRequests;
      DecodeOverflowRequests := FVideoAsyncDecoder.Statistics.KeyFrameRequests - DecodeBackendRequests;
    end;
    Log(llInfo, Format('Video session summary: duration %d ms, decoded %d, '
      + 'displayed %d, max display queue %d ms, stale decoder/presenter '
      + 'replacements %d/%d, key-frame requests: stall recovery %d, decode '
      + 'overflow %d, decoder backend recovery %d',
      [DurationMilliseconds, LatestFrameStatistics.FramesReceived,
      DisplayedFrameCount,
      LatestFrameStatistics.MaximumDisplayQueueLatencyMilliseconds,
      LatestFrameStatistics.FramesReplaced,
      PresenterReplacedCount,
      RecoveryStatistics.AutomaticRequestsIssued,
      DecodeOverflowRequests, DecodeBackendRequests]));
  end;
  if AGraceful and Configured and Assigned(FSession) and
    (FSessionState = ssReady) then
  begin
    Deadline := GetTickCount64 + 2000;
    while (FSession.PendingVideoBytes > 0) and
      (GetTickCount64 < Deadline) do
      Sleep(5);
    try
      FSession.FinishVideoSend;
    except
      on E: Exception do
        Log(llWarning, 'Graceful video shutdown failed: ' + E.Message);
    end;
  end
  else if Assigned(FTransport) then
    FTransport.ResetVideo;
  FVideoCaptureSink := nil;
  FVideoChangeSink := nil;
  FVideoBackpressureSink := nil;
  FreeAndNil(FVideoBitrateController);
  FreeAndNil(FVideoResolutionController);
  FVideoAdaptation.LastBackpressureDropped := 0;
  FVideoAdaptation.LastEncoderFramesReplaced := 0;
  FVideoAdaptation.HealthySamples := 0;
  FVideoEncodingPipeline := nil;
  FVideoConfigurationSink := nil;
  FVideoFramer := nil;
  FVideoFramerObject := nil;
  FVideoWireSink := nil;
  FVideoLatestFrameEncoder := nil;
  FVideoFallbackEncoder := nil;
  FVideoEncoder := nil;
  FVideoCaptureBackendNameLogged := '';
  FVideoEncoderNameLogged := '';
  if Assigned(FVideoReceivePipeline) then
  begin
    if Assigned(FSession) then
      FSession.SetVideoObserver(nil);
    FreeAndNil(FVideoReceivePipeline);
  end;
  if Assigned(FRemoteFrameFanout) then
    FRemoteFrameFanout.SetSecondary(nil);
  FRemotePresenterSink := nil;
  if Assigned(FRemoteSessionForm) then
    FRemoteSessionForm.ReleaseVideoPresenter;
  FreeAndNil(FVideoReceiverControl);
  { Let go of the last decoded frame before the decoder that made it. The
    decoder now refuses a readback from a frame that outlives it rather than
    faulting, so this is no longer what stands between a session ending and an
    access violation - but holding a frame whose decoder has gone is still a
    thing to avoid rather than to survive. }
  if Assigned(FRemoteFrameBuffer) then
    FRemoteFrameBuffer.Clear;
  FVideoAsyncDecoder := nil;
  FVideoDecoder := nil;
  FVideoDecoderNameLogged := '';
  FVideoStartTick := 0;
  FVideoAdaptation.RateSnapshot := Default(TVideoRateSnapshot);
  FVideoAdaptation.RateSnapshotValid := False;
  FVideoAdaptation.FlowRateSnapshot := Default(TVideoRateSnapshot);
  FVideoAdaptation.FlowRateSnapshotValid := False;
  FVideoAdaptation.FlowTransportSnapshot := Default(TVideoTransportSendStatistics);
  FVideoAdaptation.FlowTransportSnapshotValid := False;
  FNextVideoTelemetryTick := 0;
  FNextVideoSenderActivityTick := 0;
  FVideoAdaptation.LastCaptureActivity := Default(TCaptureActivityStatistics);
  FVideoLastCpuPercentTenths := 0;
  FVideoAdaptation.LastReceiverCongestionLevel := vclClear;
  FVideoLastReceiverCongestionReason := vrcrClear;
  FVideoLastKeyFramesProduced := 0;
  FVideoReasonTallyLogged := '';
  FillChar(FVideoReceiverCongestionReasonCounts,
    SizeOf(FVideoReceiverCongestionReasonCounts), 0);
  FVideoAdaptation.LastSenderCongestionLevel := vclClear;
  FVideoAdaptation.LastSenderBitrateCongestionLevel := vclClear;
  FVideoAdaptation.EncoderPacingState := Default(TSenderEncoderPacingState);
  FVideoAdaptation.LastPressureFramesEncoded := 0;
  FVideoAdaptation.BitratePressureState := Default(TSenderBitratePressureState);
  FVideoAdaptation.StaticRecoveryState := Default(TStaticVideoRecoveryState);
  FVideoAdaptation.RemoteVideoFeedbackReceivedTick := 0;
  FNextVideoFlowTelemetryTick := 0;
  FVideoFirstFrameLogged := False;
  FVideoFailureReported := False;
  FVideoNoOutputFallbackRequested := False;
  FVideoNoOutputFallbackRequestTick := 0;
  FVideoSubmissionLogged := False;
  FRemoteFirstFrameLogged := False;
  FRemoteAcceleratedPresentationLogged := False;
  FRemotePresenterResizeCountLogged := 0;
  FRemotePresenterTargetRebindsLogged := 0;
  FRemotePresentationFailureLogged := False;
  if Assigned(FRemoteFrameBuffer) then
    FRemoteFrameBuffer.Clear;
  FRemoteCursorAvailable := False;
  FVideoAdaptation.RemoteVideoFeedbackAvailable := False;
  FVideoAdaptation.RemoteVideoFeedback := Default(TVideoReceiverFeedback);
  FVideoLastPresenterFramesPresented := 0;
  FVideoLastPresenterFramesQueued := 0;
  FVideoLastUiTimerTick := 0;
  FVideoMaximumUiTimerGapMilliseconds := 0;
  FLocalCursorInitialized := False;
  FLocalCursorPresentationLogged := False;
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.ClearVideo(True);
    { Both ways out of a session arrive here - the operator closing the viewer
      and the session ending on its own - which is why the window is brought
      back here rather than in either of them. }
    if (FSessionRole <> urReceiver) and not FBackgroundClosing then
      RestoreMainWindow;
  end;
  UpdateButtons;
end;

procedure TLetsAssistMainForm.Log(ALevel: TLogLevel;
  const AMessage: string);
var
  UiEvent: TUiEvent;
begin
  { To the file first and synchronously. The queue below is drained by the UI
    timer, so anything still in it when a crash arrives is lost - which is
    precisely the case worth diagnosing. }
  if Assigned(FLogShare) then
    FLogShare.Log(ALevel, AMessage)
  else if Assigned(FCrashLogger) then
    FCrashLogger.Log(ALevel, AMessage);
  if not Assigned(FQueue) then
    Exit;
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekLog;
  UiEvent.LogLevel := ALevel;
  UiEvent.Detail := AMessage;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.SessionStateChanged(AState: TSessionState;
  const ADetail: string);
var
  UiEvent: TUiEvent;
begin
  if AState <> ssReady then InterlockedIncrement(FFileEpoch);
  if AState in [ssConnecting, ssNegotiating] then
    try
      if FCrashLogger.BeginSession(LetsAssistLogDirectory) then
        FLogShare.StartSharing(llInfo);
      FCrashLogger.Log(llInfo, 'Session log: LetsAssist ' + LETSASSIST_VERSION +
        '; ' + SessionStateName(AState) + ': ' + ADetail);
    except
      on E: Exception do FCrashLogger.Log(llWarning, 'Cannot start session log: ' + E.Message);
    end;
  { The one thing that cannot wait for the window.

    Everything else here is queued and drained by the timer, which is right:
    the window must not be touched from this thread. But the last batch of the
    log has to go while there is still a stream to put it on, and a session
    closing takes tens of milliseconds - less than the timer's own period. The
    first version queued it, the flush ran after the teardown, and a second
    and a half of the assisted machine's last words stayed on the assisted
    machine.

    Nothing here touches the window: the queue of lines has a lock of its own,
    and sending is what this thread does anyway. }
  { Nothing is written here beyond what is already queued.

    Measurements were put here once, on the reasoning that a stream still
    existed at this point. It does when this machine hangs up; it does not
    when the other one does, and that is the ordinary case - the assistant
    asked to disconnect at 17:13:50.723 and the connection was closed at
    17:13:50.788. Sixty-five milliseconds, and the assisted machine learns
    the session is ending in the same instant the stream dies. Whatever has
    to reach the other end has to be said while the session is running, which
    is where it is said now. }
  if (AState = ssDisconnecting) and (FSessionRole = urReceiver) then
    FlushPendingLogLines;
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekState;
  UiEvent.SessionState := AState;
  UiEvent.Detail := ADetail;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.SessionMessage(AMessageType: TMessageType;
  const ADetail: string);
var
  UiEvent: TUiEvent;
begin
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekMessage;
  UiEvent.MessageType := AMessageType;
  UiEvent.Detail := ADetail;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.SessionClipboardTextReceived(
  const AText: UTF8String);
var
  UiEvent: TUiEvent;
begin
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekClipboard;
  UiEvent.ClipboardText := AText;
  FQueue.Enqueue(UiEvent);
end;

{ A batch of the other machine's log.

  Written straight to a file of its own rather than queued for the window: it
  arrives on the receive thread, and putting a session's worth of log lines
  through the user interface queue would make the log compete with the thing
  it is describing. }
procedure TLetsAssistMainForm.SyncCodecSelection;
begin
 if not Assigned(FCodecSelection) then Exit;
 FCodecSelection.Synchronize(FSession.CodecSelectionNegotiated,FSessionRole=urReceiver,
   FSession.AvailableCodecProfiles,FSession.InitialCodecProfile);
 if Assigned(FRemoteSessionForm) then UpdateSessionCodecMenu(FRemoteSessionForm.CodecMenu,
   FCodecSelection.Available,FCodecSelection.BackendProfile,FCodecSelection.Pending,@CodecClicked);
end;
procedure TLetsAssistMainForm.CodecClicked(Sender:TObject);
begin SyncCodecSelection;FCodecSelection.Request(TVideoCodecProfile(TMenuItem(Sender).Tag),GetTickCount64);SyncCodecSelection;end;
function TLetsAssistMainForm.SendCodecCommand(const Message:UTF8String):Boolean;
begin Result:=Assigned(FSession) and FSession.SendVideoCodecMessage(Message);end;
procedure TLetsAssistMainForm.CodecMessageReceived(const Message:UTF8String);
var E:TUiEvent;
begin
 if InterlockedIncrement(FPendingCodecMessages)>8 then begin InterlockedDecrement(FPendingCodecMessages);Exit;end;
 E:=TUiEvent.Create;E.EventKind:=uekVideoCodecMessage;E.Detail:=Message;
 E.FileEpoch:=InterlockedCompareExchange(FFileEpoch,0,0);FQueue.Enqueue(E);
end;
function TLetsAssistMainForm.CreateSessionEncoder(Profile:TVideoCodecProfile):IVideoEncoder;
var
  MftEncoder: IVideoEncoder;
begin
  Result := nil;
  case Profile of
    vcpH264Hardware:
      begin
        if not FVideoBackendPolicy.ForceSoftware and
          ((FFFmpegH264Profiles and 1) <> 0) then
          Result := TFallbackVideoEncoder.Create(
            TFFmpegH264Encoder.Create('', Self, True, vcH264),
            TFFmpegH264Encoder.Create('', Self, False, vcH264));
        if (FMftH264Profiles and 1) <> 0 then
        begin
          MftEncoder := TWindowsMediaFoundationHardwareH264Encoder.Create;
          if Assigned(Result) then
            Result := TFallbackVideoEncoder.Create(Result, MftEncoder)
          else Result := MftEncoder;
        end;
      end;
    vcpH264Software:
      begin
        if (FFFmpegH264Profiles and 2) <> 0 then
          Result := TFFmpegH264Encoder.Create('', Self, False, vcH264, True);
        if (FMftH264Profiles and 2) <> 0 then
        begin
          MftEncoder := TWindowsMediaFoundationH264Encoder.Create;
          if Assigned(Result) then
            Result := TFallbackVideoEncoder.Create(Result, MftEncoder)
          else Result := MftEncoder;
        end;
      end;
    vcpHevcHardware:
      Result := TFallbackVideoEncoder.Create(
        TFFmpegH264Encoder.Create('', Self, True, vcHevc),
        TFFmpegH264Encoder.Create('', Self, False, vcHevc));
  end;
  if not Assigned(Result) then
    raise EVideoEncoder.Create('Selected encoder is unavailable');
end;
procedure TLetsAssistMainForm.ApplyCodecSelection(Profile:TVideoCodecProfile;Revision:Cardinal);
var Codec:TVideoCodec;
begin
 if not Assigned(FVideoEncodingPipeline) or not Assigned(FVideoCaptureWorker) then
   raise EVideoEncoder.Create('Video sender is not ready');
 if CodecProfileCodec(Profile)=nvcHevc then Codec:=vcHevc else Codec:=vcH264;
 FVideoEncodingPipeline.RequestEncoder(CreateSessionEncoder(Profile),Codec,Revision);
 FVideoChangeSink.RequestRefreshFrame;FVideoCaptureWorker.WakeCapture;
end;
function TLetsAssistMainForm.QueryCodecSelection(out Revision:Cardinal;out ErrorText:string):Boolean;
begin
 Revision:=0;ErrorText:='';Result:=Assigned(FVideoEncodingPipeline);
 if Result then begin
   Result:=FVideoEncodingPipeline.EncoderSelectionResult(Revision,ErrorText);
   if Assigned(FVideoCaptureWorker) and (FVideoCaptureWorker.Statistics.State=cwsFailed) then begin
     Result:=True;ErrorText:=FVideoCaptureWorker.Statistics.LastError;
   end;
   if Assigned(FVideoLatestFrameEncoder) and (FVideoLatestFrameEncoder.Statistics.LastError<>'') then begin
     Result:=True;ErrorText:=FVideoLatestFrameEncoder.Statistics.LastError;
   end;
 end;
end;
procedure TLetsAssistMainForm.CodecSelectionChanged(Profile:TVideoCodecProfile);
begin FSession.ConfirmCodecProfile(Profile);SyncCodecSelection;end;
function TLetsAssistMainForm.SendVideoQuality(const Message:UTF8String):Boolean;
begin Result:=Assigned(FSession) and FSession.SendVideoQualityMessage(Message);end;
procedure TLetsAssistMainForm.VideoQualityClicked(Sender:TObject);
var Profile:TVideoQualityProfile;
begin
  if not Assigned(FSession) then Exit;
  if Sender=FRemoteSessionForm.BalancedItem then Profile:=vqpBalanced
  else if Sender=FRemoteSessionForm.DataSaverItem then Profile:=vqpDataSaver
  else Profile:=vqpQuality;
  if FVideoQuality.Request(FSession.VideoQualityNegotiated and (FSessionRole=urAssistant),Profile,GetTickCount64) then
    FRemoteSessionForm.VideoQualityMenu.Enabled:=False;
end;
function TLetsAssistMainForm.CreateResolutionCapture:IScreenCapture;
var Display:TCaptureDisplayInfo;
begin
  Display:=Default(TCaptureDisplayInfo);Display.Region:=FResolution.Backend.CaptureRegion;
  ApplyCaptureDisplay(Display);Result:=FCapture;
end;
procedure TLetsAssistMainForm.ApplyScreenResolution(NativeId: Cardinal);
begin
  try
    try
      ChangeScreenCaptureDisplayMode(FResolution.Backend, NativeId, FInputInjector,
        @FSession.CanReceiveRemoteInput, @CreateResolutionCapture, FVideoCaptureSink,
        FVideoEncodingPipeline, FVideoChangeSink, FVideoQuality.Profile, FVideoCaptureWorker);
    except
      if not Assigned(FVideoCaptureWorker) then FSession.Disconnect('Screen capture restart failed');
      raise;
    end;
  finally
    ResetVideoSenderAfterCaptureRestart(FVideoAdaptation,SenderVideoParts,GetTickCount64);
    FNextVideoFlowTelemetryTick:=GetTickCount64+VIDEO_FLOW_TELEMETRY_INTERVAL_MS;
    Log(llInfo,'Video display transition: new observation baselines, fresh key frame, local pacing sampled every second for five seconds');
  end;
  FLocalCursorInitialized := False;
end;
procedure TLetsAssistMainForm.ScreenResolutionMessageReceived(const Message:UTF8String);
var E:TUiEvent;
begin
  if InterlockedIncrement(FPendingResolutionMessages)>8 then begin
    InterlockedDecrement(FPendingResolutionMessages);Exit;
  end;
  E:=TUiEvent.Create;E.EventKind:=uekScreenResolutionMessage;E.Detail:=Message;
  E.FileEpoch:=InterlockedCompareExchange(FFileEpoch,0,0);FQueue.Enqueue(E);
end;
procedure TLetsAssistMainForm.ApplyScreenResolutionMessage(const Message:UTF8String);
begin
  if not Assigned(FSession) then Exit;
  if FResolution.Receive(FSession.ScreenResolutionNegotiated and
    (((FSessionRole=urReceiver) and FSession.CanReceiveRemoteInput) or
     ((FSessionRole=urAssistant) and FSession.CanSendRemoteInput)),FSessionRole=urReceiver,Message) then
    MessageDlg(StrScreenResolutionFailed,mtWarning,[mbOK],0);
  if Assigned(FRemoteSessionForm) then FRemoteSessionForm.SetRemoteDesktopLayout(FResolution.DesktopLayout);
  if Assigned(FResolutionMenu) then FResolutionMenu.Update(FSession.ScreenResolutionNegotiated,
    (FSessionRole=urAssistant) and FSession.CanSendRemoteInput,GetTickCount64);
end;
procedure TLetsAssistMainForm.VideoQualityMessageReceived(const AMessage: UTF8String);
var E: TUiEvent;
begin
  if InterlockedIncrement(FPendingVideoQualityMessages) > 8 then
  begin InterlockedDecrement(FPendingVideoQualityMessages); Exit; end;
  E := TUiEvent.Create; E.EventKind := uekVideoQualityMessage; E.Detail := AMessage;
  E.FileEpoch := InterlockedCompareExchange(FFileEpoch, 0, 0);
  FQueue.Enqueue(E);
end;
procedure TLetsAssistMainForm.ApplyVideoProfile(Profile:TVideoQualityProfile);
begin
  ApplyScreenVideoProfile(Profile,FVideoEncodingPipeline,FVideoBitrateController,
    FVideoChangeSink,FVideoBackpressureSink,FVideoResolutionController);
end;
procedure TLetsAssistMainForm.ApplyVideoQualityMessage(const AMessage:string);
begin
  if not Assigned(FSession) then Exit;
  if FVideoQuality.Receive(FSession.VideoQualityNegotiated,FSessionRole=urReceiver,AMessage) then
    MessageDlg(StrVideoQualityFailed,mtWarning,[mbOK],0);
  FRemoteSessionForm.SetVideoQualitySelection(Ord(FVideoQuality.Profile));
end;
function TLetsAssistMainForm.SendWallpaperCommand(const Message:UTF8String):Boolean;
begin Result:=Assigned(FSession) and FSession.SendWallpaperMessage(Message);end;
procedure TLetsAssistMainForm.WallpaperClicked(Sender: TObject);
begin
  if not Assigned(FSession) then Exit;
  if FWallpaperRequest.Request(FSession.WallpaperNegotiated,FSession.CanSendRemoteInput,GetTickCount64) then
    FRemoteSessionForm.HideWallpaperItem.Enabled:=False;
end;
procedure TLetsAssistMainForm.WallpaperMessageReceived(const AMessage: UTF8String);
var E: TUiEvent;
begin
  if InterlockedIncrement(FPendingWallpaperMessages) > 8 then
  begin InterlockedDecrement(FPendingWallpaperMessages); Exit; end;
  E := TUiEvent.Create; E.EventKind := uekWallpaperMessage; E.Detail := AMessage;
  E.FileEpoch := InterlockedCompareExchange(FFileEpoch, 0, 0);
  FQueue.Enqueue(E);
end;
procedure TLetsAssistMainForm.GrayscaleFontsLabelClicked(Sender:TObject);
begin
  if GrayscaleFontsCheck.Enabled then GrayscaleFontsCheck.Checked:=not GrayscaleFontsCheck.Checked;
end;
procedure TLetsAssistMainForm.GrayscaleFontsChanged(Sender:TObject);
begin
  try SaveGrayscaleFontSmoothing(LetsAssistDataDirectory,GrayscaleFontsCheck.Checked);
  except on E:Exception do begin
    GrayscaleFontsCheck.OnChange:=nil;
    GrayscaleFontsCheck.Checked:=not GrayscaleFontsCheck.Checked;
    GrayscaleFontsCheck.OnChange:=@GrayscaleFontsChanged;
    Log(llWarning,'Could not save font smoothing preference: '+E.Message);
  end;end;
end;
procedure TLetsAssistMainForm.AlwaysAdministratorLabelClicked(Sender: TObject);
begin
  if AlwaysAdministratorCheck.Enabled then
    AlwaysAdministratorCheck.Checked := not AlwaysAdministratorCheck.Checked;
end;

procedure TLetsAssistMainForm.AlwaysAdministratorChanged(Sender: TObject);
begin
  try SaveAlwaysAdministrator(LetsAssistDataDirectory, AlwaysAdministratorCheck.Checked);
  except on E: Exception do begin
    AlwaysAdministratorCheck.OnChange := nil;
    AlwaysAdministratorCheck.Checked := not AlwaysAdministratorCheck.Checked;
    AlwaysAdministratorCheck.OnChange := @AlwaysAdministratorChanged;
    Log(llWarning, 'Could not save administrator startup preference: ' + E.Message);
    MessageDlg('Administrator privileges', 'Could not save this setting: ' + E.Message,
      mtError, [mbOK], 0);
  end; end;
  UpdateElevationBanner;
end;

procedure TLetsAssistMainForm.RestoreFontSmoothing;
var WasPending:Boolean;
begin
  if not Assigned(FFontSmoothing) or (GetTickCount64<FFontRestoreRetry) then Exit;
  WasPending:=FFontSmoothing.Pending;
  try
    FFontSmoothing.Restore;FFontRestoreRetry:=0;
    if WasPending then Log(llInfo,'Font smoothing: restore/recovery completed');
  except on E:Exception do begin
    FFontRestoreRetry:=GetTickCount64+10000;
    Log(llWarning,'Font smoothing restore deferred: '+E.Message);
  end;end;
end;
procedure TLetsAssistMainForm.RestoreWallpaper;
begin
  if Assigned(FWallpaperRequest) then FWallpaperRequest.Reset;
  if Assigned(FRemoteSessionForm) then FRemoteSessionForm.HideWallpaperItem.Checked := False;
  if Assigned(FWallpaper) then FWallpaper.Restore(GetTickCount64);
end;
procedure TLetsAssistMainForm.ApplyWallpaperMessage(const AMessage: string);
begin
  if not Assigned(FSession) or not FSession.WallpaperNegotiated then Exit;
  if FSessionRole = urReceiver then
  begin
    if Assigned(FWallpaper) then
      FWallpaper.Receive(FSession.WallpaperNegotiated,FSession.CanReceiveRemoteInput,
        AMessage,@SendWallpaperCommand)
    else if FSession.CanReceiveRemoteInput then begin
      Log(llWarning,'Wallpaper change failed: Wallpaper control unavailable');
      FSession.SendWallpaperMessage('error');
    end;
  end
  else if FSessionRole = urAssistant then
  begin
    if FWallpaperRequest.Receive(FSession.WallpaperNegotiated,AMessage) then
      MessageDlg(StrWallpaperFailed, mtWarning, [mbOK], 0);
    FRemoteSessionForm.HideWallpaperItem.Checked:=FWallpaperRequest.Hidden;
  end;
end;
procedure TLetsAssistMainForm.FilesClicked(Sender: TObject);
begin

  if Assigned(FFiles) and Assigned(FSession) and FSession.FilesNegotiated then
    FFiles.OpenBrowser;
end;

function TLetsAssistMainForm.SendFilePacket(const AMessage: UTF8String): Boolean;
begin
  Result := Assigned(FSession) and FSession.SendFileMessage(AMessage);
end;

procedure TLetsAssistMainForm.FileMessageReceived(const AMessage: UTF8String);
var E: TUiEvent;
begin
  if InterlockedIncrement(FPendingFileMessages) > 512 then
  begin InterlockedDecrement(FPendingFileMessages); Exit; end;
  E := TUiEvent.Create; E.EventKind := uekFileMessage; E.Detail := AMessage;
  E.FileEpoch := InterlockedCompareExchange(FFileEpoch, 0, 0);
  FQueue.Enqueue(E);
end;

procedure TLetsAssistMainForm.FilePriority(Foreground:Boolean);
begin if Assigned(FTransport) then FTransport.SetFileForeground(Foreground); end;
procedure TLetsAssistMainForm.FileActivity(const AMessage: UTF8String);
begin
  Log(llInfo, 'File transfer: ' + AMessage);
end;

procedure TLetsAssistMainForm.SessionLogLinesReceived(const ALines: UTF8String);
begin
  if Assigned(FLogArchive) then FLogArchive.Receive(ALines);
end;

procedure TLetsAssistMainForm.FinalizeDiagnosticLogs;
begin
  if Assigned(FLogArchive) then FLogArchive.Finalize;
end;

procedure TLetsAssistMainForm.NoteReceiverCongestion(
  const AFeedback: TVideoReceiverFeedback);
var
  Level: TVideoCongestionLevel;
  Reason: TVideoReceiverCongestionReason;
begin
  Level := VideoReceiverCongestionLevelWithReason(
    AFeedback.DisplayQueueMilliseconds,
    AFeedback.DecodedFramesPerSecondTenths,
    AFeedback.DisplayedFramesPerSecondTenths,
    AFeedback.StaleFramesReplacedSinceLastReport,
    AFeedback.CpuPercentTenths, Reason);
  Inc(FVideoReceiverCongestionReasonCounts[Reason]);
  if (Level <> FVideoAdaptation.LastReceiverCongestionLevel) or
    (Reason <> FVideoLastReceiverCongestionReason) then
  begin
    Log(llInfo, VideoReceiverPressureDiagnosticText(Level, Reason, AFeedback));
    FVideoLastReceiverCongestionReason := Reason;
  end;
  FVideoAdaptation.LastReceiverCongestionLevel := Level;
end;

{ What the session is measuring, written with the periodic telemetry.

  Twice these went out at the end of a session and twice they never arrived.
  The first attempt put them at the close of the teardown, which on the
  assisted machine runs after the connection has gone - the summary was
  written 27 ms after `Idle: Connection closed`. The second moved them to the
  disconnecting callback, on the reasoning that a stream still existed there.
  It does when this machine hangs up. It does not when the other one does,
  and the log of the attempt says so plainly: the assistant asked to
  disconnect at 17:13:50.723 and the connection was closed at 17:13:50.788,
  sixty-five milliseconds later. There is no moment at the end of a session
  that can be relied on, because the end may not be ours to choose.

  So they go with the telemetry, every five seconds, which arrives for the
  same reason every other periodic line does: the session is still running.
  The last one before a disconnect is at most five seconds short of final,
  and these are cumulative counters, so that costs a few frames of a
  thousands-strong count.

  Two lines rather than one. The sizes and the drops move constantly and
  belong in every sample; the pressure tally changes rarely, so it is written
  when it changes and is absent altogether from a session where nothing ever
  reported pressure - which is most of them, and is worth being able to see
  at a glance. }
procedure TLetsAssistMainForm.LogVideoMeasurements(
  const AEncoding: TVideoEncodingStatistics;
  const ABackpressure: TVideoBackpressureStatistics);
var
  KeyFramesSinceLastSample: QWord;
  Reason: TVideoReceiverCongestionReason;
  Tally: string;
begin
  KeyFramesSinceLastSample := 0;
  if AEncoding.KeyFramesProduced >= FVideoLastKeyFramesProduced then
    KeyFramesSinceLastSample := AEncoding.KeyFramesProduced -
      FVideoLastKeyFramesProduced;
  FVideoLastKeyFramesProduced := AEncoding.KeyFramesProduced;
  { The budget sits on the same line as the sizes it judges, because the
    comparison is the point and a reader should not have to go and find the
    third number somewhere else. }
  Log(llInfo, Format('Video frame sizes: %d key frames (%d since the last ' +
    'sample), largest %d bytes, average %d; largest packet %d. ' +
    'Backpressure: %d dropped, longest run %d, most pending at a drop %d ' +
    'bytes, budget %d',
    [AEncoding.KeyFramesProduced, KeyFramesSinceLastSample,
    AEncoding.LargestKeyFrameBytes,
    AEncoding.KeyFrameBytesProduced div
      QWord(Max(AEncoding.KeyFramesProduced, 1)),
    AEncoding.LargestPacketBytes,
    ABackpressure.FramesDropped, ABackpressure.LongestDropRun,
    ABackpressure.MaximumPendingBytesAtDrop,
    ABackpressure.PendingBytesBudget]));

  { Only the rules that actually fired. A count of the samples where nothing
    tripped is the length of the session and says nothing about it. }
  Tally := '';
  for Reason := Low(TVideoReceiverCongestionReason) to
    High(TVideoReceiverCongestionReason) do
    if (Reason <> vrcrClear) and
      (FVideoReceiverCongestionReasonCounts[Reason] > 0) then
    begin
      if Tally <> '' then
        Tally := Tally + ', ';
      Tally := Tally + VideoReceiverCongestionReasonName(Reason) + ' ' +
        IntToStr(FVideoReceiverCongestionReasonCounts[Reason]);
    end;
  if (Tally <> '') and (Tally <> FVideoReasonTallyLogged) then
  begin
    Log(llInfo, 'Receiver pressure so far: ' + Tally);
    FVideoReasonTallyLogged := Tally;
  end;
end;

{ Merged files older than thirty days, at every launch.

  Only files this application named and can date from that name are ever
  candidates, which is what makes it safe to point a delete loop at a
  directory. Anything else in there - a copy somebody renamed, a note, a file
  from a version that names things differently - is left where it is.

  At launch rather than after each session: it is the moment where a pause of
  a few milliseconds costs nobody anything, and a machine that runs for weeks
  gets the sweep every time it is started rather than never. }
procedure TLetsAssistMainForm.SweepOldMergedLogs;
var Removed: Integer;
begin
  try
    Removed := PruneDiagnosticLogs(LetsAssistDataDirectory,
      FCrashLogger.FileName, FCrashLogger.ApplicationFileName, Now);
    if Removed > 0 then
      Log(llInfo, Format('Removed %d diagnostic files older than 30 days', [Removed]));
  except
    on E: Exception do Log(llWarning, 'Log retention deferred: ' + E.Message);
  end;
end;

{ Stop remote control before a bounded diagnostic drain on application close. }
procedure TLetsAssistMainForm.ArchiveCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  if FElevationClosing and not FBackgroundClosing and not CanRestartElevated then
  begin
    FElevationClosing := False;
    FreeAndNil(FElevationRestart);
    CanClose := False;
    UpdateElevationBanner;
    MessageDlg('Restart postponed', 'A session or background operation has started. Finish it before restarting as administrator.', mtInformation, [mbOK], 0);
    Exit;
  end;
  if BeginArchiveDisconnect then
  begin FCloseAfterArchive := True; CanClose := False; Exit; end;
  if Assigned(FCrashLogger) and FCrashLogger.SessionActive and Assigned(FSession) then
  begin
    FCloseAfterArchive := True;
    CanClose := False;
    FSession.Disconnect('Application closing');
    Exit;
  end;
  FBackgroundClosing := True;FInternetControl.Cancel;FPasswordEntry.Close;
  StopRendezvousPresence;
  if Assigned(FRendezvousIdentityTask) then
  begin
    FRendezvousIdentityTask.Cancel;
    FRetiringThreads.Add(FRendezvousIdentityTask);
    FRendezvousIdentityTask := nil;
  end;
  if Assigned(FFiles) then FFiles.SetConnection(False, '', '');
  CanClose := (FRetiringThreads.Pending = 0) and (FileJobsPending = 0) and not FInternetControl.Pending;
  if not CanClose then
  begin
    UpdateShellStatus('Closing connections...');
    Enabled := False;
  end;
end;

procedure TLetsAssistMainForm.CloseAfterArchive(Data: PtrInt);
begin Close; end;

function TLetsAssistMainForm.BeginArchiveDisconnect: Boolean;
begin Result := Assigned(FLogArchive) and FLogArchive.BeginClose; end;

procedure TLetsAssistMainForm.StopDesktopForDiagnostics;
begin
  FRemoteInputCapture := False;
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.BeginSessionClose;
    FRemoteSessionForm.Hide;
  end;
  if FSession.CanSendRemoteInput or FSession.CanReceiveRemoteInput then
    FSession.RevokeControl('Session ending');
  StopVideoSession(True);
end;

procedure TLetsAssistMainForm.TickLogArchive;
begin if Assigned(FLogArchive) then FLogArchive.Tick; end;

procedure TLetsAssistMainForm.FlushPendingLogLines;
begin
  { Teardown must not dump diagnostic backlog ahead of essential control.
    The full file remains local even if no final batch can be delivered. }
end;

procedure TLetsAssistMainForm.SessionRemoteCursorStateReceived(
  const AState: TRemoteCursorState);
var
  UiEvent: TUiEvent;
begin
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekRemoteCursor;
  UiEvent.CursorState := AState;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.SessionVideoReceiverFeedbackReceived(
  const AFeedback: TVideoReceiverFeedback);
var
  UiEvent: TUiEvent;
begin
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekVideoReceiverFeedback;
  UiEvent.VideoFeedback := AFeedback;
  UiEvent.ReceivedTick := GetTickCount64;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.SessionVideoSenderActivityReceived(
  const AActivity: TVideoSenderActivity);
var
  UiEvent: TUiEvent;
begin
  UiEvent := TUiEvent.Create;
  UiEvent.EventKind := uekVideoSenderActivity;
  UiEvent.VideoSenderActivity := AActivity;
  UiEvent.ReceivedTick := GetTickCount64;
  FQueue.Enqueue(UiEvent);
end;

procedure TLetsAssistMainForm.LifecycleFailure(const Detail:string);
begin Log(llError,Detail);end;
procedure TLetsAssistMainForm.LifecycleStartFailure(const Detail:string);
begin if Assigned(FSession) then FSession.Disconnect(Detail);end;
function TLetsAssistMainForm.SessionResources:TSessionResources;
begin
  Result:=Default(TSessionResources);
  Result.Resolution:=FResolution;
  Result.Clipboard:=FClipboard;Result.Files:=FFiles;Result.Quality:=FVideoQuality;
  Result.Wallpaper:=FWallpaper;Result.WallpaperRequest:=FWallpaperRequest;
  Result.Diagnostics:=FLogArchive;Result.Logger:=FCrashLogger;
  if Assigned(FRemoteSessionForm) then begin
    Result.WallpaperItem:=FRemoteSessionForm.HideWallpaperItem;
    Result.SelectQuality:=@FRemoteSessionForm.SetVideoQualitySelection;
  end;
end;
procedure TLetsAssistMainForm.LifecycleAction(AAction:TSessionLifecycleAction;const T:TSessionTransition);
begin
  ApplySessionResourceAction(AAction,T,FSession,FSessionRole=urReceiver,SessionResources);
  case AAction of
    slaState:begin
      FSessionState:=T.State;
      FInternetControl.SessionChanged(T.State,FSessionRole=urAssistant,T.Detail);
      FSessionShellStatus:=SessionStateName(T.State)+' - '+T.Detail;RestoreShellStatus;
    end;
    slaFlushLogs:FlushPendingLogLines;
    slaStopDesktop:begin
      if T.LeftReady then RecordSecurityEvent(saeSessionClosed);
      FRemoteInputCapture:=False;
      try StopVideoSession(False);
      finally
        FLocalCursorInitialized:=False;FRemoteCursorAvailable:=False;
        FVideoAdaptation.RemoteVideoFeedbackAvailable:=False;
      end;
    end;
    slaFinishConnection:begin
            FSessionRole := urNone;
            FConsentExpiryTick := 0;
            { Whichever end this is, and however the session ended. The
              assistant is also brought back when its viewer closes, which
              usually happens first; this catches the assisted machine, and
              the assistant when a session ends without the viewer ever having
              opened. }
            if Assigned(FCrashLogger) and FCrashLogger.SessionActive then
              RotateOneTimePassword(nil);
            ReturnToBeingReachable;
    end;
    slaRestore:begin
      FRestoreAfterCleanup:=not FCloseAfterArchive;
      if FCloseAfterArchive then Application.QueueAsyncCall(@CloseAfterArchive,0);
    end;
    slaPassword:PromptForTemporaryPassword;
    slaClosePrompt:FPasswordEntry.Close;
    slaStartDiagnostics:begin
      FRestoreAfterCleanup:=False;FInternetControl.MarkActive;
      if FSessionRole=urReceiver then RecordSecurityEvent(saeReceiverSessionReady)
      else if FSessionRole=urAssistant then RecordSecurityEvent(saeAssistantSessionReady);
      FNextPingTick:=GetTickCount64+LETSASSIST_HEARTBEAT_INTERVAL_MS;
      FDeferredLogBatch:='';
    end;
    slaStartDesktop:begin
            if FSessionRole = urAssistant then
            begin
              StartVideoReceive;
              { The viewer is shown at its final size when the first video frame
                supplies the remote aspect ratio. Keep Home available while waiting. }
              if Assigned(FRemoteSessionForm) then
                FRemoteSessionForm.ShowRemoteWindow;
              FAutomaticFlow.Reset;
              try
                FAutomaticFlow.RequestControl(FSession);
              except
                on E: Exception do
                  Log(llError, 'Automatic control request failed: ' +
                    E.Message);
              end;
            end
            else if FSessionRole = urReceiver then
            begin
              if Assigned(FSession) and FSession.CanStartVideoSend then
                StartVideoSend;
              { And out of the way here as well. The person being helped is
                about to watch somebody work on their own desktop; a window
                saying what their identity and password are is the last thing
                that should be sitting in front of it. They are not left
                without a sign that a session is running - the strip across
                the screen says so, and it is not this window's job to repeat
                it. }
              WindowState := wsMinimized;
            end;
    end;
  end;
end;

procedure TLetsAssistMainForm.DrainUiEvents;
const
  LOG_LEVEL_NAMES: array[TLogLevel] of string = (
    'DEBUG', 'INFO', 'WARN', 'ERROR'
  );
var
  AuthenticationFailureCount: Cardinal;
  CurrentSessionState: TSessionState;
  PreviousState: TSessionState;
  UiEvent: TUiEvent;
begin
  if not Assigned(FQueue) then
    Exit;
  UiEvent := FQueue.Dequeue;
  while Assigned(UiEvent) do
  begin
    case UiEvent.EventKind of
      uekVideoCodecMessage:
      begin
        InterlockedDecrement(FPendingCodecMessages);
        if (UiEvent.FileEpoch=InterlockedCompareExchange(FFileEpoch,0,0)) and Assigned(FCodecSelection) then begin
          SyncCodecSelection;FCodecSelection.Receive(UiEvent.Detail,GetTickCount64);SyncCodecSelection;
        end;
      end;
      uekScreenResolutionMessage:
      begin
        InterlockedDecrement(FPendingResolutionMessages);
        if UiEvent.FileEpoch=InterlockedCompareExchange(FFileEpoch,0,0) then
          ApplyScreenResolutionMessage(UiEvent.Detail);
      end;
      uekVideoQualityMessage:
      begin
        InterlockedDecrement(FPendingVideoQualityMessages);
        if UiEvent.FileEpoch = InterlockedCompareExchange(FFileEpoch, 0, 0) then
          ApplyVideoQualityMessage(UiEvent.Detail);
      end;
      uekWallpaperMessage:
      begin
        InterlockedDecrement(FPendingWallpaperMessages);
        if UiEvent.FileEpoch = InterlockedCompareExchange(FFileEpoch, 0, 0) then
          ApplyWallpaperMessage(UiEvent.Detail);
      end;
      uekFileMessage:
      begin
        InterlockedDecrement(FPendingFileMessages);
        if Assigned(FFiles) and Assigned(FSession) and
          (UiEvent.FileEpoch = InterlockedCompareExchange(FFileEpoch, 0, 0)) then
        begin
          FFiles.SetConnection(FSession.FilesNegotiated, FSession.PeerName, FLocalName, FSessionRole=urReceiver);
          FFiles.ReceivePacket(UiEvent.Detail);
        end;
      end;
      uekLog:
        MemoLog.Lines.Add(FormatDateTime('hh:nn:ss.zzz', Now) + ' [' +
          LOG_LEVEL_NAMES[UiEvent.LogLevel] + '] ' + UiEvent.Detail);
      uekState:
        begin
          PreviousState:=FSessionState;
          if Assigned(FSession) and (FSessionRole = urReceiver) then
          begin
            AuthenticationFailureCount := FSession.AuthenticationFailureCount;
            if AuthenticationFailureCount >
              FLastAuthenticationFailureCount then
              RecordSecurityEvent(saeReceiverAuthenticationIncomplete);
            FLastAuthenticationFailureCount := AuthenticationFailureCount;
          end;
          if (UiEvent.SessionState = ssListening) and
            (PreviousState <> ssListening) and
            (FSessionRole = urReceiver) then
            RecordSecurityEvent(saeReceiverListening);
          if (UiEvent.SessionState = ssAwaitingConsent) and
            (PreviousState <> ssAwaitingConsent) then
          begin
            if FSessionRole = urReceiver then
              RecordSecurityEvent(saeReceiverAuthenticated)
            else if FSessionRole = urAssistant then
              RecordSecurityEvent(saeAssistantAuthenticated);
          end;
          CurrentSessionState:=ssIdle;
          if Assigned(FSession) then CurrentSessionState:=FSession.State;
          FLifecycle.Apply(UiEvent.SessionState,CurrentSessionState,UiEvent.Detail);
          if (UiEvent.SessionState = ssAwaitingConsent) and
            (FSessionRole = urReceiver) and Assigned(FSession) and
            FSession.CanGrantConsent then
          begin
            { Keep automatic approval after successful authentication. }
            FConsentExpiryTick := 0;
            try
              FAutomaticFlow.AcceptSession(FSession);
            except
              on E: Exception do
                Log(llError, 'Automatic consent failed: ' + E.Message);
            end;
          end;
        end;
      uekMessage:
        begin
          MemoLog.Lines.Add(FormatDateTime('hh:nn:ss.zzz', Now) +
            ' [MESSAGE] ' + MessageTypeName(UiEvent.MessageType) + ': ' +
            UiEvent.Detail);
          if (UiEvent.MessageType = mtVideoReceiveReady) and
            (FSessionRole = urReceiver) and Assigned(FSession) and
            FSession.CanStartVideoSend then
            StartVideoSend;
          if (UiEvent.MessageType = mtVideoKeyFrameRequest) and
            (FSessionRole = urReceiver) and
            Assigned(FVideoEncodingPipeline) and Assigned(FVideoChangeSink) then
          begin
            try
              FVideoEncodingPipeline.RequestKeyFrame;
              FVideoChangeSink.RequestRefreshFrame;
              Log(llInfo,
                'Fresh H.264 key frame scheduled for the next capture');
            except
              on E: Exception do
                Log(llError, 'Cannot schedule a video key frame: ' + E.Message);
            end;
          end;
          if (UiEvent.MessageType = mtControlRequest) and
            (FSessionRole = urReceiver) then
          begin
            try
              if FAutomaticFlow.AcceptControl(FSession) then
                LogRemoteInputPrivilegeBoundary;
            except
              on E: Exception do
                Log(llError, 'Automatic control grant failed: ' + E.Message);
            end;
          end;
          if UiEvent.MessageType in [mtControlDenied, mtControlRevoked] then
            FRemoteInputCapture := False;
        end;
      uekClipboard:
        if Assigned(FClipboard) and Assigned(FSession) then
          FClipboard.ApplyRemote(FSession.CanExchangeClipboard,UiEvent.ClipboardText);
      uekRemoteCursor:
        begin
          FRemoteCursorState := UiEvent.CursorState;
          FRemoteCursorAvailable := True;
          if Assigned(FRemoteSessionForm) then
            FRemoteSessionForm.SetRemoteCursorState(FRemoteCursorState);
        end;
      uekVideoSenderActivity:
        if (FSessionState = ssReady) and (FSessionRole = urAssistant) and
          Assigned(FVideoReceiverControl) then
          FVideoReceiverControl.NoteSenderActivity(
            UiEvent.VideoSenderActivity, UiEvent.ReceivedTick);
      uekVideoReceiverFeedback:
        begin
          if Assigned(FVideoChangeSink) then NoteReceiverCongestion(UiEvent.VideoFeedback);
          ApplyVideoSenderFeedback(FVideoAdaptation, SenderVideoParts,
            UiEvent.VideoFeedback, GetTickCount64, UiEvent.ReceivedTick);
        end;
    end;
    UiEvent.Free;
    UiEvent := FQueue.Dequeue;
  end;
  UpdateButtons;
end;

procedure TLetsAssistMainForm.UpdateButtons;
var
  Available: Boolean;
  CanRequestRemoteControl: Boolean;
  CanSendRemoteInput: Boolean;
  ControlRequestPending: Boolean;
begin
  { Shutdown can stop video after the connection coordinators are released. }
  if FBackgroundClosing then Exit;
  FConnectButton.Enabled:=ConnectionAvailable(ConnectionAvailability);
  FRemoteIdEdit.Enabled:=FConnectButton.Enabled;
  Available := Assigned(FSession);
  UpdateElevationBanner;
  SendDiagnosticLogsCheck.Enabled := not Available or (FSession.State in [ssIdle, ssListening, ssFailed]);
  SendDiagnosticLogsLabel.Enabled := SendDiagnosticLogsCheck.Enabled;
  GrayscaleFontsCheck.Enabled := SendDiagnosticLogsCheck.Enabled;
  GrayscaleFontsLabel.Enabled := GrayscaleFontsCheck.Enabled;
  CanRequestRemoteControl := False;
  CanSendRemoteInput := False;
  ControlRequestPending := False;
  if Available then
  begin
    CanRequestRemoteControl := FSession.CanRequestControl;
    CanSendRemoteInput := FSession.CanSendRemoteInput;
    ControlRequestPending := FSession.IsControlRequestPending;
  end;
  { Monitor selection is available while listening, but never during capture. }
  if Assigned(FMonitorSelection) then
    FMonitorSelection.UpdateEnabled(FSessionState in [ssIdle,ssListening,ssFailed]);
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.SetControlState(CanRequestRemoteControl,
      ControlRequestPending, CanSendRemoteInput);
    if Available and (FSessionRole = urAssistant) and
      (FSessionState = ssReady) and Assigned(FVideoReceivePipeline) then
      FRemoteSessionForm.SetSessionState(
        StrViewerActive,
        True)
    else
      FRemoteSessionForm.SetSessionState('Remote screen unavailable', False);
  end;
end;

function TLetsAssistMainForm.ReceiverPresentationFeedback:TVideoPresentationFeedback;
begin
  Result:=Default(TVideoPresentationFeedback);
  Result.Active:=Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm);
  if Result.Active then begin
    Result.FramesPresented:=FRemoteSessionForm.VideoPresenterFramesPresented;
    Result.FramesReplaced:=FRemoteSessionForm.VideoPresenterFramesReplaced;
    Result.LastQueueAgeMilliseconds:=FRemoteSessionForm.VideoPresenterLastQueueAgeMilliseconds;
  end;
end;

procedure TLetsAssistMainForm.TimerUiTimer(Sender: TObject);
var
  AsyncDecoderStatistics: TAsyncVideoDecoderStatistics;
  EncodingStatistics: TVideoEncodingStatistics;
  CurrentDecoderName: string;
  CurrentEncoderName: string;
  DisplayedFrameCount: QWord;
  LatestFrameStatistics: TLatestVideoFrameStatistics;
  ControlStatistics: TControlTransportStatistics;
  ControlBusyAge: QWord;
  NowTick: QWord;
  OutputPixels: QWord;
  InputPixels: QWord;
  ScalingTenths: QWord;
  ProcessorTenthsPerMegapixel: QWord;
  ProcessResourceSnapshot: TProcessResourceSnapshot;
  ProcessResourceStatistics: TProcessResourceStatistics;
  RateSnapshot: TVideoRateSnapshot;
  RateStatistics: TVideoRateStatistics;
  RecoveryFrameQueued: Boolean;
  SenderActivity: TVideoSenderActivity;
  RecoveryStatistics: TVideoRecoveryStatistics;
  VideoStatistics: TCaptureWorkerStatistics;
  RateStatisticsValid: Boolean;
  UiTimerGap: QWord;
begin
  PollInternet;
  if Assigned(FRetiringThreads) and (FRetiringThreads.Pending = 0) and (FileJobsPending = 0) and
    not FInternetControl.CleanupPending then
  begin
    if FBackgroundClosing then
    begin
      TimerUi.Enabled := False;
      Application.QueueAsyncCall(@CloseAfterArchive, 0);
      Exit;
    end;
    if FRestoreAfterCleanup then
    begin
      FRestoreAfterCleanup := False;
      RestoreMainWindow;
    end;
  end;
  if FBackgroundClosing then Exit;
  UpdateElevationBanner;
  NowTick := GetTickCount64;
  if (FVideoStartTick > 0) and (FVideoLastUiTimerTick > 0) and
    (NowTick >= FVideoLastUiTimerTick) then
  begin
    UiTimerGap := NowTick - FVideoLastUiTimerTick;
    if UiTimerGap > FVideoMaximumUiTimerGapMilliseconds then
      FVideoMaximumUiTimerGapMilliseconds := UiTimerGap;
  end;
  FVideoLastUiTimerTick := NowTick;
  DrainUiEvents;
  if Assigned(FSession) then
    FSession.CheckAuthenticationTimeout(GetTickCount64);
  if Assigned(FFiles) and Assigned(FSession) then
  begin
    FFiles.SetConnection(FSession.FilesNegotiated, FSession.PeerName, FLocalName, FSessionRole=urReceiver);
    FRemoteSessionForm.ButtonFiles.Enabled := FSession.FilesNegotiated;
  end;
  if Assigned(FSession) and Assigned(FRemoteSessionForm) then
  begin
    SyncCodecSelection;
    if Assigned(FCodecSelection) then FCodecSelection.Poll(GetTickCount64);
    FVideoQuality.Poll(GetTickCount64);
    if Assigned(FResolutionMenu) then FResolutionMenu.Update(FSession.ScreenResolutionNegotiated,
      (FSessionRole=urAssistant) and FSession.CanSendRemoteInput,GetTickCount64);
    FRemoteSessionForm.VideoQualityMenu.Enabled := FSession.VideoQualityNegotiated and
      (FSessionRole = urAssistant) and not FVideoQuality.Pending;
    FWallpaperRequest.Poll(GetTickCount64);
    FRemoteSessionForm.HideWallpaperItem.Enabled := FWallpaperRequest.Available(
      FSession.WallpaperNegotiated,FSession.CanSendRemoteInput);
    if FSession.State <> ssReady then RestoreWallpaper;
  end;
  RenderLatestRemoteFrame;
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.RefreshVideoPresenterStatistics;
    if Assigned(FSession) and (FSession.State = ssReady) and
      (FSessionRole = urAssistant) and Assigned(FVideoAsyncDecoder) and
      Assigned(FRemoteFrameBuffer) and FRemoteSessionForm.QualityMonitorSampleDue(NowTick) then
    begin
      AsyncDecoderStatistics := FVideoAsyncDecoder.Statistics;
      LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
      DisplayedFrameCount := LatestFrameStatistics.FramesDisplayed;
      if Assigned(FRemotePresenterSink) then
        DisplayedFrameCount := FRemoteSessionForm.VideoPresenterFramesPresented;
      FRemoteSessionForm.UpdateQualityMonitor(NowTick, AsyncDecoderStatistics.BytesReceived,
        DisplayedFrameCount, CodecMonitorName(FSession.NegotiatedVideoCodec,FCodecSelection.BackendProfile),
        QualityMonitorNetBird,FSessionRendezvous,QualityMonitorProxy,
        DecoderMonitorName(AsyncDecoderStatistics.DecoderBackend));
    end;
    FRemoteSessionForm.RefreshPointerCursor;
    if FRemoteSessionForm.VideoPresenterResizeCount >
      FRemotePresenterResizeCountLogged then
    begin
      FRemotePresenterResizeCountLogged :=
        FRemoteSessionForm.VideoPresenterResizeCount;
      Log(llInfo, Format('Assistant presentation resized from cached GPU ' +
        'frame in %d ms (max %d ms, %d resizes)',
        [FRemoteSessionForm.VideoPresenterLastResizeMilliseconds,
        FRemoteSessionForm.VideoPresenterMaximumResizeMilliseconds,
        FRemotePresenterResizeCountLogged]));
    end;
    if FRemoteSessionForm.VideoPresenterTargetRebinds >
      FRemotePresenterTargetRebindsLogged then
    begin
      FRemotePresenterTargetRebindsLogged :=
        FRemoteSessionForm.VideoPresenterTargetRebinds;
      if Assigned(FVideoReceiverControl) then FVideoReceiverControl.TargetRecreated;
      Log(llInfo, Format('Assistant presenter rebound to recreated video ' +
        'window without leaving the GPU path (%d rebinds)',
        [FRemotePresenterTargetRebindsLogged]));
    end;
  end;
  UpdateRemoteControlCursorOverlay;
  UpdateSessionIndicator;
  MaintainAutomaticListening;
  ApplyPendingProxy;
  CollectRendezvousIdentity;
  ReportRendezvousPresence;
  PollLanIdentity;
  UpdateConnectionLeds;
  if not Assigned(FVideoCaptureWorker) then RestoreFontSmoothing;
  if GetTickCount64 >= FThemePoll then
  begin
    FThemePoll := GetTickCount64 + 2000;
    if (FThemeMode = 2) and SetApplicationTheme(2) then RefreshApplicationTheme;
  end;
  ResumePublicReceiver;
  CollectTokenVerification;
  TickLogArchive;
  if (FShellStatusHoldTick > 0) and (NowTick >= FShellStatusHoldTick) then
    RestoreShellStatus;
  if (FSessionState = ssReady) and (FSessionRole = urReceiver) then
    SendLocalCursorState;
  if Assigned(FClipboard) then FClipboard.Poll(FSession.CanExchangeClipboard,NowTick);
  if Assigned(FVideoCaptureWorker) then
  begin
    VideoStatistics := FVideoCaptureWorker.Statistics;
    if VideoStatistics.BackendName <> FVideoCaptureBackendNameLogged then
    begin
      if FVideoCaptureBackendNameLogged = '' then
        Log(llInfo, 'Screen capture backend active: ' +
          VideoStatistics.BackendName)
      else
        Log(llWarning, Format('Screen capture backend changed: %s -> %s '
          + '(%d changes)', [FVideoCaptureBackendNameLogged,
          VideoStatistics.BackendName, VideoStatistics.BackendChanges]));
      FVideoCaptureBackendNameLogged := VideoStatistics.BackendName;
    end;
    if Assigned(FVideoEncodingPipeline) then
      EncodingStatistics := FVideoEncodingPipeline.Statistics
    else
      EncodingStatistics := Default(TVideoEncodingStatistics);
    if VideoStatistics.State = cwsFailed then
    begin
      Log(llError, 'Screen video failed: ' + VideoStatistics.LastError);
      FVideoFailureReported := True;
      StopVideoSession(False);
      if Assigned(FSession) and (FSessionState = ssReady) then
        FSession.Disconnect('Screen video failed');
    end;
    if Assigned(FVideoCaptureWorker) and
      (VideoStatistics.FramesCaptured > 0) and
      not FVideoSubmissionLogged then
    begin
      FVideoSubmissionLogged := True;
      if VideoStatistics.StartupGateUsed then
        Log(llInfo, Format('Font smoothing: capture startup paint wait %d ms, timed out=%s; %s',
          [VideoStatistics.StartupWaitMilliseconds, BoolToStr(VideoStatistics.StartupWaitTimedOut,True),
           VideoStatistics.StartupDetails]));
      Log(llInfo, Format('First screen frame submitted via %s',
        [VideoStatistics.BackendName]));
    end;
    if Assigned(FVideoCaptureWorker) and
      (EncodingStatistics.PacketsProduced > 0) and
      not FVideoFirstFrameLogged then
    begin
      FVideoFirstFrameLogged := True;
      if Assigned(FVideoLatestFrameEncoder) then
        FVideoLatestFrameEncoder.ReleaseRecoveryFrame;
      Log(llInfo, Format('First encoded video packet produced: %dx%d, %d bytes',
        [EncodingStatistics.ConfiguredWidth,
        EncodingStatistics.ConfiguredHeight,
        EncodingStatistics.BytesProduced]));
    end;
    if Assigned(FVideoCaptureWorker) and
      (EncodingStatistics.FramesSubmitted >=
        VIDEO_ENCODER_NO_OUTPUT_PRIMARY_FRAME_LIMIT) and
      (EncodingStatistics.PacketsProduced = 0) then
    begin
      if not FVideoNoOutputFallbackRequested and
        Assigned(FVideoFallbackEncoder) and
        FVideoFallbackEncoder.RequestFallback(
        'primary encoder produced no startup packets') then
      begin
        FVideoNoOutputFallbackRequested := True;
        FVideoNoOutputFallbackRequestTick := NowTick;
        RecoveryFrameQueued := Assigned(FVideoLatestFrameEncoder) and
          FVideoLatestFrameEncoder.RetryRecoveryFrame;
        if Assigned(FVideoChangeSink) then
          FVideoChangeSink.RequestRefreshFrame;
        Log(llWarning, Format('H.264 hardware encoder produced no packets ' +
          'after %d submitted frames at %dx%d; software fallback requested ' +
          'without disconnecting (cached frame queued: %s)',
          [EncodingStatistics.FramesSubmitted,
          EncodingStatistics.ConfiguredWidth,
          EncodingStatistics.ConfiguredHeight,
          BoolToStr(RecoveryFrameQueued, True)]));
      end
      else if FVideoNoOutputFallbackRequested and
        (NowTick >= FVideoNoOutputFallbackRequestTick +
        VIDEO_ENCODER_NO_OUTPUT_FALLBACK_GRACE_MS) then
      begin
        Log(llError, Format('H.264 encoder still produced no packets %d ms ' +
          'after software fallback request',
          [VIDEO_ENCODER_NO_OUTPUT_FALLBACK_GRACE_MS]));
        StopVideoSession(False);
        if Assigned(FSession) and (FSessionState = ssReady) then
          FSession.Disconnect('H.264 encoder fallback produced no packets');
      end;
    end;
    if Assigned(FVideoCaptureWorker) and
      CaptureStartupTimedOut(VideoStatistics, GetTickCount64) then
    begin
      Log(llError, Format('Screen capture produced no frames in 10 seconds ' +
        'via %s (%d unavailable)', [VideoStatistics.BackendName,
        VideoStatistics.FramesUnavailable]));
      StopVideoSession(False);
      if Assigned(FSession) and (FSessionState = ssReady) then
        FSession.Disconnect('Screen capture produced no frames');
    end;
  end;
  if Assigned(FVideoReceivePipeline) and FVideoReceivePipeline.Failed then
  begin
    Log(llError, 'Remote video failed: ' +
      FVideoReceivePipeline.ErrorDetail);
    StopVideoSession(False);
    if Assigned(FSession) and (FSessionState = ssReady) then
      FSession.Disconnect('Remote video failed');
  end;
  if (FSessionState = ssReady) and (FSessionRole = urReceiver) and
    Assigned(FSession) and Assigned(FVideoCaptureWorker) and
    Assigned(FVideoChangeSink) and Assigned(FVideoEncodingPipeline) and
    FSession.CanSendVideoSenderActivity and
    (NowTick >= FNextVideoSenderActivityTick) then
  begin
    SenderActivity := BuildVideoSenderActivity(NowTick,
      FVideoCaptureWorker.Statistics, FVideoChangeSink.Statistics,
      FVideoEncodingPipeline.Statistics, FSession.PendingVideoBytes);
    try
      FSession.SendVideoSenderActivity(SenderActivity);
    except
      on E: Exception do
        Log(llWarning, 'Video sender activity could not be sent: ' + E.Message);
    end;
    FNextVideoSenderActivityTick := NowTick + VIDEO_SENDER_ACTIVITY_INTERVAL_MS;
  end;
  if (FSessionState = ssReady) and (FSessionRole = urAssistant) and
    Assigned(FSession) and Assigned(FVideoReceivePipeline) and
    Assigned(FVideoReceiverControl) and Assigned(FRemoteFrameBuffer) then
    FVideoReceiverControl.Poll(NowTick,FRemoteFrameBuffer.Statistics,FVideoAsyncDecoder,
      ReceiverPresentationFeedback,FVideoLastCpuPercentTenths,FSession.CanSendVideoReceiverFeedback);
  if (FSessionState = ssReady) and (FSessionRole = urReceiver) and
    (FNextVideoFlowTelemetryTick > 0) and
    (NowTick >= FNextVideoFlowTelemetryTick) and
    Assigned(FSession) and Assigned(FVideoEncodingPipeline) and
    Assigned(FVideoLatestFrameEncoder) and Assigned(FVideoChangeSink) then
  begin
    ObserveVideoSenderFlow(FVideoAdaptation, SenderVideoParts, NowTick,
      FVideoStartTick, @Log);
    FNextVideoFlowTelemetryTick := NowTick +
      VIDEO_FLOW_TELEMETRY_INTERVAL_MS;
  end;
  if (FSessionState = ssReady) and (FNextVideoTelemetryTick > 0) and
    (NowTick >= FNextVideoTelemetryTick) then
  begin
    if Assigned(FTransport) then
    begin
      ControlStatistics := FTransport.ControlSendStatistics;
      ControlBusyAge := 0;
      if (ControlStatistics.BusySinceTick > 0) and
        (NowTick >= ControlStatistics.BusySinceTick) then
        ControlBusyAge := NowTick - ControlStatistics.BusySinceTick;
      Log(llInfo, Format('QUIC control: pending %d bytes/%d sends, submitted/completed %d/%d bytes, '
        + 'busy %d ms, max send age %d ms, peak %d bytes, canceled/failed %d/%d, '
        + 'diagnostic deferrals %d, priority applied %s',
        [ControlStatistics.PendingBytes, ControlStatistics.PendingSends,
        ControlStatistics.SubmittedBytes, ControlStatistics.CompletedBytes,
        ControlBusyAge, ControlStatistics.MaximumSendAgeMilliseconds,
        ControlStatistics.MaximumPendingBytes, ControlStatistics.CanceledSends,
        ControlStatistics.FailedSends, ControlStatistics.DiagnosticDeferrals,
        BoolToStr(ControlStatistics.PriorityApplied, True)]));
    end;
    ProcessResourceStatistics := Default(TProcessResourceStatistics);
    if CaptureCurrentProcessResourceSnapshot(ProcessResourceSnapshot) then
    begin
      if FProcessResourceSnapshotValid and
        CalculateProcessResourceStatistics(FProcessResourceSnapshot,
        ProcessResourceSnapshot, ProcessResourceStatistics) then
        Log(llInfo, Format('Process resources: CPU %d.%d%%, working set ' +
          '%d KiB, private %d KiB',
          [ProcessResourceStatistics.CpuPercentTenths div 10,
          ProcessResourceStatistics.CpuPercentTenths mod 10,
          ProcessResourceStatistics.WorkingSetBytes div 1024,
          ProcessResourceStatistics.PrivateBytes div 1024]));
      FProcessResourceSnapshot := ProcessResourceSnapshot;
      FProcessResourceSnapshotValid := True;
      { The feedback tick runs faster than this sample; CPU moves slowly
        enough that carrying the last value forward is accurate enough. }
      FVideoLastCpuPercentTenths :=
        ClampToWord(ProcessResourceStatistics.CpuPercentTenths);
    end;
    if (FSessionRole = urReceiver) and
      Assigned(FVideoEncodingPipeline) and
      Assigned(FVideoBackpressureSink) and Assigned(FVideoChangeSink) and
      Assigned(FSession) then
    begin
      CurrentEncoderName := FVideoEncoder.EncoderName;
      if CurrentEncoderName <> FVideoEncoderNameLogged then
      begin
        Log(llWarning, 'Video encoder changed: ' + CurrentEncoderName);
        FVideoEncoderNameLogged := CurrentEncoderName;
      end;
      ObserveVideoSenderSample(FVideoAdaptation, SenderVideoParts, NowTick,
        FVideoStartTick, ProcessResourceStatistics, WindowsDisplaySessionKindName, @Log);
      LogVideoMeasurements(FVideoEncodingPipeline.Statistics, FVideoBackpressureSink.Statistics);
    end
    else if (FSessionRole = urAssistant) and
      Assigned(FRemoteFrameBuffer) then
    begin
      LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
      DisplayedFrameCount := LatestFrameStatistics.FramesDisplayed;
      if Assigned(FVideoReceiverControl) then
      begin
        RecoveryStatistics := FVideoReceiverControl.Statistics;
        Log(llInfo, Format('Video watchdog: healthy idle %s, activity reports %d, '
          + 'idle observations %d, recovery requests %d',
          [BoolToStr(RecoveryStatistics.HealthyIdle, True),
          RecoveryStatistics.SenderActivityReports,
          RecoveryStatistics.HealthyIdleObservations,
          RecoveryStatistics.AutomaticRequestsIssued]));
      end;
      if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
        DisplayedFrameCount := FRemoteSessionForm.VideoPresenterFramesPresented;
      Log(llInfo, Format('Video decoder mirror: GUI sample age %d ms ' +
        '(max %d), decoded %d, GUI samples %d, mirror replacements %d',
        [LatestFrameStatistics.LastDisplayQueueLatencyMilliseconds,
        LatestFrameStatistics.MaximumDisplayQueueLatencyMilliseconds,
        LatestFrameStatistics.FramesReceived,
        LatestFrameStatistics.FramesDisplayed,
        LatestFrameStatistics.FramesReplaced]));
      if Assigned(FVideoAsyncDecoder) then
      begin
        { The decoder only reports whether DXVA actually engaged once its
          transform exists, so this is logged when it changes rather than at
          startup. A CPU fallback names the reason it happened. }
        CurrentDecoderName := FVideoAsyncDecoder.DecoderName;
        if CurrentDecoderName <> FVideoDecoderNameLogged then
        begin
          Log(llInfo, 'Assistant video decoder: ' + CurrentDecoderName);
          FVideoDecoderNameLogged := CurrentDecoderName;
        end;
        AsyncDecoderStatistics := FVideoAsyncDecoder.Statistics;
        Log(llInfo, Format('Assistant decode worker: decoded %d, pending age ' +
          '%d ms, queue age %d ms (max %d), decode call %d ms (max %d), ' +
          'queued max %d commands/%d bytes, admissible %d (decode EWMA %d ms), ' +
          'overflow drops %d, skipped %d, key-frame requests %d',
          [AsyncDecoderStatistics.PacketsDecoded,
          FVideoAsyncDecoder.PendingQueueAgeMilliseconds,
          AsyncDecoderStatistics.LastQueueAgeMilliseconds,
          AsyncDecoderStatistics.MaximumQueueAgeMilliseconds,
          AsyncDecoderStatistics.LastDecodeCallMilliseconds,
          AsyncDecoderStatistics.MaximumDecodeCallMilliseconds,
          AsyncDecoderStatistics.MaximumQueuedCommands,
          AsyncDecoderStatistics.MaximumQueuedBytes,
          AsyncDecoderStatistics.AdmissibleQueuedCommands,
          AsyncDecoderStatistics.SmoothedDecodeCallMilliseconds,
          AsyncDecoderStatistics.PacketsDroppedOnOverflow,
          AsyncDecoderStatistics.PacketsSkippedAwaitingKeyFrame,
          AsyncDecoderStatistics.KeyFrameRequests]));
      end;
      { A presenter that accepts frames and shows none is silent by nature:
        the only trace is a counter that stops moving, which has to be noticed
        across samples. Say it plainly instead. }
      if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
      begin
        if (FRemoteSessionForm.VideoPresenterFramesQueued >
          FVideoLastPresenterFramesQueued) and
          (FRemoteSessionForm.VideoPresenterFramesPresented =
          FVideoLastPresenterFramesPresented) and
          (FVideoLastPresenterFramesPresented > 0) then
          Log(llWarning, Format('Assistant presentation is stalled: %d frames '
            + 'queued since the last sample, none presented; still at %d '
            + '(latency waits timed out %d, occluded presents %d)',
            [FRemoteSessionForm.VideoPresenterFramesQueued -
            FVideoLastPresenterFramesQueued,
            FRemoteSessionForm.VideoPresenterFramesPresented,
            FRemoteSessionForm.VideoPresenterLatencyWaitTimeouts,
            FRemoteSessionForm.VideoPresenterOccludedPresents]));
        FVideoLastPresenterFramesQueued :=
          FRemoteSessionForm.VideoPresenterFramesQueued;
        FVideoLastPresenterFramesPresented :=
          FRemoteSessionForm.VideoPresenterFramesPresented;
      end;
      if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
        Log(llInfo, Format('Assistant presenter worker: queued/presented/' +
          'replaced %d/%d/%d, target rebinds %d, queue age %d ms (max %d), video processor ' +
          '%d ms (max %d), DXGI Present %d ms (max %d), ' +
          'latency waits timed out %d, occluded presents %d, ' +
          'max UI timer gap %d ms',
          [FRemoteSessionForm.VideoPresenterFramesQueued,
          FRemoteSessionForm.VideoPresenterFramesPresented,
          FRemoteSessionForm.VideoPresenterFramesReplaced,
          FRemoteSessionForm.VideoPresenterTargetRebinds,
          FRemoteSessionForm.VideoPresenterLastQueueAgeMilliseconds,
          FRemoteSessionForm.VideoPresenterMaximumQueueAgeMilliseconds,
          FRemoteSessionForm.VideoPresenterLastProcessorMilliseconds,
          FRemoteSessionForm.VideoPresenterMaximumProcessorMilliseconds,
          FRemoteSessionForm.VideoPresenterLastPresentMilliseconds,
          FRemoteSessionForm.VideoPresenterMaximumPresentMilliseconds,
          FRemoteSessionForm.VideoPresenterLatencyWaitTimeouts,
          FRemoteSessionForm.VideoPresenterOccludedPresents,
          FVideoMaximumUiTimerGapMilliseconds]));
      { The scaling geometry, on its own line because it is the measurement
        that separates a proportionate cost from a lost acceleration path. The
        video processor is configured for one input size and one output size,
        and going full screen in a Remote Desktop session multiplies the output
        while the input stays at the remote desktop's resolution. If the cost
        per megapixel holds steady between the two states the blit is simply
        being asked for more pixels; if it jumps, the path stopped being
        accelerated somewhere above a threshold, and that is a different
        problem with a different fix. }
      if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) and
        (FRemoteSessionForm.VideoPresenterOutputWidth > 0) and
        (FRemoteSessionForm.VideoPresenterOutputHeight > 0) then
      begin
        InputPixels := QWord(FRemoteSessionForm.VideoPresenterInputWidth) *
          FRemoteSessionForm.VideoPresenterInputHeight;
        OutputPixels := QWord(FRemoteSessionForm.VideoPresenterOutputWidth) *
          FRemoteSessionForm.VideoPresenterOutputHeight;
        ScalingTenths := 0;
        if InputPixels > 0 then
          ScalingTenths := (OutputPixels * 10) div InputPixels;
        ProcessorTenthsPerMegapixel :=
          (FRemoteSessionForm.VideoPresenterLastProcessorMilliseconds *
          10 * 1048576) div OutputPixels;
        Log(llInfo, Format('Assistant scaling: %dx%d -> %dx%d ' +
          '(%d.%d x output pixels), video processor %d ms = %d.%d ms per ' +
          'output megapixel, adapter %s, presentation device %s',
          [FRemoteSessionForm.VideoPresenterInputWidth,
          FRemoteSessionForm.VideoPresenterInputHeight,
          FRemoteSessionForm.VideoPresenterOutputWidth,
          FRemoteSessionForm.VideoPresenterOutputHeight,
          ScalingTenths div 10, ScalingTenths mod 10,
          FRemoteSessionForm.VideoPresenterLastProcessorMilliseconds,
          ProcessorTenthsPerMegapixel div 10,
          ProcessorTenthsPerMegapixel mod 10,
          FRemoteSessionForm.VideoPresenterAdapterDescription,
          BoolToStr(FRemoteSessionForm.VideoPresenterSharedBridge,
          'separate', 'shared with decoder')]));
      end;
      RateSnapshot := Default(TVideoRateSnapshot);
      RateSnapshot.TimestampMilliseconds := NowTick;
      RateSnapshot.InputFrames := LatestFrameStatistics.FramesReceived;
      RateSnapshot.OutputFrames := DisplayedFrameCount;
      RateStatistics := Default(TVideoRateStatistics);
      RateStatisticsValid := FVideoAdaptation.RateSnapshotValid and
        CalculateVideoRateStatistics(
        FVideoAdaptation.RateSnapshot, RateSnapshot, RateStatistics);
      if RateStatisticsValid then
        Log(llInfo, Format('Video rate: decoded %d.%d FPS, displayed ' +
          '%d.%d FPS, presentation session %s',
          [RateStatistics.InputFramesPerSecondTenths div 10,
          RateStatistics.InputFramesPerSecondTenths mod 10,
          RateStatistics.OutputFramesPerSecondTenths div 10,
          RateStatistics.OutputFramesPerSecondTenths mod 10,
          WindowsDisplaySessionKindName]));
      FVideoAdaptation.RateSnapshot := RateSnapshot;
      FVideoAdaptation.RateSnapshotValid := True;
    end;
    FNextVideoTelemetryTick := NowTick + VIDEO_TELEMETRY_INTERVAL_MS;
  end;
  if (FSessionRole = urReceiver) and
    (FSessionState = ssAwaitingConsent) and Assigned(FSession) and
    FSession.CanGrantConsent and (FConsentExpiryTick > 0) and
    (GetTickCount64 >= FConsentExpiryTick) then
  begin
    Log(llWarning, 'Local consent timed out; session rejected');
    FConsentExpiryTick := 0;
    try
      FSession.DenyConsent('Local consent timed out');
    except
      on E: Exception do
        Log(llError, E.Message);
    end;
  end;
  if (FSessionState = ssReady) and (GetTickCount64 >= FNextPingTick) then
  begin
    if FSession.CheckHeartbeatTimeout(NowTick) then
    begin
      Log(llWarning, 'Heartbeat timeout: unresponsive peer disconnected');
      Exit;
    end;
    SendPing;
  end;
end;

procedure TLetsAssistMainForm.SendLocalCursorState;
var
  CursorState: TRemoteCursorState;
begin
  if not Assigned(FSession) or
    not ReadWindowsCursorStateForRegion(FSelectedCaptureRegion, CursorState) or
    (FLocalCursorInitialized and
    RemoteCursorStatesEqual(CursorState, FLastLocalCursorState)) then
    Exit;
  try
    FSession.SendRemoteCursorState(CursorState);
    FLastLocalCursorState := CursorState;
    FLocalCursorInitialized := True;
  except
    on E: Exception do
      Log(llWarning, 'Remote cursor state was not sent: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.UpdateRemoteControlCursorOverlay;
var
  CursorState: TRemoteCursorState;
begin
  if not Assigned(FRemoteCursorOverlay) then
    Exit;
  if Assigned(FSession) and FSession.CanReceiveRemoteInput and
    ReadWindowsCursorStateForRegion(FSelectedCaptureRegion, CursorState) then
    FRemoteCursorOverlay.Show(CursorState)
  else
    FRemoteCursorOverlay.Hide;
end;

procedure TLetsAssistMainForm.ToggleControlFromBanner(Sender:TObject);
begin
  try
    if ToggleSessionIndicatorControl(FSession) then
      Log(llInfo,'Local user toggled remote control; suspended='+BoolToStr(FSession.IsRemoteControlSuspended,True)+'; video session remains active');
  except on E:Exception do Log(llError,'Cannot toggle remote control: '+E.Message);end;
  UpdateButtons;
end;
procedure TLetsAssistMainForm.UpdateSessionIndicator;
begin
  if not Assigned(FSessionIndicator) then
    Exit;
  FSessionIndicator.SetTargetRegion(FSelectedCaptureRegion);
  { Asked of the session rather than of the cached state. This window is the
    assisted person's only sign that someone is watching, so it must never be
    able to outlive the session because a copy of the state got stuck. }
  try
    FSessionIndicator.Update(FSessionRole=urReceiver,
      Assigned(FSession) and (FSession.State=ssReady),
      Assigned(FSession) and FSession.CanReceiveRemoteInput,
      Assigned(FSession) and FSession.IsRemoteControlSuspended);
  except on E:EWindowsSessionIndicator do begin
    if Assigned(FSession) and FSession.CanReceiveRemoteInput then begin
      FSession.ToggleRemoteControlSuspension;
      Log(llError,'Remote control suspended: local session banner unavailable: '+E.Message);
    end;
  end;end;
end;

{ Anything that escapes an event handler ends here. Written straight to the
  file rather than through Log, because by this point the UI timer may never
  run again. }
procedure TLetsAssistMainForm.HandleUnhandledException(ASender: TObject;
  AException: Exception);
var
  Detail: string;
begin
  Detail := 'Unhandled exception';
  if Assigned(AException) then
    Detail := Detail + ' ' + AException.ClassName + ': ' + AException.Message;
  if Assigned(ASender) then
    Detail := Detail + ' (from ' + ASender.ClassName + ')';
  { Where it came from, and which module that address belongs to. Without it
    an access violation reported here says only that one happened - and the
    one this handler caught during session teardown had to be located by
    reading the code around it. }
  if Assigned(ExceptAddr) then
    Detail := Detail + ' at ' + DescribeFaultLocation(ExceptAddr);
  if Assigned(FCrashLogger) then
    FCrashLogger.Log(llError, Detail);
end;

{ Bind the designed LCL view to the validated application handlers. }
function TLetsAssistMainForm.CanRestartElevated: Boolean;
begin
  Result := (FileJobsPending = 0) and FElevationKnown and not FElevated and not FElevationBusy and
    not FBackgroundClosing and not FRestoreAfterCleanup and not FProxyApply.Blocked and
    (FSessionState in [ssIdle, ssListening, ssFailed]) and
    not FInternetControl.CleanupPending and (not Assigned(FLogArchive) or not FLogArchive.Closing) and
    not Assigned(FNetBirdCheck) and
    not Assigned(FRendezvousIdentityTask) and not Assigned(FVideoCaptureWorker);
  if Assigned(FSession) then Result := Result and (FSession.State in [ssIdle, ssListening, ssFailed]);
  if Assigned(FCrashLogger) then Result := Result and not FCrashLogger.SessionActive;
  if Assigned(FLogArchive) then Result := Result and not FLogArchive.Active;
  if Assigned(FRetiringThreads) then Result := Result and (FRetiringThreads.Pending = 0);
  { Once the archive is inactive, any late inbox packet belongs to a closed
    transfer. It must not permanently disable an otherwise idle restart. }
end;

procedure TLetsAssistMainForm.UpdateElevationBanner;
var Available, VisibilityChanged, ShowBanner: Boolean;
begin
  if not Assigned(ElevationBanner) then Exit;
  ShowBanner := FElevationKnown and not FElevated;
  VisibilityChanged := ElevationBanner.Visible <> ShowBanner;
  ElevationBanner.Visible := ShowBanner;
  Available := CanRestartElevated and not FElevationClosing;
  ElevationLabel.Enabled := Available;
  if Available then ElevationBanner.Cursor := crHandPoint
  else ElevationBanner.Cursor := crDefault;
  if VisibilityChanged then GuiResized(nil);
end;

procedure TLetsAssistMainForm.ElevationClicked(Sender: TObject);
var Prepared: Boolean; Failure: string;
begin
  if not CanRestartElevated or FElevationClosing then Exit;
  FElevationBusy := True;
  UpdateElevationBanner;
  Prepared := False;
  FElevationRestart := TElevationRestart.Create;
  try
    try Prepared := FElevationRestart.Request(Handle, Failure);
    except on E: Exception do Failure := E.Message; end;
  finally
    FElevationBusy := False;
    UpdateElevationBanner;
  end;
  if not Prepared then
  begin
    FreeAndNil(FElevationRestart);
    if Failure = '' then Log(llInfo, 'Administrator restart cancelled by the user')
    else Log(llWarning, 'Administrator restart not performed: ' + Failure);
    if Failure <> '' then MessageDlg('Administrator restart', Failure, mtError, [mbOK], 0);
    Exit;
  end;
  { UAC may have been open while a connection arrived. Recheck live controller
    state before closing anything, and check again in OnCloseQuery. }
  if not CanRestartElevated then
  begin
    FreeAndNil(FElevationRestart);
    MessageDlg('Restart postponed', 'A session or background operation has started. Finish it before restarting as administrator.', mtInformation, [mbOK], 0);
    Exit;
  end;
  FElevationClosing := True;
  UpdateElevationBanner;
  Log(llInfo, 'Administrator restart prepared; closing the current instance cleanly');
  Close;
end;

procedure TLetsAssistMainForm.BuildMainShell;
var ThemeSettings: TStringList;
begin
  FRendezvousLedPainter := TSmoothStatusLed.CreateBound(Self, RendezvousLed);
  FLanPeerLedPainter := TSmoothStatusLed.CreateBound(Self, LanPeerLed);
  Caption := 'LetsAssist ' + LETSASSIST_VERSION;
  try
    FElevated := ProcessIsElevated;
    FElevationKnown := True;
  except
    FElevationKnown := False;
  end;
  if FElevationKnown then
    Log(llInfo, 'Privilege mode: ' + BoolToStr(FElevated, 'administrator', 'user'))
  else Log(llWarning, 'Privilege mode could not be determined; administrator restart disabled');
  ElevationBanner.OnClick := @ElevationClicked;
  ElevationLabel.OnClick := @ElevationClicked;
  StyleWindowsBannerLabel(ElevationLabel);
  try AlwaysAdministratorCheck.Checked := LoadAlwaysAdministrator(LetsAssistDataDirectory);
  except on E: Exception do
    Log(llWarning, 'Could not load administrator startup preference: ' + E.Message);
  end;
  AlwaysAdministratorCheck.AccessibleName := AlwaysAdministratorLabel.Caption;
  AlwaysAdministratorCheck.OnChange := @AlwaysAdministratorChanged;
  AlwaysAdministratorLabel.OnClick := @AlwaysAdministratorLabelClicked;
  UpdateElevationBanner;

  FHomePanel := HomePanel;
  FSettingsButton := SettingsButton;
  FShellStatusLabel := StatusLabel;
  FReceiveTitle := ReceiveTitle;
  FConnectTitle := ConnectTitle;
  FCopyBothLabel := CopyDetailsLabel;
  FMyIdEdit := LocalIdEdit;
  FMyPasswordEdit := LocalPasswordEdit;
  FRemoteIdEdit := RemoteCombo;
  FConnectButton := ConnectButton;
  FSettingsButton.OnClick := @SettingsClicked;
  FConnectButton.OnClick := @ConnectClicked;
  FCopyBothLabel.OnClick := @CopyBothClicked;
  FSettings := TLetsAssistSettingsPanel.CreateBound(Self, SettingsPanel);
  FDiagnosticControls:=TDiagnosticSharingControls.Create(SendDiagnosticLogsCheck,
    SendDiagnosticLogsLabel,FSession,LetsAssistDataDirectory+'diagnostics-v1.txt');
  try GrayscaleFontsCheck.Checked:=LoadGrayscaleFontSmoothing(LetsAssistDataDirectory);
  except on E:Exception do begin
    GrayscaleFontsCheck.Checked:=False;Log(llWarning,'Cannot load font smoothing preference: '+E.Message);
  end;end;
  GrayscaleFontsCheck.AccessibleName:='Use grayscale font smoothing during screen sharing';
  GrayscaleFontsCheck.OnChange:=@GrayscaleFontsChanged;
  GrayscaleFontsLabel.OnClick:=@GrayscaleFontsLabelClicked;
  FSettings.OnShowDiagnostics := @ShowDiagnosticsClicked;
  FSettings.OnVerifyToken := @VerifyTokenRequested;
  FSettings.OnRelaysSaving:=@RelaysSaving;
  FSettings.OnRelaysSaved:=@RelaysSaved;
  FSettings.OnProxySaving:=@ProxySaving;
  FSettings.OnProxySaved:=@ProxySaved;
  FGuiComboLayout := TEditableComboLayout.Create(RemoteCombo, RemoteField);
  FRemoteIdEdit.TextHint := StrRemoteIdHint;
  try
    LoadRecentTargets(ExtractFilePath(NetBirdSettingsPath) + 'recent-targets.txt',
      FRemoteIdEdit.Items);
  except
    on E: Exception do Log(llWarning, 'Could not load recent connections: ' + E.Message);
  end;
  FRemoteIdEdit.ItemIndex := -1;
  FRemoteIdEdit.Text := '';
  FThemeMode := 1;
  ThemeSettings := TStringList.Create;
  try
    try
      ReadSettings(LetsAssistDataDirectory + 'theme-v1.txt', ThemeSettings);
      if ThemeSettings.Count > 0 then FThemeMode := EnsureRange(StrToIntDef(ThemeSettings[0], 1), 0, 2);
    except FThemeMode := 1; end;
  finally ThemeSettings.Free; end;
  ThemeLight.Checked := FThemeMode = 0;
  ThemeDark.Checked := FThemeMode = 1;
  ThemeSystem.Checked := FThemeMode = 2;
  ThemeLightLabel.OnClick := @ThemeCaptionClicked;
  ThemeDarkLabel.OnClick := @ThemeCaptionClicked;
  ThemeSystemLabel.OnClick := @ThemeCaptionClicked;
  ThemeLight.AccessibleName := 'Light';
  ThemeDark.AccessibleName := 'Dark';
  ThemeSystem.AccessibleName := 'Follow system';
  ThemeLight.OnChange := @ThemeChanged;
  ThemeDark.OnChange := @ThemeChanged;
  ThemeSystem.OnChange := @ThemeChanged;
  SetApplicationTheme(FThemeMode);
  RefreshApplicationTheme;
  ShowHomePage;
  GuiResized(nil);
end;

procedure TLetsAssistMainForm.GuiShown(Sender: TObject);
begin
  GuiResized(nil);
  if Assigned(FRemoteIdEdit) and FRemoteIdEdit.CanFocus then FRemoteIdEdit.SetFocus;
end;

procedure TLetsAssistMainForm.DoAutoAdjustLayout(
  const AMode: TLayoutAdjustmentPolicy; const AXProportion, AYProportion: Double);
begin
  inherited DoAutoAdjustLayout(AMode, AXProportion, AYProportion);
  GuiResized(nil);
end;

procedure TLetsAssistMainForm.GuiResized(Sender: TObject);
var TextBounds: TRect; Padding, VerticalPadding, TextWidth: Integer; BannerText: UnicodeString;
  BannerSize:TSize;
begin
  if FGuiUpdating or (csLoading in ComponentState) or not HandleAllocated or
    not Assigned(FGuiComboLayout) or (WindowState = wsMinimized) then Exit;
  FGuiUpdating := True;
  try
    if Assigned(ElevationBanner) then
    begin
      Padding := Round(16 * PixelsPerInch / 96);
      VerticalPadding := Max(1, Round(3 * PixelsPerInch / 96));
      TextWidth := Max(1, ElevationBanner.ClientWidth - Padding * 2);
      Canvas.Font.Assign(ElevationLabel.Font);
      Windows.SetRect(TextBounds, 0, 0, TextWidth, 0);
      BannerText := UTF8Decode(ElevationLabel.Caption);
      if MeasureBannerText(Canvas.Handle,BannerText,TextWidth,BannerSize) then
        TextBounds.Bottom:=BannerSize.cy
      else Windows.DrawTextW(Canvas.Handle, PWideChar(BannerText), Length(BannerText), TextBounds,
        DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
      ElevationBanner.Height := Max(Round(26 * PixelsPerInch / 96), TextBounds.Bottom) + VerticalPadding * 2;
      if ElevationBanner.Visible then HeaderArea.Height := HeaderPanel.Height + ElevationBanner.Height
      else HeaderArea.Height := HeaderPanel.Height;
      ElevationLabel.SetBounds(Padding, VerticalPadding, TextWidth, ElevationBanner.Height - VerticalPadding * 2);
    end;
    GrayscaleFontsLabel.BorderSpacing.Left := Round(6 * PixelsPerInch / 96);
    AlwaysAdministratorLabel.BorderSpacing.Left := Round(6 * PixelsPerInch / 96);
    SendDiagnosticLogsLabel.BorderSpacing.Left := Round(6 * PixelsPerInch / 96);
    ListeningPortField.Width := SavePortButton.Width;
    CenterEdit(ListeningPortEdit, ListeningPortField);
    CenterEdit(CredentialEdit, CredentialField);
    CenterEdit(ManagementEdit, ManagementField);
    CenterEdit(ProxyHost, ProxyHostField);
    CenterEdit(ProxyPort, ProxyPortField);
    CenterEdit(ProxyUser, ProxyUserField);
    CenterEdit(ProxyPassword, ProxyPasswordField);
    CenterEdit(LocalIdEdit, IdField);
    CenterEdit(LocalPasswordEdit, LocalPasswordField);
    FitChoiceCombo(ComboMonitor);
    FitChoiceCombo(ProxyType);
    FGuiComboLayout.Update;
  finally FGuiUpdating := False; end;
end;

procedure TLetsAssistMainForm.ArrangeSettingsAndDiagnostics;
begin
  { All controls already belong to their designed page. The log memo is owned
    by the diagnostics form and the main controller keeps its existing alias. }
  GuiResized(nil);
end;

{$I MainFormRendering.inc}
procedure TLetsAssistMainForm.RefreshApplicationTheme;
var I: Integer;
begin
  for I := 0 to Screen.FormCount - 1 do ApplyTheme(Screen.Forms[I]);
  ApplyTheme(Self);
  HeaderArea.Color:=StatusPanel.Color;
  HeaderPanel.ParentColor:=True;SettingsIconArea.ParentColor:=True;
  SettingsButton.Invalidate;
end;
procedure TLetsAssistMainForm.ThemeCaptionClicked(Sender: TObject);
var Radio: TRadioButton;
begin
  if not (Sender is TLabel) then Exit;
  Radio := TLabel(Sender).FocusControl as TRadioButton;
  Radio.Checked := True;
  if Radio.CanFocus then Radio.SetFocus;
end;
procedure TLetsAssistMainForm.ThemeChanged(Sender: TObject);
var Values: TStringList;
begin
  if not (Sender is TRadioButton) or not TRadioButton(Sender).Checked then Exit;
  if Sender = ThemeLight then FThemeMode := 0
  else if Sender = ThemeDark then FThemeMode := 1
  else FThemeMode := 2;
  Values := TStringList.Create;
  try
    Values.Add(IntToStr(FThemeMode));
    try WriteSettings(LetsAssistDataDirectory + 'theme-v1.txt', Values);
    except on E: Exception do Log(llWarning, 'Could not save theme: ' + E.Message); end;
  finally Values.Free; end;
  SetApplicationTheme(FThemeMode);
  RefreshApplicationTheme;
end;
procedure TLetsAssistMainForm.SettingsClicked(ASender: TObject);
begin
  if FSettings.Visible then
    ShowHomePage
  else
  begin
    FHomePanel.Visible := False;
    { General first: it is where the choices a person makes actually are, and
      the credentials are a thing done once. }
    FSettings.ShowPage(spGeneral);
    FSettingsButton.Invalidate;
  end;
end;

procedure TLetsAssistMainForm.ShowHomePage;
begin
  FSettings.Visible := False;
  FHomePanel.Visible := True;
  FHomePanel.BringToFront;
  FSettingsButton.Invalidate;
end;

procedure TLetsAssistMainForm.ShowDiagnosticsClicked(ASender: TObject);
begin
  if not Assigned(FDiagnostics) then
    Exit;
  FDiagnostics.Show;
  FDiagnostics.BringToFront;
end;

procedure TLetsAssistMainForm.CopyBothClicked(ASender: TObject);
begin
  if (FDeviceId='') or (FTemporaryPassword='') or not Assigned(FClipboard) then Exit;
  try
    FClipboard.CopyConnectionDetails(FDeviceId,FTemporaryPassword,GetTickCount64);
    RecordSecurityEvent(saePasswordCopied);
  except on E:Exception do Log(llError,'ID and password could not be copied: '+E.Message);end;
end;

procedure TLetsAssistMainForm.UpdateShellStatus(const AText: string);
begin
  if Assigned(FShellStatusLabel) then
    FShellStatusLabel.Caption := AText;
end;

{ Says something that is true for a moment, and gives the line back afterwards.

  The status bar belongs to the session: it is where a person looks to see
  whether this machine is listening. Everything else that writes there is
  passing - a technician asking for the password, an attempt refused - and a
  passing message that is never taken down is worse than none, because the
  line then describes something that stopped being true minutes ago. That is
  what "Un tecnico sta chiedendo la password" did when the technician pressed
  Annulla: nobody was asking any more, and the machine went on saying so. }
procedure TLetsAssistMainForm.HoldShellStatus(const AText: string);
const
  { Long enough to be read by somebody who was not looking at the screen when
    it appeared. }
  SHELL_STATUS_HOLD_MS = 8000;
begin
  UpdateShellStatus(AText);
  FShellStatusHoldTick := GetTickCount64 + SHELL_STATUS_HOLD_MS;
end;

{ Attaches to the rendezvous under this machine's own number again.

  Dialling somebody replaces this connection with one attached to their
  identity as an assistant, and it stayed that way: a machine that had called
  once could not be called back until it was restarted. Both peers of a test
  pair take turns, so this showed up as the second direction never connecting
  - the technician's window sat on "Ricerca del computer in corso" while the
  other machine, still attached as an assistant to an endpoint whose session
  was over, was not listening at its own. }
procedure TLetsAssistMainForm.ReturnToBeingReachable;
begin
  FLanCertificatePin:='';if Assigned(FIdentityDial) then FIdentityDial.Cancel;
  ResumePublicReceiver;
end;
procedure TLetsAssistMainForm.UpdateConnectionLeds;
begin
  UpdateConnectionLed(RendezvousLed,FRendezvousLedPainter,FInternetControl.RendezvousReady,
    StrRendezvousReady,StrRendezvousUnavailable);
  UpdateConnectionLed(LanPeerLed,FLanPeerLedPainter,not ProxyConfigured and
    Assigned(FNetworkAvailability) and FNetworkAvailability.Available,StrLanPeerReady,StrLanPeerUnavailable);
end;
procedure TLetsAssistMainForm.ReportRendezvousPresence;
begin
  if FProxyApply.TakeRendezvousConnected(FInternetControl.RendezvousReady) then begin
    ProxyStatus.Caption:='Proxy settings applied. Rendezvous connected.';
  end;
end;
procedure TLetsAssistMainForm.RestoreMainWindow;
begin
  RestoreMinimizedForm(Self);
end;

procedure TLetsAssistMainForm.RestoreShellStatus;
begin
  FShellStatusHoldTick:=0;
  if Assigned(FInternetControl) then
    UpdateShellStatus(FInternetControl.CurrentStatus(FSessionState,FSessionShellStatus));
end;
procedure TLetsAssistMainForm.StartListeningAutomatically;
begin
  if not Assigned(FSession) then
    Exit;
  if FSessionState <> ssIdle then
    Exit;
  try
    StartListening(nil);
  except
    on E: Exception do
      Log(llWarning, 'Automatic listening did not start: ' + E.Message);
  end;
end;

{ Listening is the application's resting state, not something that happens
  once at launch. A session that ended used to leave the assisted machine
  unreachable until it was restarted - it had been listening, it stopped in
  order to hold the session, and nothing ever asked it to start again.

  Driven from the timer rather than from the state event because the receiver
  may be inside its authentication retry delay, and that expires on a clock
  rather than on anything happening. }
{ Asks the rendezvous for the nine-digit identity, in the background.

  Nothing waits for the answer. The application has to start and be usable on
  a machine with no route to the internet, where being reachable by address is
  the whole of what works, and an identity that never arrives is a missing
  convenience rather than a failure. }
procedure TLetsAssistMainForm.StartRendezvousIdentity(
  const ASigningSecret: TBytes);
var
  Secret: TBytes;
begin
  { Taken out of the caller's hands before anything is assigned.

    A const dynamic array is an alias of the caller's variable, and one caller
    passes the very field this procedure then sets: the recovery path, when
    the rendezvous says it does not know this machine by the number it holds.
    Assigning the field released the buffer the parameter still pointed at,
    and the key handed to the signer one line later was whatever was left -
    measured at one byte where thirty-two were expected, reported as "the
    device signing key has the wrong length", and leaving that machine unable
    to ask for a number at all. It was reachable by nobody until this. }
  Secret := Copy(ASigningSecret);
  if Length(Secret) = 0 then
    Exit;
  try
    FRendezvousSigningSecret := Secret;
    FRendezvousIdentityTask := TRendezvousIdentityTask.Create(
      LETSASSIST_RENDEZVOUS_URL, FDeviceId,
      TWindowsWinHttpTransport.Create('LetsAssist/' + LETSASSIST_VERSION),
      TLetsAssistDeviceSigner.Create(FCrypto, Secret));
  except
    on E: Exception do
      Log(llWarning, 'The rendezvous identity could not be asked for: ' +
        E.Message);
  end;
end;

{ Picks up what the background claim found, once. }
procedure TLetsAssistMainForm.CollectRendezvousIdentity;
var
  Assigned_: string;
  Failure: string;
  IdentityStore: TFileDeviceIdentityStore;
  Stored: TDeviceIdentity;
begin
  if not Assigned(FRendezvousIdentityTask) then
    Exit;
  case FRendezvousIdentityTask.Outcome(Assigned_, Failure) of
    riPending:
      Exit;
    riUnavailable:
      begin
        { The machine keeps the number it had. It cannot be dialled by it
          until the rendezvous is reachable, but it can still be assisted by
          address, which is what it could do before any of this existed. }
        Log(llWarning, 'The rendezvous did not assign an identity; the ' +
          'local one is still shown and this machine can be reached by ' +
          'address: ' + Failure);
      end;
    riAssigned:
      { Compared as digits and shown grouped. The rendezvous speaks in nine
        bare digits; the number on the note beside the screen is written
        240 430 418, and comparing the two forms directly reported every
        confirmation as a change. }
      if Assigned_ <> DigitsOnly(FDeviceId) then
      begin
        { The rendezvous would not give this machine the number it asked for,
          so the number changes. Said plainly in the log, because it is
          written on a note beside somebody's screen. }
        Log(llWarning, Format('The rendezvous assigned identity %s in place ' +
          'of %s', [NormalizeDeviceId(Assigned_), FDeviceId]));
        FDeviceId := NormalizeDeviceId(Assigned_);
        try
          IdentityStore := TFileDeviceIdentityStore.Create(FIdentityStorePath);
          try
            Stored := Default(TDeviceIdentity);
            if IdentityStore.Load(Stored) then
            begin
              Stored.RendezvousLocator := FDeviceId;
              IdentityStore.Update(Stored);
            end;
          finally
            IdentityStore.Free;
          end;
        except
          on E: Exception do
            Log(llError, 'The assigned identity could not be stored, so it ' +
              'will be asked for again next time: ' + E.Message);
        end;
        if Assigned(FMyIdEdit) then
          FMyIdEdit.Text := FDeviceId;
      end
      else
        Log(llInfo, 'The rendezvous confirmed identity ' + FDeviceId);
  end;
  { Whatever it found, it is found. }
  FRendezvousIdentityTask.WaitFor;
  FreeAndNil(FRendezvousIdentityTask);

  { With an identity in hand, hold it open. This is what lets somebody who
    was told nine digits reach a machine whose address they do not know. }
  if FDeviceId <> '' then
    StartRendezvousPresence(rrReceiver, FDeviceId);
end;

function TLetsAssistMainForm.StartRendezvousPresence(ARole:TRendezvousRole;
  const AIdentity:string):Boolean;
begin
  Result:=False;
  if ARole<>rrReceiver then Exit;
  try
    ResumePublicReceiver;Result:=Assigned(FInternetControl.Receiver);
  except on E:Exception do Log(llWarning,'The rendezvous connection could not be opened: '+E.Message);end;
end;
procedure TLetsAssistMainForm.ResumePublicReceiver;
var Signer:IRendezvousSigner;Address:string;
begin
  if not FInternetControl.CanListen(GetTickCount64) or FBackgroundClosing or
    FProxyApply.Blocked or not Assigned(FSession) or
    (FSession.State<>ssListening) or (FSessionRole=urAssistant) or
    (FTemporaryPassword='') or (FDeviceId='') or (Length(FRendezvousSigningSecret)=0) then Exit;
  Signer:=TLetsAssistDeviceSigner.Create(FCrypto,FRendezvousSigningSecret);
  Address:=LocalIPv4Address;
  FInternetControl.Listen(TWindowsPublicReceiver.Create(FCrypto,Signer,FAdmissionThrottle,
    DigitsOnly(FDeviceId),Address,FLocalName,FTemporaryPassword,
    LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'),FListeningPort));
end;
procedure TLetsAssistMainForm.LogProxyConfiguration;
begin
    if GetEnvironmentVariable('LETSASSIST_PAC_URL')='wpad' then
      Log(llInfo, 'Proxy mode: Windows automatic detection (WPAD); static Windows proxy or DIRECT only when no configuration is discovered')
    else if GetEnvironmentVariable('LETSASSIST_PAC_URL')<>'' then
      Log(llInfo, 'Proxy mode: explicit Windows PAC; per-destination routing for WinHTTP, NetBird gRPC and WebSocket relay')
    else if ProxyConfigured then begin
      if Pos('socks5://',GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'))=1 then
        Log(llInfo, 'Proxy mode: explicit SOCKS5 proxy for WinHTTP, NetBird gRPC and WebSocket relay')
      else if Pos('https://',GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'))=1 then begin
        Log(llInfo, 'Proxy mode: explicit HTTPS proxy for WinHTTP, NetBird gRPC and WebSocket relay');
        if GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='1' then
          Log(llInfo, 'Proxy TLS certificate verification: disabled by user; destination TLS verification remains enabled')
        else Log(llInfo, 'Proxy TLS certificate verification: enabled');
      end else
        Log(llInfo, 'Proxy mode: explicit HTTP proxy for WinHTTP, NetBird gRPC and WebSocket relay');
    end;
  if not ProxyConfigured then Log(llInfo,'Proxy mode: direct connection');
end;

procedure TLetsAssistMainForm.RelaysSaving(Sender:TObject);
begin
 { Reuse the idle/cleanup checks, without changing proxy or NetBird settings. }
 try ProxySaving(Sender);
 except on E:Exception do raise Exception.Create(StringReplace(E.Message,'proxy','relay settings',[rfReplaceAll,rfIgnoreCase]));end;
end;
procedure TLetsAssistMainForm.RelaysSaved(Sender:TObject);
begin
 StartRendezvousPresence(rrReceiver,DigitsOnly(FDeviceId));
end;
procedure TLetsAssistMainForm.ProxySaving(Sender:TObject);
var Activity:TNetworkSettingsActivity;
begin
 Activity:=Default(TNetworkSettingsActivity);
 Activity.ProxyApplying:=FProxyApply.Pending;
 Activity.PendingOperations:=FBackgroundClosing or FRestoreAfterCleanup or (FileJobsPending<>0) or
    not (FSessionState in [ssIdle,ssListening,ssFailed]) or
    Assigned(FInternetControl.Assistant) or FInternetControl.ReceiverBusy or (Assigned(FLogArchive) and FLogArchive.Closing) or
    Assigned(FNetBirdCheck) or Assigned(FVideoCaptureWorker);
 Activity.SessionActive:=Assigned(FSession) and not (FSession.State in [ssIdle,ssListening,ssFailed]);
 Activity.AdmissionPending:=FIdentityDial.Pending or FInternetControl.ReceiverBusy;
 Activity.DiagnosticTransfers:=Assigned(FLogArchive) and FLogArchive.Active;
 Activity.SessionCleanup:=Assigned(FCrashLogger) and FCrashLogger.SessionActive;
 Activity.RetiringWorkers:=Assigned(FRetiringThreads) and (FRetiringThreads.Pending<>0);
 CheckNetworkSettingsChange(Activity);
 FInternetControl.SuspendReceiver;
end;

procedure TLetsAssistMainForm.ProxySaved(Sender:TObject);
begin
 FProxyApply.Request(True);
 StopRendezvousPresence;
 if Assigned(FRendezvousIdentityTask) then begin
   FRendezvousIdentityTask.Cancel;
   FRetiringThreads.Add(FRendezvousIdentityTask);
   FRendezvousIdentityTask:=nil;
 end;
 Log(llInfo,'Proxy settings saved; retiring previous connections before applying changes');
 UpdateConnectionLeds;
end;

procedure TLetsAssistMainForm.ApplyPendingProxy;
begin
 if not FProxyApply.Pending or FBackgroundClosing then Exit;
 if Assigned(FRetiringThreads) and (FRetiringThreads.Pending<>0) then Exit;
 if not (FSessionState in [ssIdle,ssListening,ssFailed]) or FInternetControl.Pending then Exit;
 FNetBirdHttp:=nil;
 FProxyApply.BeginApply;
 try
   InitializeProxySettings(LetsAssistDataDirectory+'proxy-v1.txt');
   ConfigureNativeProxy;
   FProxyApply.Succeeded;
   LogProxyConfiguration;
   ProxyStatus.Caption:='Proxy settings applied. Reconnecting...';
   Log(llInfo,'Proxy settings applied without restarting the application');
   if FDeviceId<>'' then begin
     if not StartRendezvousPresence(rrReceiver,DigitsOnly(FDeviceId)) then
       ProxyStatus.Caption:='Proxy settings applied, but the rendezvous connection could not be started.';
   end
   else StartRendezvousIdentity(FRendezvousSigningSecret);
 except on E:Exception do begin
   FProxyApply.Failed;
   ProxyStatus.Caption:=Format(StrProxyApplyFailed,[E.Message]);
   Log(llError,ProxyStatus.Caption);
 end;end;
 UpdateConnectionLeds;
end;

procedure TLetsAssistMainForm.StopRendezvousPresence;
begin if Assigned(FInternetControl) then FInternetControl.CancelReceiver;end;
function TLetsAssistMainForm.NetBirdHttp: IHttpClient;
begin
  if FNetBirdHttp = nil then
    FNetBirdHttp := TWindowsWinHttpTransport.Create('LetsAssist/' +
      LETSASSIST_VERSION) as IHttpClient;
  Result := FNetBirdHttp;
end;

{ Asks NetBird for a pair of keys for this session, in the background.

  This is the whole point of the token method. The token stays on this
  machine and is never sent anywhere; what crosses the relay is a key minted
  for one session, good for one use, belonging to a group that exists for
  assisted machines, and gone from the account when the session ends. }
{ Picks up the minted pair, once. }

procedure TLetsAssistMainForm.VerifyTokenRequested(ASender: TObject);
var
  Typed: TNetBirdSettings;
begin
  if FProxyApply.Blocked then begin FSettings.ReportStatus(StrApplyProxyFirst);Exit;end;
  if Assigned(FNetBirdCheck) then
  begin
    FSettings.ReportStatus(StrCheckAlreadyRunning);
    Exit;
  end;
  { What is on screen, not what was saved: somebody pasting a token wants to
    know whether that one works before deciding to keep it. }
  Typed := FSettings.CurrentSettings;
  try
    if Typed.PersonalAccessToken = '' then
    begin
      FSettings.ReportStatus(StrEnterTokenFirst);
      Exit;
    end;
    try
      FNetBirdCheck := TNetBirdCheckTask.Create(NetBirdHttp,
        Typed.ManagementUrl, Typed.PersonalAccessToken);
    except
      on E: Exception do
      begin
        FSettings.ReportStatus(Format(StrCheckDidNotStart, [E.Message]));
        Exit;
      end;
    end;
    FSettings.ReportStatus(StrCheckInProgress);
  finally
    SecureClearString(Typed.PersonalAccessToken);
    SecureClearString(Typed.SetupKey);
  end;
end;

{ And what it found, once, put into words here rather than where it was
  found. }
procedure TLetsAssistMainForm.CollectTokenVerification;
var
  Failure: string;
  OpenAccess: TOpenAccessFinding;
  Spoken: string;
  Standing: TTokenStanding;
begin
  if not Assigned(FNetBirdCheck) then
    Exit;
  case FNetBirdCheck.Outcome(Standing, OpenAccess, Failure) of
    ntPending:
      Exit;
    ntFailed:
      Spoken := Format(StrCheckReportFailed, [Failure]);
    ntDone:
      begin
        { Whole sentences joined with spaces, rather than one sentence built
          out of clauses: which of them apply is decided by what NetBird
          answered, and each has to survive translation on its own. }
        if Standing.Account <> '' then
          Spoken := Format(StrTokenValidForAccount, [Standing.Account])
        else
          Spoken := StrTokenValid;
        if Standing.MayMint then
          Spoken := Spoken + ' ' + StrTokenCanMint
        else
          Spoken := Spoken + ' ' + StrTokenCannotMint;
        if OpenAccess.Found then
          Spoken := Spoken + ' ' +
            Format(StrOpenAccessWarning, [OpenAccess.PolicyName]);
      end;
  end;
  FSettings.ReportStatus(Spoken);
  Log(llInfo, 'Token verification: ' + Spoken);
  FNetBirdCheck.WaitFor;
  FreeAndNil(FNetBirdCheck);
end;

{ Joins the private network in the background, and says so plainly when it
  cannot.

  The two ends enrol differently on purpose. The technician's machine keeps
  its configuration, so its peer survives a restart and a session costs no
  further use of the setup key; the assisted machine keeps nothing, so the
  peer it registers exists for one session and is gone with it. }

function TLetsAssistMainForm.QualityMonitorProxy:string;
begin
  Result:='--/--';
  if Assigned(FSession) then Result:=VideoQualityProxyLabel(FSession.PeerCapabilities,FSession.LocalCapabilities);
end;
function TLetsAssistMainForm.QualityMonitorNetBird:string;
begin
  Result:='Not used';
  if Assigned(FInternetControl.Assistant) then
    FInternetControl.Assistant.MonitorStatus(Result,FSessionRendezvous)
  else if Assigned(FInternetControl.Receiver) then
    FInternetControl.Receiver.MonitorStatus(Result,FSessionRendezvous);
end;
procedure TLetsAssistMainForm.MaintainAutomaticListening;
const
  { A listener that cannot start - a port already taken, most likely - must
    not be retried on every timer tick, or the log fills with the same line
    faster than anyone can read it. }
  AUTOMATIC_LISTEN_RETRY_MS = 2000;
var
  NowTick: QWord;
begin
  if Assigned(FInternetControl.Assistant) or (FInternetControl.PendingTarget<>'') or FIdentityDial.Pending then Exit;
  if not Assigned(FSession) then
    Exit;
  NowTick := GetTickCount64;
  if NowTick < FNextAutomaticListenTick then
    Exit;
  if not ShouldResumeListening(FAutomaticListening, FSession.State,
    FSession.AuthenticationRetryDelayMs) then
    Exit;
  FNextAutomaticListenTick := NowTick + AUTOMATIC_LISTEN_RETRY_MS;
  StartListeningAutomatically;
end;

{ Accepts what the operator was told, whichever form that took. The nine-digit
  identity is the one this application will publish once a rendezvous service
  exists to resolve it; until then it can only be reported honestly rather
  than silently failing to connect. }
procedure TLetsAssistMainForm.RememberRemoteTarget(const Target: string);
var CurrentText: string;
begin
  CurrentText := FRemoteIdEdit.Text;
  try
    RememberTarget(FRemoteIdEdit.Items, Target);
    FRemoteIdEdit.Text := CurrentText;
    SaveRecentTargets(ExtractFilePath(NetBirdSettingsPath) + 'recent-targets.txt',
      FRemoteIdEdit.Items);
  except
    on E: Exception do Log(llWarning, 'Could not save recent connections: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.BeginPublicIdDial(const Target:string);
var Signer:IRendezvousSigner;
begin
  Signer:=TLetsAssistDeviceSigner.Create(FCrypto,FRendezvousSigningSecret);
  FInternetControl.Start(TWindowsInternetSession.Create(FCrypto,Signer,DigitsOnly(Target),
    DigitsOnly(FDeviceId),FLocalName,LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'),
    NetBirdSettingsPath),Target);
  UpdateShellStatus(Format(StrLookingForComputer,[Target]));
end;
procedure TLetsAssistMainForm.PollInternet;
begin if Assigned(FSession) then FInternetControl.Poll(FSession.State,FSessionShellStatus,FBackgroundClosing);end;
procedure TLetsAssistMainForm.InternetIdentityLost;
begin if not FBackgroundClosing and not Assigned(FRendezvousIdentityTask) then StartRendezvousIdentity(FRendezvousSigningSecret);end;
procedure TLetsAssistMainForm.InternetLog(const AText:string);
begin Log(llInfo,AText);end;
procedure TLetsAssistMainForm.InternetStatus(const AText:string;Hold:Boolean);
begin if Hold then HoldShellStatus(AText) else UpdateShellStatus(AText);end;
procedure TLetsAssistMainForm.InternetConnect(const Host:string;Port:Word;Overlay:Boolean);
begin FSessionRole:=urAssistant;FSession.Connect(Host,Port);end;
procedure TLetsAssistMainForm.InternetEnded(Dialed:Boolean);
begin
  if Dialed and Assigned(FSession) then FSession.Disconnect('Connection cancelled');
  FSessionRole:=urNone;ReturnToBeingReachable;
end;
procedure TLetsAssistMainForm.RetryTarget(const Target:string);
begin FRemoteIdEdit.Text:=Target;ConnectClicked(Self);end;
procedure TLetsAssistMainForm.PollLanIdentity;
var Endpoint:TIdentityDialEndpoint;Result:TIdentityDialResult;Allowed:Boolean;
begin
  if not Assigned(FNetworkAvailability) then Exit;
  if LanAdvertisementAllowed(ConnectionAvailability,ProxyConfigured,FSessionRole=urAssistant) then
    FNetworkAvailability.SetListeningPort(FListeningPort)
  else FNetworkAvailability.SetListeningPort(0);
  Allowed:=LanLookupAllowed(ConnectionAvailability,ProxyConfigured);
  Result:=FIdentityDial.Poll(Allowed,Endpoint);
  if Result=idrPublic then begin BeginPublicIdDial(FIdentityDial.Target);Exit;end;
  if Result<>idrLan then Exit;
  try
    FLanCertificatePin:=Endpoint.Fingerprint;FSessionRendezvous:='LAN';
    FSessionRole:=urAssistant;
    Log(llInfo,Format('LAN ID discovery verified; connecting directly to %s:%d',[Endpoint.Host,Endpoint.Port]));
    FSession.Connect(Endpoint.Host,Endpoint.Port);
  except on E:Exception do begin
    Log(llWarning,'LAN connection failed: '+E.Message);FSessionRole:=urNone;
    ReturnToBeingReachable;
  end;end;
end;

function TLetsAssistMainForm.ConnectionAvailability:TConnectionAvailability;
begin
  Result:=Default(TConnectionAvailability);Result.HasSession:=Assigned(FSession);
  if Result.HasSession then Result.State:=FSession.State;
  Result.Closing:=FBackgroundClosing;
  Result.ProxyBlocked:=FProxyApply.Blocked;
  Result.LookupPending:=Assigned(FIdentityDial) and FIdentityDial.Pending;
  Result.OperationPending:=Assigned(FInternetControl.Assistant) or FInternetControl.ReceiverBusy or
    (FInternetControl.PendingTarget<>'');
end;
function TLetsAssistMainForm.ConnectionAction(AAction:TConnectionStartAction;const Plan:TConnectionPlan):Boolean;
var Lookup:TIdentityDialResult;
begin
  Result:=True;
  case AAction of
    csaSuspendReceiver:Result:=FInternetControl.SuspendReceiver(Plan.Target);
    csaPrepare:begin
      FAutomaticFlow.Reset;FSessionRole:=urAssistant;FLanCertificatePin:='';
      FSessionRendezvous:='--';FPasswordEntry.Close;
    end;
    csaRemember:RememberRemoteTarget(Plan.Target);
    csaAddress:FSession.Connect(Plan.Endpoint.Host,Plan.Endpoint.Port);
    csaIdentity:begin
      if ProxyConfigured then Lookup:=FIdentityDial.Start(Plan.Target,nil)
      else Lookup:=FIdentityDial.Start(Plan.Target,FNetworkAvailability);
      if Lookup=idrPublic then BeginPublicIdDial(Plan.Target)
      else UpdateShellStatus(Format(StrLookingForLanComputer,[Plan.Target]));
    end;
  end;
end;
procedure TLetsAssistMainForm.ConnectClicked(ASender:TObject);
var Plan:TConnectionPlan;Problem:string;
begin
  if not PrepareConnection(FRemoteIdEdit.Text,FDeviceId,ConnectionAvailability,Plan,Problem) then begin
    HoldShellStatus(Problem);Exit;
  end;
  try StartConnection(Plan,@ConnectionAction);
  except
    on E:EConnectionStartRejected do HoldShellStatus(E.Message);
    on E:Exception do begin
    FInternetControl.Cancel(E.Message);FSessionRole:=urNone;
    Log(llError,E.Message);HoldShellStatus(E.Message);ReturnToBeingReachable;
  end;end;
  UpdateButtons;
end;
function TLetsAssistMainForm.PasswordPromptStillValid:Boolean;
begin
  Result:=not FBackgroundClosing and Assigned(FSession) and
    (FSessionRole=urAssistant) and FSession.AwaitingTemporaryPassword;
  if Assigned(FInternetControl.Assistant) and not FInternetControl.Dialed then
    Result:=not FBackgroundClosing and FInternetControl.PasswordRequested;
end;
procedure TLetsAssistMainForm.PromptForTemporaryPassword;
var Admitted:string;
begin
  if (FLanCertificatePin<>'') and (not Assigned(FTransport) or
    not LanCertificateMatches(FLanCertificatePin,FTransport.AuthenticationChannelBinding)) then begin
    Log(llError,'LAN identity certificate mismatch; connection rejected before password entry');
    FSession.Disconnect('LAN identity verification failed');Exit;
  end;
  Admitted:=FInternetControl.TakeAdmittedPassword;
  FPasswordEntry.RequestWithAdmitted(Admitted);
end;
procedure TLetsAssistMainForm.SubmitPassword(const Value:string);
begin
  if Assigned(FInternetControl.Assistant) and not FInternetControl.Dialed then begin
    if not FInternetControl.SupplyPassword(Value) then
      raise Exception.Create('The Internet connection is not waiting for a password.');
  end else FSession.SupplyTemporaryPassword(Value);
end;
procedure TLetsAssistMainForm.CancelPassword;
begin
  FInternetControl.Cancel;
  if Assigned(FSession) and FSession.AwaitingTemporaryPassword then
    FSession.Disconnect('Connection cancelled before authentication');
end;
procedure TLetsAssistMainForm.RenderLatestRemoteFrame;
var
  Frame: TDecodedVideoFrame;
  Generation: QWord;
  IntfImage: TLazIntfImage;
  PresentedAccelerated: Boolean;
  RawImage: TRawImage;
begin
  if not Assigned(FRemoteFrameBuffer) or
    not FRemoteFrameBuffer.TryTakeLatest(Frame, Generation) then
    Exit;
  IntfImage := nil;
  try
    PresentedAccelerated := False;
    if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
    begin
      FRemoteSessionForm.RefreshVideoPresenterStatistics;
      if FRemoteSessionForm.VideoPresenterFailure <> '' then
      begin
        FRemoteFrameFanout.SetSecondary(nil);
        FRemotePresenterSink := nil;
        FRemoteSessionForm.ReleaseVideoPresenter;
      end
      else
      begin
        FRemoteSessionForm.ObserveDirectVideoFrame(Frame.Width, Frame.Height,
          StrViewerActive,
          not FRemoteFirstFrameLogged);
        PresentedAccelerated := True;
      end;
    end;
    if not PresentedAccelerated and Assigned(FRemoteSessionForm) and
      (FRemoteSessionForm.Visible or not FRemoteFirstFrameLogged) then
    begin
      if Assigned(Frame.Surface) then
        PresentedAccelerated := FRemoteSessionForm.SetVideoSurface(
          Frame.Surface, Frame.Width, Frame.Height,
          StrViewerActive,
          not FRemoteFirstFrameLogged);
      if not PresentedAccelerated then
      begin
        if Assigned(Frame.Surface) then
          Frame.Surface.Materialize(Frame.Pixels, Frame.Stride);
        PresentedAccelerated := FRemoteSessionForm.SetVideoPixels(Frame.Pixels,
          Frame.Width, Frame.Height, Frame.Stride,
          StrViewerActive,
          not FRemoteFirstFrameLogged);
      end;
      if PresentedAccelerated and not FRemoteAcceleratedPresentationLogged then
      begin
        FRemoteAcceleratedPresentationLogged := True;
        Log(llInfo,
          'Assistant presentation: decoder-thread latest-frame handoff to ' +
          'the D3D11 presenter, independent of the GUI timer');
      end;
      if not PresentedAccelerated and not FRemotePresentationFailureLogged and
        (FRemoteSessionForm.VideoPresenterFailure <> '') then
      begin
        FRemotePresentationFailureLogged := True;
        Log(llWarning,
          'Assistant D3D11 presentation unavailable; using GDI fallback: ' +
          FRemoteSessionForm.VideoPresenterFailure);
      end;
    end;
    if not PresentedAccelerated then
    try
      if Assigned(Frame.Surface) and (Length(Frame.Pixels) = 0) then
        Frame.Surface.Materialize(Frame.Pixels, Frame.Stride);
      { An empty buffer here would be dereferenced one line below. It should
        not be reachable - a frame carries either pixels or a surface to
        materialise them from - but a fatal access violation is too high a
        price for being wrong about that. }
      if Length(Frame.Pixels) = 0 then
        raise Exception.Create(
          'Decoded frame carries neither pixels nor a materialisable surface');
      RawImage.Init;
      RawImage.Description.Init_BPP32_B8G8R8A8_BIO_TTB(
        Frame.Width, Frame.Height);
      RawImage.Data := @Frame.Pixels[0];
      RawImage.DataSize := Length(Frame.Pixels);
      IntfImage := TLazIntfImage.Create(0, 0);
      IntfImage.SetRawImage(RawImage, False);
      if Assigned(FRemoteSessionForm) and FRemoteSessionForm.Visible then
        FRemoteSessionForm.SetVideoImage(IntfImage,
          StrViewerActive,
          False)
      else if Assigned(FRemoteSessionForm) then
        { The session window opens on its own now, so this is the narrow case
          of a frame arriving before it is up: show it and bring the window
          with it. }
        FRemoteSessionForm.SetVideoImage(IntfImage,
          StrViewerActive,
          True);
    except
      { This path became load-bearing only when a Remote Desktop session
        stopped building the D3D11 presenter, and it took the assistant down
        with it twice. Losing a frame is a visible fault; losing the process
        loses the session and the log that would have explained it. Reported
        once so a persistent fault does not bury the rest of the diagnostics. }
      on E: Exception do
        if not FRemotePresentationFailureLogged then
        begin
          FRemotePresentationFailureLogged := True;
          Log(llError, 'Assistant GUI presentation failed: ' +
            E.ClassName + ': ' + E.Message);
        end;
    end;
    if not FRemoteFirstFrameLogged then
    begin
      FRemoteFirstFrameLogged := True;
      Log(llInfo, Format('First remote video frame displayed: %dx%d',
        [Frame.Width, Frame.Height]));
    end;
  finally
    IntfImage.Free;
    ClearDecodedVideoFrame(Frame);
  end;
end;

{$ENDIF}
end.
