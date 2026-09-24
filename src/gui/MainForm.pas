unit MainForm;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  Classes,
  Windows,
  WindowsElevation,
  Clipbrd,
  Controls,
  ExtCtrls,
  GuiStatusLed,
  ComCtrls,
  Forms,
  GraphType,
  Graphics,
  IntfGraphics,
  LMessages,
  LCLType,
  LetsAssistAdmission,
  LetsAssistStrings,
  LetsAssistAuthenticationThrottle,
  LetsAssistHttpIntf,
  LetsAssistNetBirdApi,
  LetsAssistNetBirdTasks,
  LetsAssistNetworkCredential,
  LetsAssistOverlayNetwork,
  WindowsNetBirdSettings,
  LetsAssistCaptureIntf,
  LetsAssistCaptureActivity,
  LetsAssistTransportPressure,
  LetsAssistTransportQueueEstimate,
  LetsAssistCaptureWorker,
  LetsAssistClipboardSecurity,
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
  LetsAssistLogArchive,
  LetsAssistDisplayPreference,
  LetsAssistLogMerge,
  LetsAssistLogPaths,
  LetsAssistLogShare,
  LetsAssistTheme,
  LetsAssistDeviceSigner, LetsAssistLanIdentity,
  LetsAssistRendezvousClient,
  LetsAssistRendezvousIdentity,
  LetsAssistRendezvousPresence,
  LetsAssistRendezvousIntf, LetsAssistRendezvousRouter, LetsAssistPublicRendezvous,LetsAssistNostrRelays, LetsAssistPublicRendezvousCodec,
  LetsAssistRetiringThreads,
  SettingsPanel,
  ShellMetrics,
  GuiLayout,
  LetsAssistRecentTargets,
  LetsAssistVersion,
  LetsAssistListeningPort,
  LetsAssistDiagnosticSettings,
  LetsAssistSettingsStore, LetsAssistProxySettings, LetsAssistProxy,
  WindowsFaultReport,
  WindowsLocalAddress, WindowsNetworkAvailability,
  WindowsProtectedSecret,
  WindowsWinHttpTransport, WindowsProxyAdapter,
  LetsAssistProtocol,
  LetsAssistProcessMetrics,
  LetsAssistSecurityAudit,
  LetsAssistSession,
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
  LetsAssistVideoSenderPressure,
  LetsAssistStaticVideoRecovery,
  LetsAssistVideoSessionPipeline,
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
    procedure DiagnosticSharingChanged(Sender: TObject);
    procedure DiagnosticSharingLabelClicked(Sender: TObject);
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
    procedure VideoQualityClicked(Sender: TObject);
    procedure VideoQualityMessageReceived(const AMessage: UTF8String);
    procedure ApplyVideoQualityMessage(const AMessage: string);
    procedure WallpaperClicked(Sender: TObject);
    procedure WallpaperMessageReceived(const AMessage: UTF8String);
    procedure ApplyWallpaperMessage(const AMessage: string);
    procedure RestoreWallpaper;
    procedure RestoreFontSmoothing;
    procedure GrayscaleFontsChanged(Sender:TObject);
    procedure GrayscaleFontsLabelClicked(Sender:TObject);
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
    FVideoQualityProfile, FRequestedVideoQuality: TVideoQualityProfile;
    FVideoQualityPending: QWord;
    FPendingVideoQualityMessages: LongInt;
    FFontSmoothing: TFontSmoothingGuard;
    FFontRestoreRetry: QWord;
    FWallpaper: TDesktopWallpaperGuard;
    FWallpaperPending: QWord;
    FWallpaperRestoreRetry: QWord;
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
    FPasswordClipboardClearTick: QWord;
    FPasswordClipboardSequence: Cardinal;
    FPasswordClipboardText: UnicodeString;
    FProcessResourceSnapshot: TProcessResourceSnapshot;
    FProcessResourceSnapshotValid: Boolean;
    FCrypto: TOpaqueCryptoLibrary;
    FQueue: TUiEventQueue;
    FRemoteFrameBuffer: TLatestDecodedVideoFrame;
    FRemoteFrameFanout: TDecodedVideoFrameFanout;
    FRemoteAcceleratedPresentationLogged: Boolean;
    FRemotePresenterResizeCountLogged: QWord;
    FRemotePresenterFeedbackDeferralPending: Boolean;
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
    FLogArchive: TLogArchive;
    FSessionLogsShared: Boolean;
    FArchiveInbox: TStringList;
    FArchiveDeadline: QWord;
    FArchiveDrainStarted, FArchiveLastProgress: QWord;
    FArchiveDeliveredBytes: Int64;
    FArchiveTick: QWord;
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
    FLanLookupPending:Boolean;
    FLanCertificatePin:string;
    FShellStatusLabel: TLabel;
    FRemoteCursorAvailable: Boolean;
    FRemoteCursorState: TRemoteCursorState;
    FRemoteVideoFeedback: TVideoReceiverFeedback;
    FRemoteVideoFeedbackAvailable: Boolean;
    FRemoteCursorOverlay: TWindowsRemoteCursorOverlay;
    FRemoteFrameSink: IDecodedVideoFrameSink;
    FRemotePresenterSink: IDecodedVideoFrameSink;
    FRemoteInputCapture: Boolean;
    FRemoteSessionForm: TRemoteSessionForm;
    FSession: TSessionController;
    FSessionRole: TUiSessionRole;
    FSessionState: TSessionState;
    FMonitorRegions: TCaptureRegionArray;
    { Which side of Shift, Control and Alt is currently held, resolved when
      the key went down. Zero when nothing is held. }
    FHeldModifierSide: array[0..2] of Word;
    { True while the capture is being pointed at a screen. Rebuilding the list
      sets the selected index, which is indistinguishable from a person
      choosing, and without this the two would call each other. }
    FConfiguringMonitor: Boolean;
    FSelectedCaptureRegion: TCaptureRegion;
    FAutomaticListening: Boolean;
    FIdentityStorePath: string;
    FAdmission: TAdmissionExchange;
    FDrainingRendezvous: Boolean;
    FFileEpoch: LongInt;
    FPendingFileMessages: LongInt;
    { When to give up on an identity that is not answering, and what was
      dialled, so the operator can be told which. }
    FDialDeadlineTick: QWord;
    FDialTarget: string;
    { The last thing the rendezvous connection said about itself, so a change
      is logged once instead of every tick. }
    FPresenceStateLogged: TRendezvousPresenceState;
    FPresenceFailureLogged: string;
    { What the current rendezvous connection is attached as, so that going
      back to being reachable can tell it already is. }
    FPresenceRole: TRendezvousRole;
    FPresenceIdentity: string;
    { What the session last said about itself, and how long a passing message
      is allowed to cover it up for. }
    FSessionShellStatus: string;
    FShellStatusHoldTick: QWord;
    FAdmissionThrottle: TAuthenticationThrottle;
    { What the operator typed for the admission. The session over QUIC asks
      for the same password a moment later, and asking a person twice for the
      secret they have just been read over the telephone is how a working
      connection comes to look broken. }
    FAdmittedPassword: string;
    { The key the admission left behind, held from the moment the password
      is proved until the session ends. It is what the network credential is
      sealed under on one side and opened with on the other. }
    FAdmissionSessionKey: TBytes;
    { What the technician sent, on the assisted side. Held here until the
      network is started from it; until then it is a credential and nothing
      more. }
    FReceivedNetworkCredential: TNetworkCredential;
    { The private network, while a session needs one. Nil whenever this
      machine is working on the local network alone, which is every session
      where no credential was exchanged and every machine without the
      library. }
    FOverlay: TOverlayNetwork;
    FSessionUsesOverlay: Boolean;
    FProxyApplyPending,FProxyApplyFailed,FProxyStatusWatch:Boolean;
    { The technician's side of the wait. The address on the local network
      arrives first and is kept here rather than dialled, because the overlay
      address is worth a few seconds' wait and the local one is worth having
      when it does not come. }
    FOverlayFallbackHost: string;
    FOverlayFallbackPort: Word;
    FOverlayFallbackHeld: Boolean;
    FOverlayPeerAddress: string;
    FOverlayPeerPort: Word;
    FOverlayDeadlineTick: QWord;
    FOverlayPrepareDeadlineTick: QWord;
    FOverlayPrepareReported: string;
    FOverlayPreparedPort: Integer;
    { When to stop holding a private network open for a session that has not
      come. Zero whenever there is nothing to wait for. }
    FOverlayIdleDeadlineTick: QWord;
    { The last path report that was written to the log, so that the same one
      is not written twice. Empty until the first has been written, which is
      also how the closing line knows whether anything was ever established. }
    FOverlayPathReported: string;
    { The last report in which every peer had settled on a path, and the time
      of day it was taken.

      Kept because the closing question is asked too late to answer it live.
      Tearing the transport down takes several seconds, by which time the
      assisted machine's ephemeral peer has usually left the account, and
      NetBird then describes it as `Connecting` with its counters at zero -
      a session that looks as though it carried nothing. This is what the
      session actually ran over. }
    FOverlayPathSettled: string;
    FOverlayPathSettledAt: string;
    { When to stop waiting for the path to settle. Zero while there is no
      session to wait on. }
    FOverlayPathSettleDeadlineTick: QWord;
    { True from the moment this machine has reason to believe a private
      network is coming - which is before there is anything to show for it,
      because minting the keys happens first. The local address is held on
      this, not on the network existing yet. }
    FOverlayExpected: Boolean;
    { One HTTP client for everything that talks to NetBird's API, so the
      certificate store and the discovered proxy are settled once. }
    FNetBirdHttp: IHttpClient;
    FNetBirdCheck: TNetBirdCheckTask;
    FNetBirdMint: TNetBirdMintTask;
    { The pair minted for this session, and what it takes to remove them
      again at the end of it. }
    FSessionKeys: TSessionKeys;
    FLocalName: UTF8String;
    FRendezvousIdentityTask: TRendezvousIdentityTask;
    FRendezvousPresence: TRendezvousRouter;
    FPublicRendezvous:Boolean;
    FSessionRendezvous:string;
    FRouteLogged:string;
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
    FLastCaptureActivity: TCaptureActivityStatistics;
    FVideoBackpressureSink: TBackpressureVideoFrameSink;
    FVideoBitrateController: TVideoBitrateAdaptationController;
    FVideoLastBackpressureDropped: QWord;
    FVideoLastEncoderFramesReplaced: QWord;
    FVideoHealthySamples: Cardinal;
    FVideoChangeSink: TDesktopChangeVideoFrameSink;
    FVideoConfigurationSink: IVideoEncoderConfigurationSink;
    FVideoAsyncDecoder: TAsyncVideoDecoder;
    FVideoAsyncDecoderKeyFrameRequests: QWord;
    FVideoDecoderNameLogged: string;
    FVideoBackendPolicy: TVideoBackendPolicy;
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
    FVideoRecoveryController: TVideoRecoveryController;
    FVideoResolutionController: TVideoResolutionAdaptationController;
    FVideoRateSnapshot: TVideoRateSnapshot;
    FVideoRateSnapshotValid: Boolean;
    FVideoFlowRateSnapshot: TVideoRateSnapshot;
    FVideoFlowRateSnapshotValid: Boolean;
    FVideoFlowTransportSnapshot: TVideoTransportSendStatistics;
    FVideoFlowTransportSnapshotValid: Boolean;
    FVideoLastPresenterFramesPresented: QWord;
    FVideoLastPresenterFramesQueued: QWord;
    FVideoLastRemoteStaleFrames: QWord;
    FVideoLastUiTimerTick: QWord;
    FVideoMaximumUiTimerGapMilliseconds: QWord;
    FVideoStartTick: QWord;
    FNextVideoTelemetryTick: QWord;
    FNextVideoFeedbackTick: QWord;
    FNextVideoSenderActivityTick: QWord;
    FVideoFeedbackRateSnapshot: TVideoRateSnapshot;
    FVideoFeedbackRateSnapshotValid: Boolean;
    FVideoLastCpuPercentTenths: Word;
    FVideoLastReceiverCongestionLevel: TVideoCongestionLevel;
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
    FVideoLastSenderCongestionLevel: TVideoCongestionLevel;
    FVideoLastPressureFramesEncoded: QWord;
    FVideoBitratePressureState: TSenderBitratePressureState;
    FVideoStaticRecoveryState: TStaticVideoRecoveryState;
    FRemoteVideoFeedbackReceivedTick: QWord;
    FNextVideoFlowTelemetryTick: QWord;
    FVideoSubmissionLogged: Boolean;
    FVideoWireSink: IVideoWireSink;
    function SelectedVideoProfileConfiguration: TVideoProfileConfiguration;
    function SelectedMonitorRegion: TCaptureRegion;
    function AttachedDisplayRegions: TCaptureRegionArray;
    procedure ConfigureSelectedMonitor;
    procedure MonitorSelectionChanged(Sender: TObject);
    procedure PopulateMonitorList;
    { Where the chosen screen is remembered, and the two halves of doing so. }
    function DisplayPreferencePath: string;
    procedure RememberChosenDisplay;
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
    procedure SendVideoReceiverFeedbackSample(ANowTick: QWord);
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
    procedure AbandonAdmission(const AReason: string);
    procedure HandleAdmissionEnvelope(const AEnvelope: UTF8String);
    procedure OpenAdmission;
    procedure OfferLocalAddress;
    procedure SendNetworkCredential;
    procedure ReceiveNetworkCredential(const AEnvelope: UTF8String);
    procedure ForgetNetworkCredential;
    { Joining the private network, and the waiting that follows. }
    function BeginOverlayJoin(const ASetupKey, AManagementUrl: string;
      APersistent: Boolean): Boolean;
    procedure MaintainOverlay;
    procedure OfferOverlayAddress;
    procedure ReceiveOverlayOffer(const AEnvelope: UTF8String);
    procedure DialThroughOverlay;
    function QualityMonitorNetBird: string;
    function QualityMonitorProxy:string;
    function ProxyOverlayPrepared: Boolean;
    procedure AbortOverlayPreparation(const AReason: string);
    procedure DialTheLocalAddress(const AReason: string);
    procedure HoldLocalAddress(const AHost: string; APort: Word);
    procedure LeaveOverlay;
    procedure GiveUpOnUnusedOverlay;
    procedure LogOverlayPath(const AWhen, APaths: string);
    procedure SampleOverlayPath;
    procedure ReportOverlayPathAtEnd;
    { Minting a session's keys from the personal access token, and taking them
      back out of the account afterwards. }
    function NetBirdHttp: IHttpClient;
    function BeginMintingSessionKeys(const AManagementUrl,
      AToken: string): Boolean;
    procedure CollectMintedKeys;
    procedure SendMintedCredential;
    procedure DisposeOfSessionCredentials;
    procedure VerifyTokenRequested(ASender: TObject);
    procedure CollectTokenVerification;
    procedure HoldShellStatus(const AText: string);
    procedure RestoreMainWindow;
    procedure ReturnToBeingReachable;
    procedure ReportRendezvousPresence;
    procedure GiveUpOnUnansweredDial;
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
    procedure DrainRendezvousPresence;
    procedure UpdateShellStatus(const AText: string);
    function PasswordPromptStillValid:Boolean;
    procedure PromptForTemporaryPassword;
    procedure RenderLatestRemoteFrame;
    procedure HandleUnhandledException(ASender: TObject; AException: Exception);
    procedure SendLocalCursorState;
    procedure UpdateRemoteControlCursorOverlay;
    procedure UpdateSessionIndicator;
    procedure StartVideoReceive;
    procedure StartVideoSend;
    function SessionVideoCodec: TVideoCodec;
    procedure StopVideoSession(AGraceful: Boolean);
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

{$R *.lfm}

const
  CONSENT_TIMEOUT_MS = 60 * 1000;
  { How long an identity is given to answer before the operator is told that
    nobody did. Long enough for a machine that is asleep or on a slow network
    to wake up and attach, short enough that a wrong number is not mistaken
    for a slow one. }
  DIAL_ANSWER_TIMEOUT_MS = 20 * 1000;
  { How long the technician holds a local address rather than dialling it,
    while both machines are joining the private network. Long enough for a
    first enrolment on either side, and bounded because a private network that
    never comes up must end in a session over the local network rather than in
    a wait nobody can explain. }
  OVERLAY_WAIT_TIMEOUT_MS = 30 * 1000;
  { How long a private network is kept for a session that has not arrived.

    Both ends can be left holding one. The technician proves the password,
    sends the credential and joins - and if the other machine is switched off
    at that moment, nothing else ever happens: the address it would have
    offered never comes, and there is no dial to time out because no dial was
    ever made. The assisted machine can be left the same way, having said
    where it is to somebody who never calls.

    Neither is harmless. A private network held open is a WireGuard client
    running for nothing, a peer registered in somebody's account, and a pair
    of setup keys that nobody will withdraw. }
  OVERLAY_IDLE_TIMEOUT_MS = 60 * 1000;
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
  PASSWORD_CLIPBOARD_LIFETIME_MS = 60 * 1000;
  PASSWORD_CLIPBOARD_RETRY_MS = 5 * 1000;

  { Bootstrap watermarks only. They are replaced by the latency-derived budget
    (VideoQueueBudgetForBitrate) as soon as the profile bitrate is known, and
    rescaled again on every bitrate adaptation. }
  REMOTE_VIDEO_MAXIMUM_UNACKNOWLEDGED_BYTES = 512 * 1024;
  REMOTE_VIDEO_CONGESTION_CLEAR_BYTES = 128 * 1024;
  REMOTE_VIDEO_CONGESTION_ELEVATED_BYTES = 384 * 1024;
  REMOTE_VIDEO_CONGESTION_SEVERE_BYTES = 768 * 1024;
  REMOTE_VIDEO_MAXIMUM_UNCHANGED_SILENCE_MS = 0;
  VIDEO_TELEMETRY_INTERVAL_MS = 5000;
  VIDEO_FLOW_TELEMETRY_INTERVAL_MS = 1000;
  { The receiver feedback is a control signal, not telemetry: at the 5 second
    telemetry cadence the sender reacts a whole bitrate step behind whatever
    the receiver is actually experiencing. }
  VIDEO_FEEDBACK_INTERVAL_MS = 1000;
  VIDEO_RECOVERY_STALL_TIMEOUT_MS = 6000;
  VIDEO_RECOVERY_COOLDOWN_MS = 10000;
  VIDEO_RECOVERY_MAXIMUM_CONSECUTIVE_REQUESTS = 3;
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

function ReceiverFeedbackCongestionLevel(
  const AFeedback: TVideoReceiverFeedback): TVideoCongestionLevel;
begin
  Result := VideoReceiverCongestionLevel(
    AFeedback.DisplayQueueMilliseconds,
    AFeedback.DecodedFramesPerSecondTenths,
    AFeedback.DisplayedFramesPerSecondTenths,
    AFeedback.StaleFramesReplacedSinceLastReport,
    AFeedback.CpuPercentTenths);
end;

function MaximumCongestionLevel(ALeft, ARight: TVideoCongestionLevel):
  TVideoCongestionLevel;
begin
  if Ord(ALeft) >= Ord(ARight) then
    Result := ALeft
  else
    Result := ARight;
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
  DeviceCredential: IMsQuicCredentialSource;
  PlatformCompatibility: TWindowsCompatibility;
  HardwareEncoderCount: DWORD;
  HardwareEncoderActivatedCount: DWORD;
  HardwareEncoderAsyncCount: DWORD;
  HardwareEncoderEventDrivenCount: DWORD;
  HardwareEncoderError: string;
begin
  FQueue := TUiEventQueue.Create;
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
  FArchiveInbox := TStringList.Create;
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
  try FWallpaper := TDesktopWallpaperGuard.Create(LetsAssistDataDirectory);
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
  FVideoQualityProfile := vqpQuality;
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
    if FDeviceId = '' then
      StartRendezvousIdentity(SigningSecret)
    else if not StartRendezvousPresence(rrReceiver, DigitsOnly(FDeviceId)) then
      Log(llWarning, 'This machine could not attach to the rendezvous and ' +
        'cannot be reached by its number until it does');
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
    FSession.SetObserver(Self);
    FFiles := TFileTransferForm.Create(Self);
    FFiles.OnSendPacket := @SendFilePacket;
    FFiles.OnActivity := @FileActivity;
    FFiles.OnPriority := @FilePriority;
    FSession.OnVideoQualityMessage := @VideoQualityMessageReceived;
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
  ActiveControl := FRemoteIdEdit;
end;

procedure TLetsAssistMainForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FNetworkAvailability);
  FBackgroundClosing := True;
  FreeAndNil(FGuiComboLayout);
  Application.RemoveAsyncCalls(Self);
  TimerUi.Enabled := False;
  StopRendezvousPresence;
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
  ClearCopiedPassword(False);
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
  FreeAndNil(FSession);
  FInputInjector := nil;
  FWindowsInputInjector := nil;
  FreeAndNil(FTransport);
  SecureClearString(FTemporaryPassword);
  SecureClearString(FAdmittedPassword);
  SecureClearBytes(FAdmissionSessionKey);
  ForgetNetworkCredential;
  { Preserve the received snapshot if the session was still closing.
    An archive already finalized is inactive and is not exported twice. }
  FinalizeDiagnosticLogs;
  LeaveOverlay;
  if Assigned(FLogShare) then
  begin
    FLogShare.StopSharing;
    FreeAndNil(FLogShare);
  end;
  FreeAndNil(FLogArchive);
  FreeAndNil(FArchiveInbox);
  FreeAndNil(FPeerLines);
  DoneCriticalSection(FPeerLogLock);
  if Assigned(FNetBirdCheck) then
  begin
    FNetBirdCheck.WaitFor;
    FreeAndNil(FNetBirdCheck);
  end;
  FNetBirdHttp := nil;
  FreeAndNil(FAdmission);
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
procedure TLetsAssistMainForm.PopulateMonitorList;
var
  Bounds: TRect;
  Found: string;
  Index: Integer;
  PrimarySuffix: string;
begin
  { Asked afresh. The LCL keeps the list it built last time and rebuilds it
    only when told to, so without this a rebuild would faithfully reproduce
    whatever was true at startup. }
  Screen.UpdateMonitors;
  ComboMonitor.Items.Clear;
  Found := '';
  SetLength(FMonitorRegions, Screen.MonitorCount);
  for Index := 0 to Screen.MonitorCount - 1 do
  begin
    Bounds := Screen.Monitors[Index].BoundsRect;
    FMonitorRegions[Index] := CreateCaptureRegion(Bounds.Left, Bounds.Top,
      Bounds.Right - Bounds.Left, Bounds.Bottom - Bounds.Top);
    if Screen.Monitors[Index].Primary then
      PrimarySuffix := ' (primary)'
    else
      PrimarySuffix := '';
    ComboMonitor.Items.Add(Format('Monitor %d - %dx%d%s', [Index + 1,
      FMonitorRegions[Index].Width, FMonitorRegions[Index].Height,
      PrimarySuffix]));
    if Found <> '' then
      Found := Found + ', ';
    { The position as well as the size. A screen placed left of or above the
      primary one has negative coordinates, and that is the arrangement the
      capture, the pointer and the injected input have only ever been tested
      against by deterministic tests. }
    Found := Found + Format('%d: %dx%d at %d,%d%s', [Index + 1,
      FMonitorRegions[Index].Width, FMonitorRegions[Index].Height,
      FMonitorRegions[Index].Left, FMonitorRegions[Index].Top,
      PrimarySuffix]);
    if Screen.Monitors[Index].Primary then
      ComboMonitor.ItemIndex := Index;
  end;
  if (ComboMonitor.ItemIndex < 0) and (ComboMonitor.Items.Count > 0) then
    ComboMonitor.ItemIndex := 0;
  if Found = '' then
    Log(llWarning, 'No display was found to capture')
  else
    Log(llInfo, Format('Displays found: %d - %s',
      [Screen.MonitorCount, Found]));
end;

function TLetsAssistMainForm.SelectedMonitorRegion: TCaptureRegion;
begin
  if (ComboMonitor.ItemIndex < 0) or
    (ComboMonitor.ItemIndex >= Length(FMonitorRegions)) then
    raise Exception.Create('No capture monitor is available');
  Result := FMonitorRegions[ComboMonitor.ItemIndex];
end;

{ The screens attached at this moment, read afresh rather than from the list.

  The list is built once, at startup, and nothing rebuilds it: a screen
  unplugged while the application is open is still in it. That is a known
  limitation and is left as one - watching for the change means a message
  pump and a platform-specific hook, and this project is going to have to
  build for more than one platform. What must not be left is what the stale
  entry does when it is chosen. }
function TLetsAssistMainForm.AttachedDisplayRegions: TCaptureRegionArray;
var
  Bounds: TRect;
  Index: Integer;
begin
  { The LCL keeps its list until something asks for it again, so asking is
    the point of this call. Portable: every widgetset implements it. }
  Screen.UpdateMonitors;
  SetLength(Result, Screen.MonitorCount);
  for Index := 0 to Screen.MonitorCount - 1 do
  begin
    Bounds := Screen.Monitors[Index].BoundsRect;
    Result[Index] := CreateCaptureRegion(Bounds.Left, Bounds.Top,
      Bounds.Right - Bounds.Left, Bounds.Bottom - Bounds.Top);
  end;
end;

procedure TLetsAssistMainForm.ConfigureSelectedMonitor;
var
  Attached: TCaptureRegionArray;
  Chosen: TCaptureRegion;
begin
  if Assigned(FVideoCaptureWorker) then
    raise Exception.Create('Cannot change monitor while capture is active');
  FConfiguringMonitor := True;
  try
  Chosen := SelectedMonitorRegion;
  { Checked against what is there, not against what was there when the list
    was built.

    Without this the failure is silent and complete: Desktop Duplication
    matches its output by exact rectangle and refuses, the wrapper falls back
    to GDI, and GDI reads a rectangle out of a desktop that no longer contains
    it - so the assisted machine shares a black picture, the session reports
    no fault of any kind, and nobody can tell why. }
  Attached := AttachedDisplayRegions;
  if IndexOfRememberedDisplay(Attached, Chosen) < 0 then
  begin
    if Length(Attached) = 0 then
      raise Exception.Create('No screen is attached to capture');
    Log(llWarning, Format('The chosen screen (%dx%d at %d,%d) is no longer ' +
      'attached; the list has been rebuilt and the primary screen selected',
      [Chosen.Width, Chosen.Height, Chosen.Left, Chosen.Top]));
    { Rebuilt here rather than watched for. This is the one moment the
      question is being asked anyway, and answering it with a stale list would
      only move the fault one step along. }
    PopulateMonitorList;
    Chosen := SelectedMonitorRegion;
    if IndexOfRememberedDisplay(AttachedDisplayRegions, Chosen) < 0 then
      raise Exception.Create('No attached screen could be selected to ' +
        'capture');
  end;
  FSelectedCaptureRegion := Chosen;
  FCapture := CreateWindowsScreenCaptureForRegion(FSelectedCaptureRegion,
    FLogShare);
  if Assigned(FWindowsInputInjector) then
    FWindowsInputInjector.SetTargetRegion(FSelectedCaptureRegion);
  if Assigned(FRemoteCursorOverlay) then
    FRemoteCursorOverlay.SetTargetRegion(FSelectedCaptureRegion);
  finally
    FConfiguringMonitor := False;
  end;
end;

function TLetsAssistMainForm.DisplayPreferencePath: string;
begin
  { The same directory the logs now use, asked of the one place that knows
    where it is rather than worked out again here. }
  Result := LetsAssistDataDirectory + 'display-v1.txt';
end;

{ Written when a person chooses, not when a session starts.

  Never allowed to fail loudly. A screen that could not be remembered costs
  one choice at the next launch; a session that could not start because a
  preference file was unwritable would cost the whole point of the
  application. }
procedure TLetsAssistMainForm.RememberChosenDisplay;
var
  Lines: TStringList;
begin
  try
    ForceDirectories(ExtractFileDir(DisplayPreferencePath));
    Lines := TStringList.Create;
    try
      Lines.Add(FormatRememberedDisplay(FSelectedCaptureRegion));
      WriteSettings(DisplayPreferencePath, Lines);
    finally
      Lines.Free;
    end;
  except
    on E: Exception do
      Log(llWarning, 'The chosen screen could not be remembered: ' +
        E.Message);
  end;
end;

{ Read at startup, after the list has been built.

  The screen that is no longer there is the case worth getting right, and it
  is the ordinary one: a laptop remembers the screen it was docked to and is
  then opened on a train. Nothing matches, the primary screen stays selected,
  and the log says which of the two happened - because a person who chose the
  second screen yesterday and is looking at the first one today deserves to
  find out why from the log rather than by guessing. }
procedure TLetsAssistMainForm.SelectRememberedDisplay;
var
  Found: Integer;
  Lines: TStringList;
  Remembered: TCaptureRegion;
begin
  if not SettingsExist(DisplayPreferencePath) then
    Exit;
  Lines := TStringList.Create;
  try
    try
      ReadSettings(DisplayPreferencePath, Lines);
    except
      on E: Exception do
      begin
        Log(llWarning, 'The remembered screen could not be read: ' +
          E.Message);
        Exit;
      end;
    end;
    if (Lines.Count = 0) or
      not ParseRememberedDisplay(Lines[0], Remembered) then
    begin
      Log(llWarning, 'The remembered screen was not in a form this ' +
        'understands; the primary screen is selected');
      Exit;
    end;
  finally
    Lines.Free;
  end;
  Found := IndexOfRememberedDisplay(FMonitorRegions, Remembered);
  if Found < 0 then
  begin
    Log(llInfo, Format('The screen remembered from last time (%dx%d at ' +
      '%d,%d) is not attached; the primary screen is selected',
      [Remembered.Width, Remembered.Height, Remembered.Left,
      Remembered.Top]));
    Exit;
  end;
  ComboMonitor.ItemIndex := Found;
  Log(llInfo, Format('Screen remembered from last time: %dx%d at %d,%d',
    [Remembered.Width, Remembered.Height, Remembered.Left, Remembered.Top]));
end;

{ A screen chosen from the list takes effect when it is chosen.

  It did not, and the way it failed was worse than not offering the choice at
  all. Until 0.3.166 the list was disabled the moment this machine started
  listening, which is milliseconds after the window opens, so nobody could
  reach it. 0.3.166 enabled it and stopped there: the selection was still read
  only where the capture is built, which is when listening starts. A person
  choosing the second screen therefore changed nothing, and because this
  machine starts listening again after every session, the choice arrived one
  session late - the log shows it applied at 12:08:05, seventeen seconds after
  the session it was meant for had begun and one second after it had ended.
  Chosen, ignored, and then silently obeyed for the next caller.

  Refused rather than attempted while a capture is running: that is what the
  list being disabled is for, and this is the same rule in the one place that
  can enforce it. }
procedure TLetsAssistMainForm.MonitorSelectionChanged(Sender: TObject);
var
  Chosen: TCaptureRegion;
begin
  if FConfiguringMonitor or (Length(FMonitorRegions) = 0) or
    Assigned(FVideoCaptureWorker) then
    Exit;
  if (ComboMonitor.ItemIndex < 0) or
    (ComboMonitor.ItemIndex >= Length(FMonitorRegions)) then
    Exit;
  Chosen := FMonitorRegions[ComboMonitor.ItemIndex];
  { Nothing to do when it is what is already being captured. The list is
    filled and its index set during startup, and the theme rebuilds the
    control's handle afterwards; both can raise this without anybody having
    chosen anything. }
  if (Chosen.Left = FSelectedCaptureRegion.Left) and
    (Chosen.Top = FSelectedCaptureRegion.Top) and
    (Chosen.Width = FSelectedCaptureRegion.Width) and
    (Chosen.Height = FSelectedCaptureRegion.Height) then
    Exit;
  try
    ConfigureSelectedMonitor;
    Log(llInfo, Format('Capture monitor changed to %dx%d at %d,%d',
      [FSelectedCaptureRegion.Width, FSelectedCaptureRegion.Height,
      FSelectedCaptureRegion.Left, FSelectedCaptureRegion.Top]));
    RememberChosenDisplay;
  except
    { Said rather than swallowed. A choice that could not be honoured is
      exactly the case where the log has to carry the reason, because the
      window will go on showing the screen that was chosen. }
    on E: Exception do
      Log(llWarning, 'The capture monitor could not be changed: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.ResetProcessResourceTelemetry;
begin
  FProcessResourceSnapshot := Default(TProcessResourceSnapshot);
  FProcessResourceSnapshotValid := CaptureCurrentProcessResourceSnapshot(
    FProcessResourceSnapshot);
end;

procedure TLetsAssistMainForm.ClearCopiedPassword(AOnlyIfExpired: Boolean);
var
  AttemptCompleted: Boolean;
  ShouldClear: Boolean;
begin
  if FPasswordClipboardClearTick = 0 then
    Exit;
  if AOnlyIfExpired and not SensitiveClipboardLeaseExpired(
    FPasswordClipboardClearTick, GetTickCount64) then
    Exit;
  AttemptCompleted := False;
  try
    ShouldClear := ClearWindowsClipboardTextIfUnchanged(
      FPasswordClipboardText, FPasswordClipboardSequence);
    if ShouldClear then
      Log(llInfo, 'Copied temporary password cleared from the clipboard');
    AttemptCompleted := True;
  except
    on E: Exception do
    begin
      FPasswordClipboardClearTick := GetTickCount64 +
        PASSWORD_CLIPBOARD_RETRY_MS;
      Log(llWarning, 'Copied temporary password could not be cleared: ' +
        E.Message);
    end;
  end;
  if AttemptCompleted then
  begin
    FPasswordClipboardClearTick := 0;
    FPasswordClipboardSequence := 0;
    FPasswordClipboardText := '';
  end;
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
begin Result := VideoQualityProfileConfiguration(FVideoQualityProfile); end;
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

procedure TLetsAssistMainForm.DisconnectAssistantSession(Sender: TObject);
begin
  if FOverlayPrepareDeadlineTick <> 0 then
  begin
    AbortOverlayPreparation('Connection cancelled');
    Exit;
  end;
  if Assigned(FRemoteSessionForm) then FRemoteSessionForm.BeginSessionClose;
  if Assigned(FSession) then
  begin
    if BeginArchiveDisconnect then Exit;
    StopVideoSession(True);
    FSession.Disconnect('User requested disconnect');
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
    FVideoAsyncDecoderKeyFrameRequests := 0;
    FVideoDecoderNameLogged := '';
    FVideoDecoder := FVideoAsyncDecoder;
    FVideoReceivePipeline := TSessionVideoReceivePipeline.Create(
      FVideoDecoder, FRemoteFrameSink, SessionVideoCodec);
    FVideoRecoveryController := TVideoRecoveryController.Create(
      VIDEO_RECOVERY_STALL_TIMEOUT_MS, VIDEO_RECOVERY_COOLDOWN_MS,
      VIDEO_RECOVERY_MAXIMUM_CONSECUTIVE_REQUESTS);
    FSession.SetVideoObserver(FVideoReceivePipeline);
    Log(llInfo, 'Waiting for the receiver video stream');
    FSession.AnnounceVideoReceiveReady;
    StartTick := GetTickCount64;
    FVideoStartTick := StartTick;
    FVideoRateSnapshot := Default(TVideoRateSnapshot);
    FVideoRateSnapshot.TimestampMilliseconds := StartTick;
    FVideoRateSnapshotValid := True;
    FNextVideoTelemetryTick := StartTick + VIDEO_TELEMETRY_INTERVAL_MS;
    FNextVideoFeedbackTick := StartTick + VIDEO_FEEDBACK_INTERVAL_MS;
    FVideoFeedbackRateSnapshot := Default(TVideoRateSnapshot);
    FVideoFeedbackRateSnapshot.TimestampMilliseconds := StartTick;
    FVideoFeedbackRateSnapshotValid := True;
    FVideoLastCpuPercentTenths := 0;
    FVideoLastReceiverCongestionLevel := vclClear;
    FVideoLastReceiverCongestionReason := vrcrClear;
    FVideoLastKeyFramesProduced := 0;
    FVideoReasonTallyLogged := '';
    FillChar(FVideoReceiverCongestionReasonCounts,
      SizeOf(FVideoReceiverCongestionReasonCounts), 0);
    FVideoLastSenderCongestionLevel := vclClear;
    FVideoLastPressureFramesEncoded := 0;
    FVideoBitratePressureState := Default(TSenderBitratePressureState);
    FVideoStaticRecoveryState := Default(TStaticVideoRecoveryState);
    FRemoteVideoFeedbackReceivedTick := 0;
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
      FreeAndNil(FVideoRecoveryController);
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
    Profile := SelectedVideoProfileConfiguration;
    ProfileName := VideoQualityProfileName(FVideoQualityProfile);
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
    FVideoFramerObject := TVideoPacketFramer.Create(FVideoWireSink);
    FVideoFramer := FVideoFramerObject;
    FVideoConfigurationSink := FVideoFramerObject;
    if FVideoBackendPolicy.ForceSoftware then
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
      Max(300000, Profile.TargetBitrateBitsPerSecond div 4), 20000, True);
    InitialBitrate := FVideoBitrateController.Statistics.CurrentBitrateBitsPerSecond;
    FVideoEncodingPipeline := TAdaptiveVideoEncodingPipeline.Create(
      FVideoEncoder, FVideoConfigurationSink, FVideoFramer,
      Profile.FramesPerSecond, InitialBitrate,
      Profile.MaxWidth, Profile.MaxHeight, TWindowsD3D11FrameScaler.Create, SessionVideoCodec);
    FVideoResolutionController := TVideoResolutionAdaptationController.Create(
      Profile.MaxWidth, Profile.MaxHeight,
      Profile.TargetBitrateBitsPerSecond);
    FVideoLastBackpressureDropped := 0;
    FVideoLastEncoderFramesReplaced := 0;
    FVideoHealthySamples := 0;
    FVideoBackpressureSink := TBackpressureVideoFrameSink.Create(
      FVideoEncodingPipeline, @FSession.PendingVideoBytes,
      REMOTE_VIDEO_MAXIMUM_UNACKNOWLEDGED_BYTES,
      @FSession.VideoTransportSendStatistics);
    FVideoChangeSink := TDesktopChangeVideoFrameSink.Create(
      FVideoBackpressureSink, REMOTE_VIDEO_MAXIMUM_UNCHANGED_SILENCE_MS,
      Profile.FramesPerSecond, Profile.IdleFramesPerSecond, 1000,
      @FSession.PendingVideoBytes, REMOTE_VIDEO_CONGESTION_CLEAR_BYTES,
      REMOTE_VIDEO_CONGESTION_ELEVATED_BYTES,
      REMOTE_VIDEO_CONGESTION_SEVERE_BYTES,
      @FSession.VideoTransportSendStatistics,
      @FVideoEncodingPipeline.ReadyForStaticRefresh);
    FVideoChangeSink.SetTargetBitrateBitsPerSecond(
      InitialBitrate);
    FVideoBackpressureSink.SetTargetBitrateBitsPerSecond(
      InitialBitrate);
    FVideoCaptureSink := FVideoChangeSink;
    FVideoCaptureWorker := TCaptureWorker.Create(FCapture,
      FVideoCaptureSink, Profile.FramesPerSecond, 3, StartupGate);
    FVideoCaptureWorker.StartCapture;
    FVideoStartTick := GetTickCount64;
    FVideoRateSnapshot := Default(TVideoRateSnapshot);
    FVideoRateSnapshot.TimestampMilliseconds := FVideoStartTick;
    FVideoRateSnapshotValid := True;
    FNextVideoTelemetryTick := GetTickCount64 + VIDEO_TELEMETRY_INTERVAL_MS;
    FVideoFlowRateSnapshot := FVideoRateSnapshot;
    FVideoFlowRateSnapshotValid := True;
    FVideoFlowTransportSnapshot := FSession.VideoTransportSendStatistics;
    FVideoFlowTransportSnapshotValid := True;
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
    if Assigned(FVideoRecoveryController) then
      RecoveryStatistics := FVideoRecoveryController.Statistics;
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
  FVideoLastBackpressureDropped := 0;
  FVideoLastEncoderFramesReplaced := 0;
  FVideoHealthySamples := 0;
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
  FreeAndNil(FVideoRecoveryController);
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
  FVideoRateSnapshot := Default(TVideoRateSnapshot);
  FVideoRateSnapshotValid := False;
  FVideoFlowRateSnapshot := Default(TVideoRateSnapshot);
  FVideoFlowRateSnapshotValid := False;
  FVideoFlowTransportSnapshot := Default(TVideoTransportSendStatistics);
  FVideoFlowTransportSnapshotValid := False;
  FNextVideoTelemetryTick := 0;
  FNextVideoFeedbackTick := 0;
  FNextVideoSenderActivityTick := 0;
  FLastCaptureActivity := Default(TCaptureActivityStatistics);
  FVideoFeedbackRateSnapshot := Default(TVideoRateSnapshot);
  FVideoFeedbackRateSnapshotValid := False;
  FVideoLastCpuPercentTenths := 0;
  FVideoLastReceiverCongestionLevel := vclClear;
  FVideoLastReceiverCongestionReason := vrcrClear;
  FVideoLastKeyFramesProduced := 0;
  FVideoReasonTallyLogged := '';
  FillChar(FVideoReceiverCongestionReasonCounts,
    SizeOf(FVideoReceiverCongestionReasonCounts), 0);
  FVideoLastSenderCongestionLevel := vclClear;
  FVideoLastPressureFramesEncoded := 0;
  FVideoBitratePressureState := Default(TSenderBitratePressureState);
  FVideoStaticRecoveryState := Default(TStaticVideoRecoveryState);
  FRemoteVideoFeedbackReceivedTick := 0;
  FNextVideoFlowTelemetryTick := 0;
  FVideoFirstFrameLogged := False;
  FVideoFailureReported := False;
  FVideoNoOutputFallbackRequested := False;
  FVideoNoOutputFallbackRequestTick := 0;
  FVideoSubmissionLogged := False;
  FRemoteFirstFrameLogged := False;
  FRemoteAcceleratedPresentationLogged := False;
  FRemotePresenterResizeCountLogged := 0;
  FRemotePresenterFeedbackDeferralPending := False;
  FRemotePresenterTargetRebindsLogged := 0;
  FRemotePresentationFailureLogged := False;
  if Assigned(FRemoteFrameBuffer) then
    FRemoteFrameBuffer.Clear;
  FRemoteCursorAvailable := False;
  FRemoteVideoFeedbackAvailable := False;
  FRemoteVideoFeedback := Default(TVideoReceiverFeedback);
  FVideoLastPresenterFramesPresented := 0;
  FVideoLastPresenterFramesQueued := 0;
  FVideoLastRemoteStaleFrames := 0;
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
function VideoQualityWireName(Profile: TVideoQualityProfile): UTF8String;
begin
  case Profile of
    vqpBalanced: Result := 'balanced';
    vqpDataSaver: Result := 'data-saver';
  else Result := 'quality'; end;
end;
procedure TLetsAssistMainForm.VideoQualityClicked(Sender: TObject);
begin
  if not Assigned(FSession) or (FVideoQualityPending <> 0) then Exit;
  if Sender = FRemoteSessionForm.BalancedItem then FRequestedVideoQuality := vqpBalanced
  else if Sender = FRemoteSessionForm.DataSaverItem then FRequestedVideoQuality := vqpDataSaver
  else FRequestedVideoQuality := vqpQuality;
  if FRequestedVideoQuality = FVideoQualityProfile then Exit;
  if FSession.SendVideoQualityMessage(VideoQualityWireName(FRequestedVideoQuality)) then
  begin
    FVideoQualityPending := GetTickCount64;
    FRemoteSessionForm.VideoQualityMenu.Enabled := False;
  end;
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
procedure TLetsAssistMainForm.ApplyVideoQualityMessage(const AMessage: string);
var Profile: TVideoQualityProfile; Configuration: TVideoProfileConfiguration;
  Bitrate: Cardinal; Resolution: TVideoResolutionAdaptationController;
begin
  if not Assigned(FSession) or not FSession.VideoQualityNegotiated then Exit;
  if FSessionRole = urReceiver then
  begin
    if AMessage = 'quality' then Profile := vqpQuality
    else if AMessage = 'balanced' then Profile := vqpBalanced
    else if AMessage = 'data-saver' then Profile := vqpDataSaver else Exit;
    try
      if not Assigned(FVideoEncodingPipeline) or not Assigned(FVideoBitrateController) or
        not Assigned(FVideoChangeSink) then raise Exception.Create('Video sender is not ready');
      Configuration := VideoQualityProfileConfiguration(Profile);
      Resolution := TVideoResolutionAdaptationController.Create(Configuration.MaxWidth,
        Configuration.MaxHeight, Configuration.TargetBitrateBitsPerSecond);
      FVideoResolutionController.Free; FVideoResolutionController := Resolution;
      Bitrate := FVideoBitrateController.SetProfileLimits(Configuration.TargetBitrateBitsPerSecond,
        Max(300000, Configuration.TargetBitrateBitsPerSecond div 4));
      FVideoEncodingPipeline.RequestProfile(Configuration, Bitrate);
      FVideoChangeSink.SetProfileFrameRates(Configuration.FramesPerSecond, Configuration.IdleFramesPerSecond);
      FVideoChangeSink.SetTargetBitrateBitsPerSecond(Bitrate);
      FVideoBackpressureSink.SetTargetBitrateBitsPerSecond(Bitrate);
      FVideoQualityProfile := Profile;
      Log(llInfo, Format('Remote video quality %s requested: peak %d FPS, idle %d FPS, ceiling %d bit/s, maximum %dx%d',
        [VideoQualityProfileName(Profile), Configuration.FramesPerSecond, Configuration.IdleFramesPerSecond,
        Configuration.TargetBitrateBitsPerSecond, Configuration.MaxWidth, Configuration.MaxHeight]));
      FSession.SendVideoQualityMessage('ok:' + VideoQualityWireName(Profile));
    except on E: Exception do
      begin Log(llWarning, 'Video quality change failed: ' + E.Message); FSession.SendVideoQualityMessage('error'); end;
    end;
  end
  else if (FSessionRole = urAssistant) and (FVideoQualityPending <> 0) then
  begin
    if AMessage = 'ok:' + VideoQualityWireName(FRequestedVideoQuality) then
    begin
      FVideoQualityProfile := FRequestedVideoQuality;
      FRemoteSessionForm.SetVideoQualitySelection(Ord(FVideoQualityProfile));
      FVideoQualityPending := 0;
    end
    else if AMessage = 'error' then
    begin
      FVideoQualityPending := 0;
      MessageDlg('The remote computer could not change the video quality.', mtWarning, [mbOK], 0);
    end;
  end;
end;
procedure TLetsAssistMainForm.WallpaperClicked(Sender: TObject);
var Command: UTF8String;
begin
  if not Assigned(FSession) or (FWallpaperPending <> 0) then Exit;
  if FRemoteSessionForm.HideWallpaperItem.Checked then Command := 'show' else Command := 'hide';
  if FSession.SendWallpaperMessage(Command) then
  begin
    FWallpaperPending := GetTickCount64;
    FRemoteSessionForm.HideWallpaperItem.Enabled := False;
  end;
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
var WasHidden: Boolean;
begin
  FWallpaperPending := 0;
  if Assigned(FRemoteSessionForm) then FRemoteSessionForm.HideWallpaperItem.Checked := False;
  if not Assigned(FWallpaper) or (GetTickCount64 < FWallpaperRestoreRetry) then Exit;
  WasHidden := FWallpaper.Hidden;
  try
    FWallpaper.Restore;
    FWallpaperRestoreRetry := 0;
    if WasHidden then Log(llInfo, 'Desktop wallpaper session override restored');
  except on E: Exception do
    begin
      FWallpaperRestoreRetry := GetTickCount64 + 10000;
      Log(llWarning, 'Wallpaper restore deferred: ' + E.Message);
    end;
  end;
end;
procedure TLetsAssistMainForm.ApplyWallpaperMessage(const AMessage: string);
var Reply: UTF8String;
begin
  if not Assigned(FSession) or not FSession.WallpaperNegotiated then Exit;
  if FSessionRole = urReceiver then
  begin
    if not FSession.CanReceiveRemoteInput then Exit;
    Reply := 'error';
    try
      if not Assigned(FWallpaper) then raise Exception.Create('Wallpaper control unavailable');
      if AMessage = 'hide' then FWallpaper.Hide
      else if AMessage = 'show' then FWallpaper.Restore else Exit;
      if FWallpaper.Hidden then Reply := 'hidden' else Reply := 'visible';
      Log(llInfo, 'Desktop wallpaper session override: ' + Reply);
    except on E: Exception do Log(llWarning, 'Wallpaper change failed: ' + E.Message); end;
    FSession.SendWallpaperMessage(Reply);
  end
  else if FSessionRole = urAssistant then
  begin
    FWallpaperPending := 0;
    if AMessage = 'hidden' then FRemoteSessionForm.HideWallpaperItem.Checked := True
    else if AMessage = 'visible' then FRemoteSessionForm.HideWallpaperItem.Checked := False
    else if AMessage = 'error' then
      MessageDlg('The remote computer could not change the desktop wallpaper.', mtWarning, [mbOK], 0);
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
  if not Assigned(FSession) or not FSession.DiagnosticLogsNegotiated then Exit;
  { Only the archive protocol carries an authenticated original filename and
    a verifiable snapshot. Legacy raw batches are no longer collected. }
  if not IsArchivePacket(ALines) then Exit;
  EnterCriticalSection(FPeerLogLock);
  try
    if (Length(ALines) <= 1900) and (FArchiveInbox.Count < 32) then
      FArchiveInbox.Add(string(ALines));
  finally LeaveCriticalSection(FPeerLogLock); end;
end;

procedure TLetsAssistMainForm.FinalizeDiagnosticLogs;
var Path: string;
begin
  if not FSessionLogsShared then Exit;
  if not Assigned(FLogArchive) or not FLogArchive.Active then Exit;
  try
    if not FLogArchive.Sender then
    begin
      Path := FLogArchive.SaveReceivedLog(LetsAssistLogDirectory);
      if Path <> '' then
        Log(llInfo, 'Assisted session log saved: ' + ExtractFileName(Path));
    end;
  except
    on E: Exception do Log(llWarning, 'Diagnostic export incomplete; received data retained: ' + E.Message);
  end;
  FLogArchive.Stop;
  FArchiveDeadline := 0;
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
  if (Level <> FVideoLastReceiverCongestionLevel) or
    (Reason <> FVideoLastReceiverCongestionReason) then
  begin
    Log(llInfo, Format('Receiver pressure %s (%s): display queue %d ms, ' +
      'decoded/displayed %d.%d/%d.%d FPS, frames lost %d, CPU %d.%d%%',
      [VideoCongestionLevelName(Level),
      VideoReceiverCongestionReasonName(Reason),
      AFeedback.DisplayQueueMilliseconds,
      AFeedback.DecodedFramesPerSecondTenths div 10,
      AFeedback.DecodedFramesPerSecondTenths mod 10,
      AFeedback.DisplayedFramesPerSecondTenths div 10,
      AFeedback.DisplayedFramesPerSecondTenths mod 10,
      AFeedback.StaleFramesReplacedSinceLastReport,
      AFeedback.CpuPercentTenths div 10,
      AFeedback.CpuPercentTenths mod 10]));
    FVideoLastReceiverCongestionReason := Reason;
  end;
  FVideoLastReceiverCongestionLevel := Level;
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
  FBackgroundClosing := True;
  StopRendezvousPresence;
  if Assigned(FRendezvousIdentityTask) then
  begin
    FRendezvousIdentityTask.Cancel;
    FRetiringThreads.Add(FRendezvousIdentityTask);
    FRendezvousIdentityTask := nil;
  end;
  if Assigned(FFiles) then FFiles.SetConnection(False, '', '');
  CanClose := (FRetiringThreads.Pending = 0) and (FileJobsPending = 0);
  if not CanClose then
  begin
    UpdateShellStatus('Closing connections...');
    Enabled := False;
  end;
end;

procedure TLetsAssistMainForm.CloseAfterArchive(Data: PtrInt);
begin Close; end;

function TLetsAssistMainForm.BeginArchiveDisconnect: Boolean;
begin
  Result := Assigned(FLogArchive) and FLogArchive.Active and
    Assigned(FSession) and (FSession.State = ssReady);
  if not Result or (FArchiveDeadline <> 0) then Exit;
  FArchiveDeadline := GetTickCount64 + 5000;
  FArchiveDrainStarted := GetTickCount64;
  FArchiveLastProgress := FArchiveDrainStarted;
  FArchiveDeliveredBytes := FLogArchive.DeliveredBytes;
  FRemoteInputCapture := False;
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.BeginSessionClose;
    FRemoteSessionForm.Hide;
  end;
  if FSession.CanSendRemoteInput or FSession.CanReceiveRemoteInput then
    FSession.RevokeControl('Session ending');
  StopVideoSession(True);
  Log(llInfo, 'Remote desktop stopped; final diagnostic snapshot follows');
  FLogArchive.BeginClose(FCrashLogger.SnapshotSize);
end;

procedure TLetsAssistMainForm.TickLogArchive;
var Batch: TStringList; I: Integer; Packet: UTF8String; Tick: QWord;
  Closing: Boolean;
begin
  if not Assigned(FLogArchive) or not FLogArchive.Active or
    not Assigned(FSession) or (FSession.State <> ssReady) then Exit;
  Batch := TStringList.Create;
  try
    EnterCriticalSection(FPeerLogLock);
    try Batch.Assign(FArchiveInbox); FArchiveInbox.Clear;
    finally LeaveCriticalSection(FPeerLogLock); end;
    try
      for I := 0 to Batch.Count - 1 do FLogArchive.Receive(UTF8String(Batch[I]));
      if FLogArchive.RemoteClosing then BeginArchiveDisconnect;
      Tick := GetTickCount64;
      if FArchiveDeadline <> 0 then
      begin
        if FLogArchive.DeliveredBytes > FArchiveDeliveredBytes then
        begin
          FArchiveDeliveredBytes := FLogArchive.DeliveredBytes;
          FArchiveLastProgress := Tick;
        end;
        FArchiveDeadline := ArchiveDrainDeadline(Tick, FArchiveDrainStarted,
          FArchiveLastProgress);
      end;
      if (Tick >= FArchiveTick) and FSession.CanSendLogLines then
      begin
        FArchiveTick := Tick + 50;
        Packet := FLogArchive.NextPacket(Tick);
        if (Packet <> '') and not FSession.SendLogLines(Packet) then
          FLogArchive.RetryPacket(Packet);
      end;
      if (FSession.State = ssReady) and (FArchiveDeadline <> 0) and
        (FLogArchive.CloseReady or (Tick >= FArchiveDeadline)) then
      begin
        FArchiveDeadline := 0;
        if FLogArchive.CloseReady then begin
          Log(llInfo, 'Diagnostic drain completed: ' + FLogArchive.TransferStatistics);
          FSession.Disconnect('Remote desktop stopped; diagnostic drain completed');
        end else begin
          Log(llWarning, 'Diagnostic drain deadline reached; original logs retained: ' + FLogArchive.TransferStatistics);
          FSession.Disconnect('Remote desktop stopped; diagnostic drain deadline reached');
        end;
      end;
    except
      on E: Exception do
      begin
        Log(llWarning, 'Durable log transfer paused; originals retained: ' + E.Message);
        { A malformed diagnostic or local I/O failure must not kill the desktop. }
        Closing := (FArchiveDeadline <> 0) or FLogArchive.RemoteClosing;
        FinalizeDiagnosticLogs;
        if Closing then
          FSession.Disconnect('Diagnostic transfer unavailable');
      end;
    end;
  finally Batch.Free; end;
end;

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
  WasReady: Boolean;
begin
  if not Assigned(FQueue) then
    Exit;
  UiEvent := FQueue.Dequeue;
  while Assigned(UiEvent) do
  begin
    case UiEvent.EventKind of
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
          if Assigned(FFiles) and (UiEvent.SessionState <> ssReady) then
            FFiles.SetConnection(False, '', '');
          if UiEvent.SessionState <> ssReady then
          begin
            RestoreWallpaper;
            FVideoQualityProfile := vqpQuality; FVideoQualityPending := 0;
            FRemoteSessionForm.SetVideoQualitySelection(Ord(vqpQuality));
          end;
          PreviousState := FSessionState;
          WasReady := PreviousState = ssReady;
          { A session that has begun to close is the assisted machine's last
            chance to say anything: what it writes after this stays in its own
            file, because the stream that would have carried it is gone. }
          if WasReady and (UiEvent.SessionState = ssDisconnecting) then
            FlushPendingLogLines;
          if Assigned(FSession) and (FSessionRole = urReceiver) then
          begin
            AuthenticationFailureCount := FSession.AuthenticationFailureCount;
            if AuthenticationFailureCount >
              FLastAuthenticationFailureCount then
              RecordSecurityEvent(saeReceiverAuthenticationIncomplete);
            FLastAuthenticationFailureCount := AuthenticationFailureCount;
          end;
          { The new state is recorded before the session is torn down, not
            after. Tearing down first meant that anything going wrong in it
            left FSessionState at ssReady for good: the on-screen indicator
            stayed up, the window stayed in its remote-control state, and no
            new connection could be accepted, on an application that was
            otherwise running. The teardown is also kept inside the drain, so
            a failure reports itself and the rest of the event still runs. }
          FSessionState := UiEvent.SessionState;
          if WasReady and (UiEvent.SessionState <> ssReady) then
          begin
            RecordSecurityEvent(saeSessionClosed);
            FRemoteInputCapture := False;
            try
              StopVideoSession(False);
            except
              on E: Exception do
                Log(llError, 'Video session teardown failed: ' +
                  E.ClassName + ': ' + E.Message);
            end;
            FLocalCursorInitialized := False;
            FRemoteCursorAvailable := False;
            FRemoteVideoFeedbackAvailable := False;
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
          { Clearing the role on any idle event left the assistant with no
            role at all: connecting reports the abandoned listener as idle,
            that event is drained after the operator's request has moved the
            session on, and nothing then started when the session became
            ready - a connection that authenticated and did nothing. }
          CurrentSessionState := ssIdle;
          if Assigned(FSession) then
            CurrentSessionState := FSession.State;
          if SessionIdleIsFinal(UiEvent.SessionState, CurrentSessionState) then
          begin
            FSessionRole := urNone;
            FConsentExpiryTick := 0;
            SecureClearString(FAdmittedPassword);
            SecureClearBytes(FAdmissionSessionKey);
            ForgetNetworkCredential;
            LeaveOverlay;
            { Whichever end this is, and however the session ended. The
              assistant is also brought back when its viewer closes, which
              usually happens first; this catches the assisted machine, and
              the assistant when a session ends without the viewer ever having
              opened. }
            if Assigned(FCrashLogger) and FCrashLogger.SessionActive then
              RotateOneTimePassword(nil);
            ReturnToBeingReachable;
            { Export the received assisted snapshot, then return the local
              logger to the application file. The manifest states the exact
              verified offset; later assisted shutdown lines remain local. }
            FinalizeDiagnosticLogs;
            FCrashLogger.EndSession;
            FSessionLogsShared := False;
            SweepOldMergedLogs;
            FRestoreAfterCleanup := not FCloseAfterArchive;
            if FCloseAfterArchive then
              Application.QueueAsyncCall(@CloseAfterArchive, 0);
          end;
          if (UiEvent.SessionState = ssAwaitingPassword) and
            (PreviousState <> ssAwaitingPassword) then
            PromptForTemporaryPassword;
          FSessionShellStatus := SessionStateName(UiEvent.SessionState) +
            ' - ' + UiEvent.Detail;
          RestoreShellStatus;
          if (UiEvent.SessionState = ssReady) and
            (PreviousState <> ssReady) then
          begin
            FRestoreAfterCleanup := False;
            if FSessionRole = urReceiver then
              RecordSecurityEvent(saeReceiverSessionReady)
            else if FSessionRole = urAssistant then
              RecordSecurityEvent(saeAssistantSessionReady);
            FNextPingTick := GetTickCount64 +
              LETSASSIST_HEARTBEAT_INTERVAL_MS;
            FDeferredLogBatch := '';
            FSessionLogsShared := FSession.DiagnosticLogsNegotiated;
            if FSessionLogsShared and not Assigned(FLogArchive) then
            try
              FLogArchive := TLogArchive.Create(LetsAssistDataDirectory + 'LogArchive', FCrashLogger.FileName);
            except on E: Exception do Log(llWarning, 'Diagnostic archive unavailable: ' + E.Message); end;
            if FSessionLogsShared and Assigned(FLogArchive) and FCrashLogger.SessionActive and
              ((FSession.PeerCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) <> 0) then
            begin
              EnterCriticalSection(FPeerLogLock);
              try FArchiveInbox.Clear; finally LeaveCriticalSection(FPeerLogLock); end;
              FLogArchive.SelectSessionSource(FCrashLogger.FileName);
              FLogArchive.Start(FSessionRole = urReceiver, LOG_ARCHIVE_WINDOW,
                (FSession.PeerCapabilities and LETSASSIST_CAPABILITY_LOG_COMPRESSION) <> 0);
              Log(llInfo, 'Diagnostic transfer started: ' + FLogArchive.TransferStatistics);
              FArchiveDeadline := 0; FArchiveTick := 0;
            end;
            if FSessionRole = urAssistant then
            begin
              StartVideoReceive;
              { The viewer is shown at its final size when the first video frame
                supplies the remote aspect ratio. Keep Home available while waiting. }
              if Assigned(FRemoteSessionForm) then
                FRemoteSessionForm.ShowRemoteWindow;
              if Assigned(FSession) and FSession.CanRequestControl then
              begin
                Log(llInfo, 'Requesting remote control');
                try
                  FSession.RequestControl;
                except
                  on E: Exception do
                    Log(llError, 'Automatic control request failed: ' +
                      E.Message);
                end;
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
          if (UiEvent.SessionState = ssAwaitingConsent) and
            (FSessionRole = urReceiver) and Assigned(FSession) and
            FSession.CanGrantConsent then
          begin
            { Keep automatic approval after successful authentication. }
            FConsentExpiryTick := 0;
            Log(llInfo, 'Authenticated connection accepted automatically');
            try
              FSession.GrantConsent;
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
            (FSessionRole = urReceiver) and Assigned(FSession) and
            FSession.CanGrantControl then
          begin
            Log(llInfo,
              'Authenticated remote-control request accepted automatically');
            try
              FSession.GrantControl;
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
        begin
          try
            Clipboard.AsText := string(UiEvent.ClipboardText);
            MemoLog.Lines.Add(FormatDateTime('hh:nn:ss.zzz', Now) +
              Format(' [INFO] Remote clipboard text applied (%d UTF-8 bytes)',
              [Length(UiEvent.ClipboardText)]));
          except
            on E: Exception do
              MemoLog.Lines.Add(FormatDateTime('hh:nn:ss.zzz', Now) +
                ' [ERROR] Remote clipboard text could not be applied: ' +
                E.Message);
          end;
        end;
      uekRemoteCursor:
        begin
          FRemoteCursorState := UiEvent.CursorState;
          FRemoteCursorAvailable := True;
          if Assigned(FRemoteSessionForm) then
            FRemoteSessionForm.SetRemoteCursorState(FRemoteCursorState);
        end;
      uekVideoSenderActivity:
        if (FSessionState = ssReady) and (FSessionRole = urAssistant) and
          Assigned(FVideoRecoveryController) then
          FVideoRecoveryController.NoteSenderActivity(
            UiEvent.VideoSenderActivity, UiEvent.ReceivedTick);
      uekVideoReceiverFeedback:
        begin
          FRemoteVideoFeedback := UiEvent.VideoFeedback;
          FRemoteVideoFeedbackAvailable := True;
          FRemoteVideoFeedbackReceivedTick := UiEvent.ReceivedTick;
          { The receiver reports every second and the five-second telemetry
            block would discard the reports in between, so a receiver that is
            struggling for four seconds and recovers on the sample boundary
            would be invisible. Apply the pressure as each report arrives:
            otherwise the consecutive-sample counters behind the deeper pacing
            step count five-second periods instead of seconds. }
          if Assigned(FVideoChangeSink) then
          begin
            NoteReceiverCongestion(FRemoteVideoFeedback);
            if Assigned(FVideoBitrateController) then
              FVideoBitrateController.NoteStartupReceiverFeedback(
                GetTickCount64, UiEvent.ReceivedTick,
                FVideoLastReceiverCongestionLevel = vclClear);
            FVideoChangeSink.SetExternalCongestionLevel(
              MaximumCongestionLevel(FVideoLastReceiverCongestionLevel,
              FVideoLastSenderCongestionLevel));
          end;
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
  ComboMonitor.Enabled := not Assigned(FVideoCaptureWorker) and
    (FSessionState in [ssIdle, ssListening, ssFailed]);
  if Assigned(FRemoteSessionForm) then
  begin
    FRemoteSessionForm.SetControlState(CanRequestRemoteControl,
      ControlRequestPending, CanSendRemoteInput);
    if Available and (FSessionRole = urAssistant) and
      (FSessionState = ssReady) and Assigned(FVideoReceivePipeline) then
      FRemoteSessionForm.SetSessionState(
        'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
        True)
    else
      FRemoteSessionForm.SetSessionState('Remote screen unavailable', False);
  end;
end;

procedure TLetsAssistMainForm.SendVideoReceiverFeedbackSample(
  ANowTick: QWord);
var
  DecodeBacklogMilliseconds: QWord;
  Feedback: TVideoReceiverFeedback;
  LatestFrameStatistics: TLatestVideoFrameStatistics;
  RateSnapshot: TVideoRateSnapshot;
  RateStatistics: TVideoRateStatistics;
  RemoteStaleFrameCount: QWord;
begin
  if not (Assigned(FSession) and Assigned(FRemoteFrameBuffer) and
    FSession.CanSendVideoReceiverFeedback) then
    Exit;
  LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
  RateSnapshot := Default(TVideoRateSnapshot);
  RateSnapshot.TimestampMilliseconds := ANowTick;
  RateSnapshot.InputFrames := LatestFrameStatistics.FramesReceived;
  RateSnapshot.OutputFrames := LatestFrameStatistics.FramesDisplayed;
  if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
    RateSnapshot.OutputFrames :=
      FRemoteSessionForm.VideoPresenterFramesPresented;
  RateStatistics := Default(TVideoRateStatistics);
  if FVideoFeedbackRateSnapshotValid then
    CalculateVideoRateStatistics(FVideoFeedbackRateSnapshot, RateSnapshot,
      RateStatistics);
  FVideoFeedbackRateSnapshot := RateSnapshot;
  FVideoFeedbackRateSnapshotValid := True;
  Feedback := Default(TVideoReceiverFeedback);
  if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
    Feedback.DisplayQueueMilliseconds := ClampToWord(
      FRemoteSessionForm.VideoPresenterLastQueueAgeMilliseconds)
  else
    Feedback.DisplayQueueMilliseconds := ClampToWord(
      LatestFrameStatistics.LastDisplayQueueLatencyMilliseconds);
  { Decoding no longer holds the QUIC receive callback, so a decoder that
    cannot keep up backs up here instead of stalling the transport. Report the
    highest backlog since the previous sample rather than an instantaneous
    reading: the queue fills and drains within a couple of hundred
    milliseconds, so a spot check almost always reads zero and the sender
    never learns that it is outrunning this machine. }
  if Assigned(FVideoAsyncDecoder) then
  begin
    DecodeBacklogMilliseconds :=
      FVideoAsyncDecoder.ConsumeQueueAgeHighWaterMilliseconds;
    Feedback.DisplayQueueMilliseconds := ClampToWord(
      QWord(Feedback.DisplayQueueMilliseconds) + DecodeBacklogMilliseconds);
  end;
  Feedback.DecodedFramesPerSecondTenths := ClampToWord(
    RateStatistics.InputFramesPerSecondTenths);
  Feedback.DisplayedFramesPerSecondTenths := ClampToWord(
    RateStatistics.OutputFramesPerSecondTenths);
  if Assigned(FRemotePresenterSink) and Assigned(FRemoteSessionForm) then
    RemoteStaleFrameCount := FRemoteSessionForm.VideoPresenterFramesReplaced
  else
    RemoteStaleFrameCount := LatestFrameStatistics.FramesReplaced;
  if RemoteStaleFrameCount >= FVideoLastRemoteStaleFrames then
    Feedback.StaleFramesReplacedSinceLastReport := ClampToWord(
      RemoteStaleFrameCount - FVideoLastRemoteStaleFrames);
  FVideoLastRemoteStaleFrames := RemoteStaleFrameCount;
  { Frames the decoder had to throw away count as lost here too. The decode
    queue is capped, so its age saturates long before it reaches the severe
    threshold and cannot express how far the sender is outrunning this
    machine; the discard count is the only signal that can. }
  if Assigned(FVideoAsyncDecoder) then
    Feedback.StaleFramesReplacedSinceLastReport := ClampToWord(
      QWord(Feedback.StaleFramesReplacedSinceLastReport) +
      FVideoAsyncDecoder.ConsumeLostPacketCount);
  Feedback.CpuPercentTenths := FVideoLastCpuPercentTenths;
  if FRemotePresenterFeedbackDeferralPending then
  begin
    FRemotePresenterFeedbackDeferralPending := False;
    Log(llInfo, 'Video receiver feedback deferred for one sample after ' +
      'the presentation target was recreated');
    Exit;
  end;
  try
    FSession.SendVideoReceiverFeedback(Feedback);
  except
    on E: Exception do
      Log(llWarning, 'Video receiver feedback was not sent: ' + E.Message);
  end;
end;

procedure TLetsAssistMainForm.TimerUiTimer(Sender: TObject);
var
  AdaptationStatistics: TVideoBitrateAdaptationStatistics;
  AsyncDecoderStatistics: TAsyncVideoDecoderStatistics;
  BackpressureStatistics: TVideoBackpressureStatistics;
  CaptureStatistics: TCaptureWorkerStatistics;
  ChangeStatistics: TVideoChangeStatistics;
  EncodingStatistics: TVideoEncodingStatistics;
  CurrentDecoderName: string;
  CurrentEncoderName: string;
  DisplayedFrameCount: QWord;
  AllowBitrateRecovery: Boolean;
  AllowStaticRecovery: Boolean;
  BitrateNetworkCongestionLevel: TVideoCongestionLevel;
  LatestFrameStatistics: TLatestVideoFrameStatistics;
  LatestEncoderStatistics: TLatestFrameVideoEncoderStatistics;
  NewTargetBitrate: Cardinal;
  ControlStatistics: TControlTransportStatistics;
  ControlBusyAge: QWord;
  NewMaximumHeight: Cardinal;
  NewMaximumWidth: Cardinal;
  NowTick: QWord;
  OutputPixels: QWord;
  InputPixels: QWord;
  ScalingTenths: QWord;
  ProcessorTenthsPerMegapixel: QWord;
  PacingState: string;
  ProcessResourceSnapshot: TProcessResourceSnapshot;
  ProcessResourceStatistics: TProcessResourceStatistics;
  RateSnapshot: TVideoRateSnapshot;
  RateStatistics: TVideoRateStatistics;
  RecoveryFrameQueued: Boolean;
  SenderActivity: TVideoSenderActivity;
  RecoveryStatistics: TVideoRecoveryStatistics;
  ReceiverCongestionLevel: TVideoCongestionLevel;
  SenderCongestionLevel: TVideoCongestionLevel;
  BitrateSenderCongestionLevel: TVideoCongestionLevel;
  AdaptationCongestionLevel: TVideoCongestionLevel;
  BackpressureDroppedSinceLastSample: QWord;
  EncoderFramesReplacedSinceLastSample: QWord;
  FlowCompletedBytes: QWord;
  FlowSubmittedBytes: QWord;
  FlowRateSnapshot: TVideoRateSnapshot;
  FlowRateStatistics: TVideoRateStatistics;
  ResolutionStatistics: TVideoResolutionAdaptationStatistics;
  TransportStatistics: TVideoTransportSendStatistics;
  VideoStatistics: TCaptureWorkerStatistics;
  RateStatisticsValid: Boolean;
  UiTimerGap: QWord;
begin
  if Assigned(FRetiringThreads) and (FRetiringThreads.Pending = 0) and (FileJobsPending = 0) then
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
  if Assigned(FFiles) and Assigned(FSession) then
  begin
    FFiles.SetConnection(FSession.FilesNegotiated, FSession.PeerName, FLocalName, FSessionRole=urReceiver);
    FRemoteSessionForm.ButtonFiles.Enabled := FSession.FilesNegotiated;
  end;
  if Assigned(FSession) and Assigned(FRemoteSessionForm) then
  begin
    if (FVideoQualityPending <> 0) and (GetTickCount64 - FVideoQualityPending > 10000) then
    begin FVideoQualityPending := 0; Log(llWarning, 'Video quality command confirmation timed out'); end;
    FRemoteSessionForm.VideoQualityMenu.Enabled := FSession.VideoQualityNegotiated and
      (FSessionRole = urAssistant) and (FVideoQualityPending = 0);
    if (FWallpaperPending <> 0) and (GetTickCount64 - FWallpaperPending > 10000) then
    begin FWallpaperPending := 0; Log(llWarning, 'Wallpaper command confirmation timed out'); end;
    FRemoteSessionForm.HideWallpaperItem.Enabled := FSession.WallpaperNegotiated and
      FSession.CanSendRemoteInput and (FWallpaperPending = 0);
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
        DisplayedFrameCount, NegotiatedVideoCodecName(FSession.NegotiatedVideoCodec),
        QualityMonitorNetBird,FSessionRendezvous,QualityMonitorProxy);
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
      FRemotePresenterFeedbackDeferralPending := True;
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
  DrainRendezvousPresence;
  MaintainOverlay;
  TickLogArchive;
  if (FDialDeadlineTick > 0) and (NowTick >= FDialDeadlineTick) then
    GiveUpOnUnansweredDial;
  if (FShellStatusHoldTick > 0) and (NowTick >= FShellStatusHoldTick) then
    RestoreShellStatus;
  if (FSessionState = ssReady) and (FSessionRole = urReceiver) then
    SendLocalCursorState;
  if (FPasswordClipboardClearTick > 0) and
    (NowTick >= FPasswordClipboardClearTick) then
    ClearCopiedPassword(True);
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
      (VideoStatistics.FramesCaptured = 0) and (FVideoStartTick > 0) and
      (GetTickCount64 >= FVideoStartTick + 10000) then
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
    Assigned(FVideoRecoveryController) and Assigned(FRemoteFrameBuffer) then
  begin
    LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
    if FVideoRecoveryController.Observe(NowTick,
      LatestFrameStatistics.FramesReceived,
      LatestFrameStatistics.LastFrameTimestampMilliseconds) then
    begin
      try
        FSession.RequestVideoKeyFrame;
        Log(llWarning, Format('Automatic video recovery requested after %d '
          + 'seconds without decoded progress or verified sender idle',
          [VIDEO_RECOVERY_STALL_TIMEOUT_MS div 1000]));
      except
        on E: Exception do
          Log(llError, 'Automatic video recovery request failed: ' + E.Message);
      end;
    end;
  end;
  { The asynchronous decoder drops its backlog instead of letting the decode
    queue grow. That breaks the H.264 reference chain, so a fresh key frame is
    requested once per overflow episode. }
  if (FSessionState = ssReady) and (FSessionRole = urAssistant) and
    Assigned(FSession) and Assigned(FVideoAsyncDecoder) then
  begin
    AsyncDecoderStatistics := FVideoAsyncDecoder.Statistics;
    if AsyncDecoderStatistics.KeyFrameRequests >
      FVideoAsyncDecoderKeyFrameRequests then
    begin
      FVideoAsyncDecoderKeyFrameRequests :=
        AsyncDecoderStatistics.KeyFrameRequests;
      try
        FSession.RequestVideoKeyFrame;
        Log(llWarning, Format('Assistant decoder recovery: overflow/backend discards %d/%d; '
          + 'key frame requested (queue age max %d ms, '
          + 'decode call max %d ms)',
          [AsyncDecoderStatistics.PacketsDroppedOnOverflow,
          AsyncDecoderStatistics.PacketsDroppedOnBackendRecovery,
          AsyncDecoderStatistics.MaximumQueueAgeMilliseconds,
          AsyncDecoderStatistics.MaximumDecodeCallMilliseconds]));
      except
        on E: Exception do
          Log(llError, 'Decoder recovery key-frame request failed: ' +
            E.Message);
      end;
    end;
  end;
  if (FSessionState = ssReady) and (FSessionRole = urAssistant) and
    (FNextVideoFeedbackTick > 0) and (NowTick >= FNextVideoFeedbackTick) then
  begin
    SendVideoReceiverFeedbackSample(NowTick);
    FNextVideoFeedbackTick := NowTick + VIDEO_FEEDBACK_INTERVAL_MS;
  end;
  if (FSessionState = ssReady) and (FSessionRole = urReceiver) and
    (FNextVideoFlowTelemetryTick > 0) and
    (NowTick >= FNextVideoFlowTelemetryTick) and
    Assigned(FSession) and Assigned(FVideoEncodingPipeline) and
    Assigned(FVideoLatestFrameEncoder) and Assigned(FVideoChangeSink) then
  begin
    EncodingStatistics := FVideoEncodingPipeline.Statistics;
    LatestEncoderStatistics := FVideoLatestFrameEncoder.Statistics;
    ChangeStatistics := FVideoChangeSink.Statistics;
    if Assigned(FVideoBackpressureSink) then
      BackpressureStatistics := FVideoBackpressureSink.Statistics
    else
      BackpressureStatistics := Default(TVideoBackpressureStatistics);
    TransportStatistics := FSession.VideoTransportSendStatistics;
    FlowRateSnapshot := Default(TVideoRateSnapshot);
    FlowRateSnapshot.TimestampMilliseconds := NowTick;
    FlowRateSnapshot.InputFrames := VideoStatistics.FramesCaptured;
    FlowRateSnapshot.OutputFrames :=
      LatestEncoderStatistics.CumulativeFramesEncoded;
    FlowRateSnapshot.PayloadBytes := EncodingStatistics.BytesProduced;
    FlowSubmittedBytes := 0;
    FlowCompletedBytes := 0;
    if FVideoFlowTransportSnapshotValid and
      (TransportStatistics.SubmittedBytes >=
      FVideoFlowTransportSnapshot.SubmittedBytes) and
      (TransportStatistics.CompletedBytes >=
      FVideoFlowTransportSnapshot.CompletedBytes) then
    begin
      FlowSubmittedBytes := TransportStatistics.SubmittedBytes -
        FVideoFlowTransportSnapshot.SubmittedBytes;
      FlowCompletedBytes := TransportStatistics.CompletedBytes -
        FVideoFlowTransportSnapshot.CompletedBytes;
    end;
    if FVideoFlowRateSnapshotValid and CalculateVideoRateStatistics(
      FVideoFlowRateSnapshot, FlowRateSnapshot, FlowRateStatistics) then
      Log(llInfo, Format('Video flow 1s: capture/encoded %d.%d/%d.%d FPS, ' +
        'transport submitted/completed %d/%d KiB, canceled %d, pending %d bytes ' +
        '(%d sends, ideal %d, peak %d), completion window %d kbit/s, queue estimate %s ' +
        '(max %d ms), budget clear/elevated/severe/drop %d/%d/%d/%d bytes, ' +
        'pacing %d -> %d ms, estimate window %d bytes/%d ms, no progress %d ms',
        [FlowRateStatistics.InputFramesPerSecondTenths div 10,
        FlowRateStatistics.InputFramesPerSecondTenths mod 10,
        FlowRateStatistics.OutputFramesPerSecondTenths div 10,
        FlowRateStatistics.OutputFramesPerSecondTenths mod 10,
        FlowSubmittedBytes div 1024, FlowCompletedBytes div 1024,
        TransportStatistics.CanceledSends,
        TransportStatistics.PendingBytes,
        TransportStatistics.PendingSends,
        TransportStatistics.IdealSendBufferBytes,
        TransportStatistics.MaximumPendingBytes,
        ChangeStatistics.QueueEstimate.CompletionBytesPerSecond * 8 div 1000,
        TransportQueueEstimateText(ChangeStatistics.QueueEstimate),
        ChangeStatistics.MaximumEstimatedTransportQueueDelayMilliseconds,
        ChangeStatistics.QueueBudget.ClearBytes,
        ChangeStatistics.QueueBudget.ElevatedBytes,
        ChangeStatistics.QueueBudget.SevereBytes,
        BackpressureStatistics.PendingBytesBudget,
        ChangeStatistics.RecommendedFrameIntervalMilliseconds,
        ChangeStatistics.TargetFrameIntervalMilliseconds,
        ChangeStatistics.QueueEstimate.WindowBytes,
        ChangeStatistics.QueueEstimate.WindowMilliseconds,
        ChangeStatistics.QueueEstimate.NoProgressMilliseconds]));
    FVideoFlowRateSnapshot := FlowRateSnapshot;
    FVideoFlowRateSnapshotValid := True;
    FVideoFlowTransportSnapshot := TransportStatistics;
    FVideoFlowTransportSnapshotValid := True;
    Log(llInfo, Format('Video startup admission: active %s, budget %d bytes, '
      + 'additional frame drops %d',
      [BoolToStr(BackpressureStatistics.StartupAdmissionActive, True),
      BackpressureStatistics.StartupAdmissionBudget,
      BackpressureStatistics.StartupAdmissionDrops]));
    { React while the paired transport evidence is still fresh. Ordinary
      adaptation/recovery keeps its five-second cadence below. }
    if Assigned(FVideoBitrateController) and
      (EncodingStatistics.FramesSubmitted > 0) then
    begin
      AdaptationStatistics := FVideoBitrateController.Statistics;
      if FVideoBitrateController.ObserveStartupFlow(TransportStatistics,
        VideoStatistics.FramesCaptured, LatestEncoderStatistics.CumulativeFramesEncoded,
        ChangeStatistics.IdlePacingActive,
        FVideoBitrateController.StartupReceiverReady(NowTick) and
        (FVideoLastSenderCongestionLevel = vclClear) and
        not ChangeStatistics.ReceiverStarvedPacingActive and
        ((ChangeStatistics.QueueEstimate.Kind <> tqeMeasured) or
        (ChangeStatistics.QueueEstimate.DelayMilliseconds <= 150)),
        (TransportStatistics.PendingBytes > 0) and
        (ChangeStatistics.QueueEstimate.Kind = tqeNoProgress),
        NowTick, FVideoStartTick, NewTargetBitrate) then
      begin
        FVideoEncodingPipeline.RequestTargetBitrate(NewTargetBitrate);
        FVideoChangeSink.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
        if Assigned(FVideoBackpressureSink) then
          FVideoBackpressureSink.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
        Log(llInfo, Format('Progressive video startup: %d -> %d bit/s, '
          + 'elapsed %d ms; queue budgets updated',
          [AdaptationStatistics.CurrentBitrateBitsPerSecond, NewTargetBitrate,
          NowTick - FVideoStartTick]));
      end;
      AdaptationStatistics := FVideoBitrateController.Statistics;
      Log(llInfo, Format('Video startup exploration: active %s, completion %d bit/s, '
        + 'healthy/bad windows %d/%d, increases/rollbacks %d/%d, '
        + 'receiver ready %s, distinct/healthy reports %d/%d',
        [BoolToStr(not AdaptationStatistics.ProgressiveStartup.Finished, True),
        AdaptationStatistics.ProgressiveStartup.CompletionBitsPerSecond,
        AdaptationStatistics.ProgressiveStartup.HealthyWindows,
        AdaptationStatistics.ProgressiveStartup.BadWindows,
        AdaptationStatistics.ProgressiveStartup.Increases,
        AdaptationStatistics.ProgressiveStartup.Rollbacks,
        BoolToStr(FVideoBitrateController.StartupReceiverReady(NowTick), True),
        AdaptationStatistics.ProgressiveStartup.ReceiverReports,
        AdaptationStatistics.ProgressiveStartup.ReceiverHealthyReports]));
    end;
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
      EncodingStatistics := FVideoEncodingPipeline.Statistics;
      LatestEncoderStatistics := FVideoLatestFrameEncoder.Statistics;
      BackpressureStatistics := FVideoBackpressureSink.Statistics;
      ChangeStatistics := FVideoChangeSink.Statistics;
      SenderActivity := Default(TVideoSenderActivity);
      if Assigned(FVideoCaptureWorker) then
      begin
        CaptureStatistics := FVideoCaptureWorker.Statistics;
        Log(llInfo, CaptureActivityStatisticsText(CaptureStatistics.Activity,
          FLastCaptureActivity, 'interval'));
        FLastCaptureActivity := CaptureStatistics.Activity;
        SenderActivity := BuildVideoSenderActivity(NowTick,
          FVideoCaptureWorker.Statistics, ChangeStatistics, EncodingStatistics,
          FSession.PendingVideoBytes);
        Log(llInfo, Format('Video sender activity: idle %s, last frame timestamp %d, '
          + 'negotiated %s', [BoolToStr(SenderActivity.Idle, True),
          SenderActivity.LastFrameTimestampMilliseconds,
          BoolToStr(FSession.CanSendVideoSenderActivity, True)]));
      end;
      if BackpressureStatistics.FramesDropped >=
        FVideoLastBackpressureDropped then
        BackpressureDroppedSinceLastSample :=
          BackpressureStatistics.FramesDropped -
          FVideoLastBackpressureDropped
      else
        BackpressureDroppedSinceLastSample := 0;
      FVideoLastBackpressureDropped := BackpressureStatistics.FramesDropped;
      if LatestEncoderStatistics.CumulativeFramesReplaced >=
        FVideoLastEncoderFramesReplaced then
        EncoderFramesReplacedSinceLastSample :=
          LatestEncoderStatistics.CumulativeFramesReplaced -
          FVideoLastEncoderFramesReplaced
      else
        EncoderFramesReplacedSinceLastSample := 0;
      FVideoLastEncoderFramesReplaced :=
        LatestEncoderStatistics.CumulativeFramesReplaced;
      ReceiverCongestionLevel := vclClear;
      if FRemoteVideoFeedbackAvailable then
        ReceiverCongestionLevel := ReceiverFeedbackCongestionLevel(
          FRemoteVideoFeedback);
      FVideoLastReceiverCongestionLevel := ReceiverCongestionLevel;
      SenderCongestionLevel := LocalSenderCongestionLevel(
        LatestEncoderStatistics, FVideoLastPressureFramesEncoded, NowTick,
        EncoderFramesReplacedSinceLastSample,
        ProcessResourceStatistics.CpuPercentTenths);
      BitrateSenderCongestionLevel := ObserveSenderBitratePressure(
        FVideoBitratePressureState, LatestEncoderStatistics,
        FVideoLastPressureFramesEncoded, NowTick, EncoderFramesReplacedSinceLastSample,
        ProcessResourceStatistics.CpuPercentTenths);
      Log(llInfo, Format('Video sender pressure: pacing %s, bitrate %s, reason %s, '
        + 'cost samples %d, encoder generation %d',
        [VideoCongestionLevelName(SenderCongestionLevel),
        VideoCongestionLevelName(BitrateSenderCongestionLevel),
        SenderBitratePressureReasonText(FVideoBitratePressureState.Reason),
        FVideoBitratePressureState.ConsecutiveSamples, LatestEncoderStatistics.Generation]));
      Log(llInfo, Format('Video encoder activity: completed calls %d, completion tick %d, '
        + 'fresh pressure sample %s, call in progress %s, output pump calls %d, '
        + 'submitted/packet timestamp %d/%d',
        [LatestEncoderStatistics.CumulativeFramesEncoded,
        LatestEncoderStatistics.LastEncoderCompletionTick,
        BoolToStr(EncoderPressureSampleFresh(LatestEncoderStatistics,
          FVideoLastPressureFramesEncoded, NowTick), True),
        BoolToStr(LatestEncoderStatistics.EncoderCallInProgress, True),
        LatestEncoderStatistics.OutputPumpCalls,
        EncodingStatistics.LastFrameTimestampMilliseconds,
        EncodingStatistics.LastPacketTimestampMilliseconds]));
      FVideoLastPressureFramesEncoded := LatestEncoderStatistics.CumulativeFramesEncoded;
      { Sender pressure is a local measurement tied to this sample, so it is
        carried forward for the faster receiver-report path to combine with. }
      FVideoLastSenderCongestionLevel := SenderCongestionLevel;
      { Feed the bitrate controller with transport and sender pressure. The
        receiver queue remains a pacing signal: it must not trigger a
        synchronous encoder reconfiguration while the sender is already
        draining a frame backlog. }
      { Raw queue watermarks and discarded inputs control fast pacing. Only
        fresh, sustained completion/queue evidence reduces the network target. }
      BitrateNetworkCongestionLevel := vclClear;
      if TransportPressureConfirmed(ChangeStatistics.TransportPressure, NowTick) then
        BitrateNetworkCongestionLevel := vclSevere;
      Log(llInfo, Format('Video transport pressure: bitrate %s, reason %s, '
        + 'window completion %d bit/s, queue residence %d ms, pending %d permille, '
        + 'bad windows %d, no progress %d ms',
        [VideoCongestionLevelName(BitrateNetworkCongestionLevel),
        TransportPressureReasonText(ChangeStatistics.TransportPressure.Reason),
        ChangeStatistics.TransportPressure.CompletionBitsPerSecond,
        ChangeStatistics.TransportPressure.QueueResidenceMilliseconds,
        ChangeStatistics.TransportPressure.PendingPermille,
        ChangeStatistics.TransportPressure.BadWindows,
        ChangeStatistics.TransportPressure.NoProgressMilliseconds]));
      AdaptationCongestionLevel := VideoBitrateCongestionLevel(
        BitrateNetworkCongestionLevel, BitrateSenderCongestionLevel);
      FVideoChangeSink.SetExternalCongestionLevel(MaximumCongestionLevel(
        ReceiverCongestionLevel, SenderCongestionLevel));
      ChangeStatistics := FVideoChangeSink.Statistics;
      if ChangeStatistics.IdlePacingActive then
        PacingState := 'idle'
      else
        PacingState := 'active';
      { Calculate the current sender rate before applying a new adaptive
        target. The previous implementation decided recovery first and only
        then sampled the rate, allowing an encoder that had just slowed down
        to increase its bitrate again. }
      RateSnapshot := Default(TVideoRateSnapshot);
      RateSnapshot.TimestampMilliseconds := NowTick;
      RateSnapshot.InputFrames := VideoStatistics.FramesCaptured;
      RateSnapshot.OutputFrames :=
        LatestEncoderStatistics.CumulativeFramesEncoded;
      RateSnapshot.PayloadBytes := EncodingStatistics.BytesProduced;
      RateStatisticsValid := FVideoRateSnapshotValid and
        CalculateVideoRateStatistics(FVideoRateSnapshot, RateSnapshot,
        RateStatistics);
      if RateStatisticsValid and
        (RateStatistics.InputFramesPerSecondTenths > 0) and
        (RateStatistics.OutputFramesPerSecondTenths * 100 >=
        RateStatistics.InputFramesPerSecondTenths * 85) and
        (BackpressureDroppedSinceLastSample = 0) and
        (EncoderFramesReplacedSinceLastSample = 0) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ReceiverCongestionLevel = vclClear) and
        (SenderCongestionLevel = vclClear) then
      begin
        if FVideoHealthySamples < 6 then
          Inc(FVideoHealthySamples);
      end
      else
        FVideoHealthySamples := 0;
      AllowStaticRecovery := ObserveStaticVideoRecovery(FVideoStaticRecoveryState,
        NowTick, LatestEncoderStatistics.CumulativeFramesEncoded,
        ChangeStatistics.LastChangedTick, SenderActivity.Idle,
        (SenderCongestionLevel = vclClear) and (ReceiverCongestionLevel = vclClear) and
        (ChangeStatistics.CongestionLevel = vclClear) and
        (ChangeStatistics.ExternalCongestionLevel = vclClear) and
        (BackpressureDroppedSinceLastSample = 0) and
        (EncoderFramesReplacedSinceLastSample = 0) and
        (FSession.PendingVideoBytes = 0) and FRemoteVideoFeedbackAvailable and
        (FRemoteVideoFeedbackReceivedTick > 0) and
        (NowTick >= FRemoteVideoFeedbackReceivedTick) and
        (NowTick-FRemoteVideoFeedbackReceivedTick <= 3000));
      { A rate interval may still contain motion although the final image is
        already delivered and idle. Do not inherit that active recovery streak. }
      AllowBitrateRecovery := ((FVideoHealthySamples >= 1) and not SenderActivity.Idle)
        or AllowStaticRecovery;
      Log(llInfo, Format('Video static refinement: armed %s, idle samples %d, '
        + 'eligible %s, refresh frames %d, remaining %d',
        [BoolToStr(FVideoStaticRecoveryState.Armed, True),
        FVideoStaticRecoveryState.IdleSamples, BoolToStr(AllowStaticRecovery, True),
        ChangeStatistics.QualityRefreshFrames, ChangeStatistics.QualityRefreshRemaining]));
      Log(llInfo, FramePreparationStatisticsText(EncodingStatistics.Preparation));
      Log(llInfo, Format('Video latency: capture-to-output %d ms (max %d), ' +
        'capture call %d ms (max %d, backend %s, %d changes), ' +
        'encoder call %d ms (max %d), encoder queue age %d ms (max %d), ' +
        'QUIC pending %d bytes, transport completion window %d kbit/s, ' +
        'estimated queue %s (max %d ms), target %d bit/s (%d changes), ' +
        'resolution %dx%d (%d changes), capture pacing %d ms (%s), ' +
        'network/external pacing %s/%s, duplicate/backpressure/stale-encoder drops %d/%d/%d, ' +
        'key frames dynamic/rebuild %d/%d, ' +
        'bitrate dynamic/rebuild %d/%d, receiver-starved pacing %s',
        [EncodingStatistics.LastEncodeLatencyMilliseconds,
        EncodingStatistics.MaximumEncodeLatencyMilliseconds,
        VideoStatistics.LastCaptureCallMilliseconds,
        VideoStatistics.MaximumCaptureCallMilliseconds,
        VideoStatistics.BackendName,
        VideoStatistics.BackendChanges,
        LatestEncoderStatistics.LastEncoderCallMilliseconds,
        LatestEncoderStatistics.MaximumEncoderCallMilliseconds,
        LatestEncoderStatistics.LastQueueAgeMilliseconds,
        LatestEncoderStatistics.MaximumQueueAgeMilliseconds,
        FSession.PendingVideoBytes,
        ChangeStatistics.QueueEstimate.CompletionBytesPerSecond * 8 div 1000,
        TransportQueueEstimateText(ChangeStatistics.QueueEstimate),
        ChangeStatistics.MaximumEstimatedTransportQueueDelayMilliseconds,
        EncodingStatistics.TargetBitrateBitsPerSecond,
        EncodingStatistics.BitrateReconfigurations,
        EncodingStatistics.ConfiguredWidth,
        EncodingStatistics.ConfiguredHeight,
        EncodingStatistics.ResolutionReconfigurations,
        VideoStatistics.CurrentFrameIntervalMilliseconds,
        PacingState,
        VideoCongestionLevelName(ChangeStatistics.CongestionLevel),
        VideoCongestionLevelName(ChangeStatistics.ExternalCongestionLevel),
        ChangeStatistics.DuplicateFramesDropped,
        BackpressureStatistics.FramesDropped,
        LatestEncoderStatistics.FramesReplaced,
        EncodingStatistics.DynamicKeyFrames,
        EncodingStatistics.KeyFrameReconfigurations,
        EncodingStatistics.DynamicBitrateChanges,
        EncodingStatistics.BitrateReconfigurations,
        BoolToStr(ChangeStatistics.ReceiverStarvedPacingActive, True)]));
      LogVideoMeasurements(EncodingStatistics, BackpressureStatistics);
      if Assigned(FVideoBitrateController) then
      begin
        AdaptationStatistics := FVideoBitrateController.Statistics;
        { Consult startup eligibility here too: the five-second deadline can
          precede the next flow tick while paired evidence is available. }
        Log(llInfo, Format('Video initial bitrate convergence: '
          + 'paired completion %d bit/s, qualifying windows %d, fast reductions %d',
          [ChangeStatistics.TransportPressure.ConvergenceCompletionBitsPerSecond,
          ChangeStatistics.TransportPressure.ConvergenceWindows,
          AdaptationStatistics.InitialConvergenceReductions]));
        if FVideoBitrateController.ObserveSessionAt(
          AdaptationCongestionLevel, BackpressureDroppedSinceLastSample,
          AllowBitrateRecovery, NowTick, FVideoStartTick,
          ChangeStatistics.TransportPressure, SenderActivity.Idle and AllowStaticRecovery,
          NewTargetBitrate) then
        begin
          FVideoEncodingPipeline.RequestTargetBitrate(NewTargetBitrate);
          if FVideoBitrateController.Statistics.InitialConvergenceReductions >
            AdaptationStatistics.InitialConvergenceReductions then
            Log(llInfo, Format('Adaptive video startup: %d -> %d bit/s, '
              + 'elapsed %d ms, paired completion %d bit/s, qualifying windows %d; '
              + 'priority over ordinary reduction',
              [AdaptationStatistics.CurrentBitrateBitsPerSecond, NewTargetBitrate,
              NowTick - FVideoStartTick,
              ChangeStatistics.TransportPressure.ConvergenceCompletionBitsPerSecond,
              ChangeStatistics.TransportPressure.ConvergenceWindows]));
          if NewTargetBitrate > AdaptationStatistics.CurrentBitrateBitsPerSecond then
          begin
            ConsumeStaticVideoRecovery(FVideoStaticRecoveryState);
            if SenderActivity.Idle then
            begin
              FVideoChangeSink.RequestQualityRefresh;
              Log(llInfo, 'Static video quality recovery: one higher bitrate step, '
                + 'at most three refresh frames within five seconds');
            end;
          end;
          { The queue watermarks are a latency budget, so they follow the new
            drain rate. Leaving them at the previous byte sizes would let the
            standing queue grow in time exactly when the bitrate drops. }
          FVideoChangeSink.SetTargetBitrateBitsPerSecond(NewTargetBitrate);
          if Assigned(FVideoBackpressureSink) then
            FVideoBackpressureSink.SetTargetBitrateBitsPerSecond(
              NewTargetBitrate);
          Log(llInfo, Format('Video bitrate adapted: %d -> %d bit/s ' +
            '(network %s, receiver %s, sender %s, bitrate sender %s, bitrate network %s)',
            [AdaptationStatistics.CurrentBitrateBitsPerSecond,
            NewTargetBitrate,
            VideoCongestionLevelName(ChangeStatistics.CongestionLevel),
            VideoCongestionLevelName(ReceiverCongestionLevel),
            VideoCongestionLevelName(SenderCongestionLevel),
            VideoCongestionLevelName(BitrateSenderCongestionLevel),
            VideoCongestionLevelName(BitrateNetworkCongestionLevel)]));
          if Assigned(FVideoResolutionController) then
          begin
            ResolutionStatistics := FVideoResolutionController.Statistics;
            if FVideoResolutionController.Observe(NewTargetBitrate,
              ShouldReduceVideoResolution(ChangeStatistics.CongestionLevel,
              ReceiverCongestionLevel),
              NewMaximumWidth, NewMaximumHeight) then
            begin
              FVideoEncodingPipeline.RequestMaximumDimensions(
                NewMaximumWidth, NewMaximumHeight);
              Log(llInfo, Format('Video resolution limit adapted: %dx%d -> '
                + '%dx%d (%s)',
                [ResolutionStatistics.CurrentMaximumWidth,
                ResolutionStatistics.CurrentMaximumHeight,
                NewMaximumWidth, NewMaximumHeight,
                VideoResolutionAdaptationLevelName(
                FVideoResolutionController.Statistics.CurrentLevel)]));
            end;
          end;
        end;
      end;
      if Assigned(FVideoBitrateController) then
      begin
        if FVideoBitrateController.Statistics.SameRateRefinements >
          AdaptationStatistics.SameRateRefinements then
        begin
          ConsumeStaticVideoRecovery(FVideoStaticRecoveryState);
          FVideoChangeSink.RequestQualityRefresh;
          Log(llInfo, 'Static video quality recovery: same bitrate, '
            + 'at most three refresh frames; previous idle boost was followed by pressure');
        end;
        AdaptationStatistics := FVideoBitrateController.Statistics;
        Log(llInfo, Format('Video motion quality memory: static ceiling %d bit/s, '
          + 'pending boost base %d bit/s, rollbacks %d, same-rate refinements %d',
          [AdaptationStatistics.StaticBitrateCeiling, AdaptationStatistics.StaticBoostBase,
          AdaptationStatistics.StaticRollbacks, AdaptationStatistics.SameRateRefinements]));
      end;
      if RateStatisticsValid then
        Log(llInfo, Format('Video rate: capture %d.%d FPS, encoded ' +
          '%d.%d FPS, %s payload %d kbit/s, capture session %s',
          [RateStatistics.InputFramesPerSecondTenths div 10,
          RateStatistics.InputFramesPerSecondTenths mod 10,
          RateStatistics.OutputFramesPerSecondTenths div 10,
          RateStatistics.OutputFramesPerSecondTenths mod 10,
          NegotiatedVideoCodecName(FSession.NegotiatedVideoCodec),
          RateStatistics.PayloadBitrateBitsPerSecond div 1000,
          WindowsDisplaySessionKindName]));
      FVideoRateSnapshot := RateSnapshot;
      FVideoRateSnapshotValid := True;
    end
    else if (FSessionRole = urAssistant) and
      Assigned(FRemoteFrameBuffer) then
    begin
      LatestFrameStatistics := FRemoteFrameBuffer.Statistics;
      DisplayedFrameCount := LatestFrameStatistics.FramesDisplayed;
      if Assigned(FVideoRecoveryController) then
      begin
        RecoveryStatistics := FVideoRecoveryController.Statistics;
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
      RateStatisticsValid := FVideoRateSnapshotValid and
        CalculateVideoRateStatistics(
        FVideoRateSnapshot, RateSnapshot, RateStatistics);
      if RateStatisticsValid then
        Log(llInfo, Format('Video rate: decoded %d.%d FPS, displayed ' +
          '%d.%d FPS, presentation session %s',
          [RateStatistics.InputFramesPerSecondTenths div 10,
          RateStatistics.InputFramesPerSecondTenths mod 10,
          RateStatistics.OutputFramesPerSecondTenths div 10,
          RateStatistics.OutputFramesPerSecondTenths mod 10,
          WindowsDisplaySessionKindName]));
      FVideoRateSnapshot := RateSnapshot;
      FVideoRateSnapshotValid := True;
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

procedure TLetsAssistMainForm.UpdateSessionIndicator;
begin
  if not Assigned(FSessionIndicator) then
    Exit;
  { Asked of the session rather than of the cached state. This window is the
    assisted person's only sign that someone is watching, so it must never be
    able to outlive the session because a copy of the state got stuck. }
  if Assigned(FSession) and (FSessionRole = urReceiver) and
    (FSession.State = ssReady) then
    FSessionIndicator.Show(FSession.CanReceiveRemoteInput)
  else
    FSessionIndicator.Hide;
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
procedure TLetsAssistMainForm.DiagnosticSharingLabelClicked(Sender: TObject);
begin
  if SendDiagnosticLogsCheck.Enabled then
    SendDiagnosticLogsCheck.Checked := not SendDiagnosticLogsCheck.Checked;
end;

procedure TLetsAssistMainForm.DiagnosticSharingChanged(Sender: TObject);
begin
  try
    SaveDiagnosticSharing(LetsAssistDataDirectory + 'diagnostics-v1.txt',
      SendDiagnosticLogsCheck.Checked);
    if Assigned(FSession) then
      FSession.DiagnosticLogSharingEnabled := SendDiagnosticLogsCheck.Checked;
  except
    on E: Exception do
    begin
      SendDiagnosticLogsCheck.OnChange := nil;
      SendDiagnosticLogsCheck.Checked := not SendDiagnosticLogsCheck.Checked;
      SendDiagnosticLogsCheck.OnChange := @DiagnosticSharingChanged;
      MessageDlg('Unable to save diagnostic preferences: ' + E.Message,
        mtError, [mbOK], 0);
    end;
  end;
end;

function TLetsAssistMainForm.CanRestartElevated: Boolean;
begin
  Result := (FileJobsPending = 0) and FElevationKnown and not FElevated and not FElevationBusy and
    not FBackgroundClosing and not FRestoreAfterCleanup and not FProxyApplyPending and
    not FProxyApplyFailed and
    (FSessionState in [ssIdle, ssListening, ssFailed]) and
    (FDialDeadlineTick = 0) and (FArchiveDeadline = 0) and
    not Assigned(FNetBirdCheck) and not Assigned(FNetBirdMint) and
    not Assigned(FRendezvousIdentityTask) and not Assigned(FVideoCaptureWorker);
  if Assigned(FSession) then Result := Result and (FSession.State in [ssIdle, ssListening, ssFailed]);
  if Assigned(FCrashLogger) then Result := Result and not FCrashLogger.SessionActive;
  if Assigned(FLogArchive) then Result := Result and not FLogArchive.Active;
  if Assigned(FRetiringThreads) then Result := Result and (FRetiringThreads.Pending = 0);
  { Once the archive is inactive, any late inbox packet belongs to a closed
    transfer. It must not permanently disable an otherwise idle restart. }
end;

procedure TLetsAssistMainForm.UpdateElevationBanner;
var Available, VisibilityChanged: Boolean;
begin
  if not Assigned(ElevationBanner) then Exit;
  VisibilityChanged := ElevationBanner.Visible <> (FElevationKnown and not FElevated);
  ElevationBanner.Visible := FElevationKnown and not FElevated;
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
  try SendDiagnosticLogsCheck.Checked := LoadDiagnosticSharing(LetsAssistDataDirectory + 'diagnostics-v1.txt');
  except SendDiagnosticLogsCheck.Checked := False; end;
  if Assigned(FSession) then FSession.DiagnosticLogSharingEnabled := SendDiagnosticLogsCheck.Checked;
  SendDiagnosticLogsCheck.OnChange := @DiagnosticSharingChanged;
  SendDiagnosticLogsLabel.OnClick := @DiagnosticSharingLabelClicked;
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
      Windows.DrawTextW(Canvas.Handle, PWideChar(BannerText), Length(BannerText), TextBounds,
        DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
      ElevationBanner.Height := Max(Round(26 * PixelsPerInch / 96), TextBounds.Bottom) + VerticalPadding * 2;
      if ElevationBanner.Visible then HeaderArea.Height := HeaderPanel.Height + ElevationBanner.Height
      else HeaderArea.Height := HeaderPanel.Height;
      ElevationLabel.SetBounds(Padding, VerticalPadding, TextWidth, ElevationBanner.Height - VerticalPadding * 2);
    end;
    GrayscaleFontsLabel.BorderSpacing.Left := Round(6 * PixelsPerInch / 96);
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

procedure TLetsAssistMainForm.SettingsIconEnter(Sender: TObject);
begin
  FSettingsIconHovered := True;
  SettingsButton.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsIconLeave(Sender: TObject);
begin
  FSettingsIconHovered := False;
  SettingsButton.Invalidate;
end;

procedure TLetsAssistMainForm.SettingsIconPaint(Sender: TObject);
var D, X, Y, Radius, I: Integer;
begin
  { Paint after the native speed-button renderer so neither its hover nor
    pressed state can replace the circular dark surface with a light square. }
  with SettingsButton.Canvas do
  begin
    Brush.Style := bsSolid;
    Pen.Style := psSolid;
    Brush.Color := SettingsIconArea.Color;
    FillRect(SettingsButton.ClientRect);
    D := Min(SettingsButton.Width, SettingsButton.Height) - 2;
    X := (SettingsButton.Width - D) div 2;
    Y := (SettingsButton.Height - D) div 2;
    Brush.Color := SettingsIconBackground.Brush.Color;
    if FSettingsIconHovered or SettingsPanel.Visible then Brush.Color := TColor($48423E);
    Pen.Color := SettingsIconBackground.Pen.Color;
    Ellipse(X, Y, X + D, Y + D);
    Radius := Max(1, Round(D / 22));
    Brush.Color := $DCD8D4;
    Pen.Color := $DCD8D4;
    X := SettingsButton.Width div 2;
    for I := -1 to 1 do
    begin
      Y := SettingsButton.Height div 2 + I * (D div 5);
      Ellipse(X - Radius, Y - Radius, X + Radius + 1, Y + Radius + 1);
    end;
  end;
end;
procedure TLetsAssistMainForm.SettingsMenuDrawItem(Control: TWinControl;
  Index: Integer; ARect: TRect; State: TOwnerDrawState);
var Padding, CaptionHeight: Integer;
begin
  with SettingsMenu.Canvas do
  begin
    Brush.Color := SettingsMenu.Color;
    FillRect(ARect);
    Font.Assign(SettingsMenu.Font);
    if odSelected in State then Font.Color := THEME_LINK;
    CaptionHeight := TextHeight('Ag');
    Padding := CaptionHeight;
    TextOut(ARect.Left + Padding, ARect.Top + (ARect.Bottom - ARect.Top - CaptionHeight) div 2,
      SettingsMenu.Items[Index]);
    if (odFocused in State) and SettingsMenu.Focused then DrawFocusRect(ARect);
  end;
end;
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
    FSettingsButton.Hint := 'Back to connection';
    FSettingsButton.Invalidate;
  end;
end;

procedure TLetsAssistMainForm.ShowHomePage;
begin
  FSettings.Visible := False;
  FHomePanel.Visible := True;
  FHomePanel.BringToFront;
  FSettingsButton.Hint := 'Settings';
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
var TextToCopy: UnicodeString;
begin
  if (FDeviceId = '') or (FTemporaryPassword = '') then Exit;
  try
    TextToCopy := UnicodeString('ID: ' + FDeviceId + LineEnding +
      'One-time password: ' + FTemporaryPassword);
    FPasswordClipboardSequence := SetWindowsClipboardText(TextToCopy);
    FPasswordClipboardText := TextToCopy;
    FPasswordClipboardClearTick := GetTickCount64 + PASSWORD_CLIPBOARD_LIFETIME_MS;
    RecordSecurityEvent(saePasswordCopied);
    Log(llInfo, 'ID and one-time password copied; clipboard clears in 60 seconds if unchanged');
  except
    on E: Exception do Log(llError, 'ID and password could not be copied: ' + E.Message);
  end;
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
  FDialDeadlineTick := 0;
  FLanCertificatePin:='';FLanLookupPending:=False;
  if Assigned(FNetworkAvailability) then FNetworkAvailability.CancelLookup;
  if FDeviceId = '' then
    Exit;
  { Already there. The assisted machine reaches this at the end of every
    session, and tearing down a good connection to build the same one costs a
    gap in reachability and one more thread that would not close in time. }
  if Assigned(FRendezvousPresence) and (FPresenceRole = rrReceiver) and
    (FPresenceIdentity = DigitsOnly(FDeviceId)) and not FRendezvousPresence.NeedsListenerRefresh then
    Exit;
  if not StartRendezvousPresence(rrReceiver, DigitsOnly(FDeviceId)) then
    Log(llWarning, 'This machine could not attach to the rendezvous and ' +
      'cannot be reached by its number until it does');
end;

{ Says out loud what the rendezvous connection is doing.

  It said nothing at all before, which is how a dial that never reached
  anybody produced five minutes of silence in the log and one unchanging line
  on screen. The state is polled rather than pushed because the connection
  lives on its own thread and nothing else about it is allowed to reach in. }
procedure TLetsAssistMainForm.UpdateConnectionLeds;
var LanReady, RendezvousReady: Boolean; Failure: string;
  procedure UpdateLed(Led:TPaintBox;Painter:TSmoothStatusLed;Available:Boolean;const ReadyHint,UnavailableHint:string);
  begin
    if Available then begin
      Painter.Color:=TColor($63BD48);Led.Hint:=ReadyHint;
    end else begin
      Painter.Color:=TColor($4757D9);Led.Hint:=UnavailableHint;
    end;
  end;
begin
  LanReady := Assigned(FNetworkAvailability) and FNetworkAvailability.Available;
  RendezvousReady := Assigned(FRendezvousPresence) and
    (FRendezvousPresence.State(Failure) = rpsAttached);
  UpdateLed(RendezvousLed,FRendezvousLedPainter,RendezvousReady,'Rendezvous: reachable','Rendezvous: not reachable');
  UpdateLed(LanPeerLed,FLanPeerLedPainter,LanReady,'LAN: another LetsAssist peer is available',
    'LAN: no other LetsAssist peer available');
end;
procedure TLetsAssistMainForm.ReportRendezvousPresence;
var
  Failure: string;
  State: TRendezvousPresenceState;
begin
  if not Assigned(FRendezvousPresence) then
    Exit;
  if FRouteLogged<>FRendezvousPresence.RouteDescription then begin
    FRouteLogged:=FRendezvousPresence.RouteDescription;
    if FRouteLogged<>'' then Log(llInfo,'Rendezvous route: '+FRouteLogged);
  end;
  State := FRendezvousPresence.State(Failure);
  if (State = FPresenceStateLogged) and (Failure = FPresenceFailureLogged) then
    Exit;
  if FProxyStatusWatch then begin
    if State=rpsAttached then begin ProxyStatus.Caption:='Proxy settings applied. Rendezvous connected.';FProxyStatusWatch:=False;end
    else if (State=rpsWaiting) and (Failure<>'') then begin ProxyStatus.Caption:='Proxy settings applied. '+Failure;FProxyStatusWatch:=False;end;
  end;
  FPresenceStateLogged := State;
  FPresenceFailureLogged := Failure;
  case State of
    rpsConnecting:
      Log(llInfo, 'Connecting to the rendezvous');
    rpsAttached:
      Log(llInfo, 'Attached to the rendezvous');
    rpsWaiting:
      Log(llWarning, 'The rendezvous connection is down and will be retried: '
        + Failure);
  end;
end;

{ An identity that nobody answered for.

  Waiting for ever looks exactly like working, and is worse: the operator has
  no way to tell a machine that is switched off from one that is about to
  answer. }
procedure TLetsAssistMainForm.GiveUpOnUnansweredDial;
begin
  FDialDeadlineTick := 0;
  Log(llWarning, 'No machine answered for identity ' + FDialTarget);
  AbandonAdmission('nobody answered');
  FSessionRole := urNone;
  HoldShellStatus(Format(StrNoAnswerFromComputer, [FDialTarget]));
  ReturnToBeingReachable;
end;

{ Back from the taskbar, if that is where a session left it. }
procedure TLetsAssistMainForm.RestoreMainWindow;
begin
  if WindowState <> wsMinimized then
    Exit;
  WindowState := wsNormal;
  BringToFront;
end;

procedure TLetsAssistMainForm.RestoreShellStatus;
begin
  FShellStatusHoldTick := 0;
  { Listening remains true for the UDP transport while the assisted peer
    joins NetBird. Show the pending operation instead of that resting state. }
  if (FSessionRole = urReceiver) and
    (FSessionState in [ssIdle, ssListening]) and Assigned(FOverlay) and
    FOverlayExpected then
  begin
    if FOverlay.State = ovsJoining then
    begin UpdateShellStatus(StrPreparingPrivateNetwork); Exit; end;
    if (FOverlay.State = ovsJoined) and (FOverlayIdleDeadlineTick <> 0) then
    begin UpdateShellStatus(StrWaitingForTechnician); Exit; end;
  end;
  if FSessionShellStatus <> '' then
    UpdateShellStatus(FSessionShellStatus);
end;

{ A receiver that must be started by hand is a receiver that is not there when
  someone calls for help. Listening is what this application is for, so it
  starts listening. }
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

function CreatePublicPlatformTransport:IRendezvousTransport;
begin
 { Public channels retry independently. Bound each blocking startup phase so
   an unreachable relay cannot hold application shutdown for fifteen seconds.
   This does not change established WebSocket receives or session authentication. }
 Result:=TWindowsWinHttpTransport.Create('LetsAssist/' + LETSASSIST_VERSION,False,16384,5000);
end;

function TLetsAssistMainForm.StartRendezvousPresence(ARole: TRendezvousRole;
  const AIdentity: string): Boolean;
var Transport,BackupTransport:IRendezvousTransport;Signer:IRendezvousSigner;
begin
  Result := False;
  StopRendezvousPresence;
  if FBackgroundClosing or FProxyApplyPending or FProxyApplyFailed then Exit;
  if Length(FRendezvousSigningSecret) = 0 then
  begin
    Log(llWarning, 'This machine has no signing key, so it cannot be ' +
      'reached by identity');
    Exit;
  end;
  try
    Signer:=TLetsAssistDeviceSigner.Create(FCrypto, FRendezvousSigningSecret);
    FPublicRendezvous:=True;
    Transport:=TPublicRendezvousTransport.Create(FCrypto,Signer,pbNostr,ARole,AIdentity,@CreatePublicPlatformTransport,FCrashLogger,
      LoadNostrRelays(LetsAssistDataDirectory+'nostr-relays-v1.txt'));
    if GetEnvironmentVariable('LETSASSIST_RENDEZVOUS_NOSTR_DISABLED')='1' then begin
      Transport:=nil;Log(llWarning,'Diagnostic override: Nostr disabled for this process; using ntfy');
    end;
    BackupTransport:=TPublicRendezvousTransport.Create(FCrypto,Signer,pbNtfy,ARole,AIdentity,@CreatePublicPlatformTransport,FCrashLogger);
    FRendezvousPresence := TRendezvousRouter.Create(
      LETSASSIST_RENDEZVOUS_URL, AIdentity, ARole, '',
      Transport,BackupTransport,Signer);
    FRouteLogged:='';
    FPresenceRole := ARole;
    FPresenceIdentity := AIdentity;
    FPresenceStateLogged := rpsWaiting;
    FPresenceFailureLogged := '';
    Result := True;
  except
    on E: Exception do
      Log(llWarning, 'The rendezvous connection could not be opened: ' +
        E.Message);
  end;
end;

{ Cancel promptly, retaining ownership until the worker actually exits.
  The UI timer reaps finished workers and defers application close while a
  synchronous WinHTTP operation is still returning or timing out. }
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
begin
 if FProxyApplyPending then raise Exception.Create('Proxy changes are still being applied. Please wait.');
 if FBackgroundClosing or FRestoreAfterCleanup or (FileJobsPending<>0) or
    not (FSessionState in [ssIdle,ssListening,ssFailed]) or
    (FDialDeadlineTick<>0) or (FArchiveDeadline<>0) or Assigned(FOverlay) or
    Assigned(FNetBirdCheck) or Assigned(FNetBirdMint) or Assigned(FVideoCaptureWorker) then
   raise Exception.Create('Disconnect the session and wait for pending operations before changing the proxy.');
 if Assigned(FSession) and not (FSession.State in [ssIdle,ssListening,ssFailed]) then
   raise Exception.Create('Disconnect the session before changing the proxy.');
 if Assigned(FAdmission) and (FAdmission.Step in [adsAwaitingPeer,adsAwaitingPassword]) then
   raise Exception.Create('Finish or cancel the connection attempt before changing the proxy.');
 if Assigned(FLogArchive) and FLogArchive.Active then raise Exception.Create('Wait for diagnostic transfers to finish.');
 if Assigned(FCrashLogger) and FCrashLogger.SessionActive then raise Exception.Create('Wait for session cleanup to finish.');
 if Assigned(FRetiringThreads) and (FRetiringThreads.Pending<>0) then raise Exception.Create('Wait for pending operations to finish.');
end;

procedure TLetsAssistMainForm.ProxySaved(Sender:TObject);
begin
 FProxyApplyPending:=True;
 FProxyStatusWatch:=True;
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
 if not FProxyApplyPending or FBackgroundClosing then Exit;
 if Assigned(FRetiringThreads) and (FRetiringThreads.Pending<>0) then Exit;
 if not (FSessionState in [ssIdle,ssListening,ssFailed]) or Assigned(FOverlay) then Exit;
 FNetBirdHttp:=nil;
 FProxyApplyPending:=False;
 try
   InitializeProxySettings(LetsAssistDataDirectory+'proxy-v1.txt');
   ConfigureNativeProxy;
   FProxyApplyFailed:=False;
   LogProxyConfiguration;
   ProxyStatus.Caption:='Proxy settings applied. Reconnecting...';
   Log(llInfo,'Proxy settings applied without restarting the application');
   if FDeviceId<>'' then begin
     if not StartRendezvousPresence(rrReceiver,DigitsOnly(FDeviceId)) then
       ProxyStatus.Caption:='Proxy settings applied, but the rendezvous connection could not be started.';
   end
   else StartRendezvousIdentity(FRendezvousSigningSecret);
 except on E:Exception do begin
   FProxyApplyFailed:=True;
   ProxyStatus.Caption:='Proxy settings saved, but could not be applied: '+E.Message;
   Log(llError,ProxyStatus.Caption);
 end;end;
 UpdateConnectionLeds;
end;

procedure TLetsAssistMainForm.StopRendezvousPresence;
begin
  if not Assigned(FRendezvousPresence) then
    Exit;
  FRendezvousPresence.Terminate;
  { Asked to stop, and then woken up to hear it. A machine that is merely
    reachable sits in a read that has no deadline, so being told to stop
    reached it only when the rendezvous next said something - which for an
    idle connection is never. It was waited on for a second and a half and
    then abandoned, every time. }
  FRendezvousPresence.Cancel;
  FRetiringThreads.Add(FRendezvousPresence);
  FRendezvousPresence := nil;
end;

{ Hands the assisted machine what it needs to join the technician's network.

  Only ever after the password has been proved: this is the one thing in the
  application that puts a stranger's computer inside a private network, and
  the whole point of moving the password ahead of everything else was so that
  it could never go to whoever typed nine digits.

  What is sent is whichever method the technician chose in the settings. A
  setup key goes as it is. A personal access token does not go at all - it
  never leaves this machine - and the key it is meant to mint is not minted
  yet, which is said in the log rather than hidden behind a session that
  quietly stays on the local network. }
procedure TLetsAssistMainForm.SendNetworkCredential;
var
  Credential: TNetworkCredential;
  Envelope: UTF8String;
  Settings: TNetBirdSettings;
  Store: TWindowsNetBirdSettings;
begin
  Settings := Default(TNetBirdSettings);
  Store := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);
  try
    if not Store.Load(Settings) then
    begin
      Log(llInfo, 'No NetBird credentials are stored on this machine; the ' +
        'session will use the local network');
      Exit;
    end;
  finally
    Store.Free;
  end;
  try
    if not TWindowsNetBirdSettings.IsUsable(Settings) then
    begin
      Log(llInfo, 'The chosen NetBird method has no credential; the session ' +
        'will use the local network');
      Exit;
    end;
    if Settings.Preferred = ncPersonalAccessToken then
    begin
      { The token does not go. A key minted from it does, once the minting
        comes back, and the credential is sent then. }
      if not BeginMintingSessionKeys(Settings.ManagementUrl,
        Settings.PersonalAccessToken) then
        Log(llWarning, 'A personal access token is chosen but no session ' +
          'key could be asked for; the session will use the local network');
      Exit;
    end;
    Credential := Default(TNetworkCredential);
    Credential.SetupKey := Settings.SetupKey;
    Credential.ManagementUrl := Settings.ManagementUrl;
    try
      Envelope := SealNetworkCredential(FCrypto, FAdmissionSessionKey,
        DigitsOnly(FDialTarget), Credential);
      FRendezvousPresence.SendEnvelope(Envelope);
      Log(llInfo, 'The network credential was sent, sealed for ' +
        NormalizeDeviceId(DigitsOnly(FDialTarget)));
      { And this machine joins the same network, at the same moment, so that
        the two enrolments happen side by side rather than one after the
        other. This one keeps its configuration: it is the machine that will
        do this again tomorrow. }
      BeginOverlayJoin(Credential.SetupKey, Credential.ManagementUrl, True);
    except
      on E: Exception do
        Log(llWarning, 'The network credential could not be sent: ' +
          E.Message);
    end;
  finally
    SecureClearString(Settings.SetupKey);
    SecureClearString(Settings.PersonalAccessToken);
    SecureClearString(Credential.SetupKey);
  end;
end;

{ The other end of the same envelope. }
procedure TLetsAssistMainForm.ReceiveNetworkCredential(
  const AEnvelope: UTF8String);
var
  Server: string;
begin
  if FSessionRole = urAssistant then
  begin
    { Sealed for the other direction, so it would not open here anyway; but
      an envelope arriving at the wrong end is worth a line of its own. }
    Log(llWarning, 'A network credential arrived at the technician''s end ' +
      'and was ignored');
    Exit;
  end;
  if Length(FAdmissionSessionKey) = 0 then
  begin
    Log(llWarning, 'A network credential arrived before any password was ' +
      'proved and was ignored');
    Exit;
  end;
  try
    ForgetNetworkCredential;
    FReceivedNetworkCredential := OpenNetworkCredential(FCrypto,
      FAdmissionSessionKey, DigitsOnly(FDeviceId), AEnvelope);
    Server := FReceivedNetworkCredential.ManagementUrl;
    if Server = '' then
      Server := 'the NetBird cloud';
    Log(llInfo, Format('A network credential arrived and opened: a setup key ' +
      'of %d characters for %s', [Length(FReceivedNetworkCredential.SetupKey),
      Server]));
    HoldShellStatus(StrNetworkCredentialReceived);
    { Nothing is kept: this peer exists for this session. The local address
      has already been offered, so a network that never comes up costs this
      machine nothing at all. }
    BeginOverlayJoin(FReceivedNetworkCredential.SetupKey,
      FReceivedNetworkCredential.ManagementUrl, False);
  except
    on E: Exception do
      Log(llWarning, 'A network credential arrived and could not be opened: ' +
        E.Message);
  end;
end;

{ A credential is for one session. }
procedure TLetsAssistMainForm.ForgetNetworkCredential;
begin
  SecureClearString(FReceivedNetworkCredential.SetupKey);
  FReceivedNetworkCredential := Default(TNetworkCredential);
end;

{ One client, made when something first needs it. }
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
function TLetsAssistMainForm.BeginMintingSessionKeys(const AManagementUrl,
  AToken: string): Boolean;
begin
  Result := False;
  if Assigned(FNetBirdMint) or (AToken = '') then
    Exit;
  try
    FNetBirdMint := TNetBirdMintTask.Create(NetBirdHttp, AManagementUrl,
      AToken, 'LetsAssist ' + FormatDateTime('yyyy-mm-dd hh:nn', Now));
  except
    on E: Exception do
    begin
      Log(llWarning, 'The session keys could not be asked for: ' + E.Message);
      Exit;
    end;
  end;
  Log(llInfo, 'Minting a setup key for this session from the personal ' +
    'access token');
  UpdateShellStatus(StrPreparingPrivateNetwork);
  { Told before there is anything to show for it, so that the address the
    assisted machine has already offered is held rather than dialled. }
  FOverlayExpected := True;
  Result := True;
end;

{ Picks up the minted pair, once. }
procedure TLetsAssistMainForm.CollectMintedKeys;
var
  Failure: string;
  Notice: string;
begin
  if not Assigned(FNetBirdMint) then
    Exit;
  case FNetBirdMint.Outcome(FSessionKeys, Failure, Notice) of
    ntPending:
      Exit;
    ntFailed:
      begin
        FNetBirdMint.WaitFor;
        FreeAndNil(FNetBirdMint);
        FOverlayExpected := False;
        Log(llWarning, 'No session key could be minted: ' + Failure);
        { Said on the status bar as well. The technician is the one who can
          do something about a token that has been revoked. }
        HoldShellStatus(Format(StrNoSessionKeyCreated, [Failure]));
        if FOverlayFallbackHeld then
          DialTheLocalAddress('no session key could be minted');
      end;
    ntDone:
      begin
        FNetBirdMint.WaitFor;
        FreeAndNil(FNetBirdMint);
        Log(llInfo, 'A setup key was minted for this session: one use, ' +
          'ephemeral, expiring in ' +
          IntToStr(SESSION_KEY_LIFETIME_SECONDS div 60) + ' minutes');
        if Notice <> '' then
          { Worth saying once a session, because it is the difference between
            a group that narrows what the assisted machine can reach and one
            that only labels it. }
          Log(llWarning, 'The private network is wider than this session ' +
            'needs: ' + Notice);
        SendMintedCredential;
      end;
  end;
end;

{ The credential, sealed and sent, now that there is one to send. }
procedure TLetsAssistMainForm.SendMintedCredential;
var
  Credential: TNetworkCredential;
  Envelope: UTF8String;
  ManagementUrl: string;
  Settings: TNetBirdSettings;
  Store: TWindowsNetBirdSettings;
begin
  ManagementUrl := '';
  Settings := Default(TNetBirdSettings);
  Store := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);
  try
    if Store.Load(Settings) then
      ManagementUrl := Settings.ManagementUrl;
  finally
    Store.Free;
    SecureClearString(Settings.PersonalAccessToken);
    SecureClearString(Settings.SetupKey);
  end;
  if not Assigned(FRendezvousPresence) or (Length(FAdmissionSessionKey) = 0)
  then
  begin
    Log(llWarning, 'The session key was minted after the connection had ' +
      'moved on, and was not sent');
    FOverlayExpected := False;
    Exit;
  end;
  Credential := Default(TNetworkCredential);
  Credential.SetupKey := FSessionKeys.AssistedKey;
  Credential.ManagementUrl := ManagementUrl;
  try
    Envelope := SealNetworkCredential(FCrypto, FAdmissionSessionKey,
      DigitsOnly(FDialTarget), Credential);
    FRendezvousPresence.SendEnvelope(Envelope);
    Log(llInfo, 'The session credential was sent, sealed for ' +
      NormalizeDeviceId(DigitsOnly(FDialTarget)));
  except
    on E: Exception do
    begin
      Log(llWarning, 'The session credential could not be sent: ' +
        E.Message);
      FOverlayExpected := False;
      Exit;
    end;
  end;
  { And this machine joins with the other half of the pair. Nothing is kept:
    with a key minted for every session there is nothing to save by keeping
    an enrolment, and a peer that ends with the session is one less thing
    left behind on the account. }
  if not BeginOverlayJoin(FSessionKeys.TechnicianKey, ManagementUrl, False)
  then
    FOverlayExpected := False;
end;

{ Takes this session's keys back out of the account.

  At the end of a session, where a second is already being spent stopping the
  network, so it is done here rather than on a thread that would outlive the
  window it reports to. }
procedure TLetsAssistMainForm.DisposeOfSessionCredentials;
var
  Detail: string;
  Settings: TNetBirdSettings;
  Store: TWindowsNetBirdSettings;
begin
  if (FSessionKeys.TechnicianKeyId = '') and
    (FSessionKeys.AssistedKeyId = '') then
  begin
    FSessionKeys := Default(TSessionKeys);
    Exit;
  end;
  Settings := Default(TNetBirdSettings);
  Store := TWindowsNetBirdSettings.Create(NetBirdSettingsPath);
  try
    if not Store.Load(Settings) then
      Settings := Default(TNetBirdSettings);
  finally
    Store.Free;
  end;
  try
    if Settings.PersonalAccessToken = '' then
      Log(llWarning, 'This session''s keys could not be removed: the token ' +
        'is no longer stored')
    else if DisposeOfSessionKeys(NetBirdHttp, Settings.ManagementUrl,
      Settings.PersonalAccessToken, FSessionKeys, Detail) then
      Log(llInfo, 'Session keys withdrawn: ' + Detail)
    else
      { Not worth alarming anybody. The keys are one-off and expire within the
        quarter of an hour either way; what is left behind is a row in a
        dashboard. }
      Log(llWarning, 'This session''s keys were left in the account: ' +
        Detail);
  finally
    SecureClearString(Settings.PersonalAccessToken);
    SecureClearString(Settings.SetupKey);
    SecureClearString(FSessionKeys.TechnicianKey);
    SecureClearString(FSessionKeys.AssistedKey);
    FSessionKeys := Default(TSessionKeys);
  end;
end;

{ The technician has asked whether the stored token works. }
procedure TLetsAssistMainForm.VerifyTokenRequested(ASender: TObject);
var
  Typed: TNetBirdSettings;
begin
  if FProxyApplyPending or FProxyApplyFailed then begin FSettings.ReportStatus('Apply valid proxy settings first.');Exit;end;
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
function TLetsAssistMainForm.BeginOverlayJoin(const ASetupKey,
  AManagementUrl: string; APersistent: Boolean): Boolean;
var
  ConfigPath: string;
  Directory: string;
  LibraryPath: string;
  StatePath: string;
begin
  Result := False;
  if Assigned(FOverlay) or (ASetupKey = '') then
    Exit;
  LibraryPath := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    'LetsAssistNetBird.dll';
  if not FileExists(LibraryPath) then
  begin
    { Not an error. An installation without the library is a LetsAssist that
      works on the local network, which is what it did before any of this. }
    Log(llInfo, 'The private network library is not installed beside the ' +
      'application; the session will use the local network');
    Exit;
  end;
  Directory := ExtractFilePath(NetBirdSettingsPath);
  if (Directory <> '') and not ForceDirectories(Directory) then
  begin
    Log(llWarning, 'The private network state could not be stored in ' +
      Directory + '; the session will use the local network');
    Exit;
  end;
  if APersistent then
  begin
    ConfigPath := Directory + 'netbird-config.json';
    StatePath := Directory + 'netbird-state.json';
  end
  else
  begin
    { Empty on purpose: NetBird then holds the configuration in memory and
      writes no identity anywhere, which is what makes this peer end with the
      session. }
    ConfigPath := '';
    StatePath := IncludeTrailingPathDelimiter(GetTempDir) +
      Format('letsassist-netbird-%d.json', [GetProcessID]);
  end;
  try
    FOverlay := TOverlayNetwork.Create(LibraryPath);
  except
    on E: Exception do
    begin
      Log(llWarning, 'The private network library could not be loaded: ' +
        E.Message);
      FreeAndNil(FOverlay);
      Exit;
    end;
  end;
  FOverlay.Join('LetsAssist-' + DigitsOnly(FDeviceId), ASetupKey,
    AManagementUrl, ConfigPath, StatePath);
  Log(llInfo, 'Joining the private network in the background');
  FOverlayExpected := True;
  Result := True;
end;

{ Collected from the timer, like everything else that happens elsewhere.

  Both ends pass through here. The assisted machine offers its overlay address
  the moment it has one; the technician, which has been holding a local
  address rather than dialling it, decides here whether it waits any longer. }
procedure TLetsAssistMainForm.MaintainOverlay;
var
  Before: TOverlayState;
begin
  CollectTokenVerification;
  { Before anything else: on the token path there is no network to poll until
    the keys it runs on exist. }
  CollectMintedKeys;
  { While the session is up, the path the two machines are on. Before that
    there is nothing to settle, and afterwards there is nobody to ask. }
  if Assigned(FOverlay) and (FSessionState = ssReady) then
    SampleOverlayPath;
  { A session that has started is a session nobody is waiting for. }
  if not (FSessionState in [ssIdle, ssListening]) then
    FOverlayIdleDeadlineTick := 0
  else if OverlayHasBeenIdleTooLong(FOverlayIdleDeadlineTick, GetTickCount64,
    False) then
  begin
    GiveUpOnUnusedOverlay;
    Exit;
  end;
  if Assigned(FOverlay) then
  begin
    Before := FOverlay.State;
    if FOverlay.Poll <> Before then
      case FOverlay.State of
        ovsJoined:
          begin
            Log(llInfo, 'Joined the private network as ' + FOverlay.Address);
            if FSessionRole = urReceiver then
              OfferOverlayAddress;
          end;
        ovsFailed:
          begin
            Log(llWarning, 'The private network could not be joined: ' +
              FOverlay.Failure);
            FOverlayExpected := False;
          end;
      end;
  end;
  if (FShellStatusHoldTick = 0) and (FSessionRole = urReceiver) and
    (FSessionState in [ssIdle, ssListening]) and Assigned(FOverlay) then
    RestoreShellStatus;
  if not FOverlayFallbackHeld then
    Exit;
  if Assigned(FOverlay) and (FOverlay.State = ovsJoined) and
    (FOverlayPeerAddress <> '') then
  begin
    if ProxyOverlayPrepared then DialThroughOverlay;
  end
  else if not FOverlayExpected then
    DialTheLocalAddress('this machine has no private network to meet on')
  else if (FOverlayDeadlineTick > 0) and
    (GetTickCount64 >= FOverlayDeadlineTick) then
    DialTheLocalAddress('the private network did not come up in time');
end;

{ The assisted end. Its own listener is already up on every interface, so all
  that is needed is a relay pointed at it and a word to the technician saying
  where on the overlay to knock. }
procedure TLetsAssistMainForm.OfferOverlayAddress;
var
  ListenPort: Word;
begin
  if not Assigned(FOverlay) or not Assigned(FRendezvousPresence) then
    Exit;
  ListenPort := FListeningPort;
  if not FOverlay.ListenThrough(ListenPort) then
  begin
    Log(llWarning, 'The private network was joined but the relay would not ' +
      'start: ' + FOverlay.Failure);
    Exit;
  end;
  Log(llInfo, Format('Reachable on the private network at %s:%d',
    [FOverlay.Address, OVERLAY_QUIC_PORT]));
  FRendezvousPresence.SendEnvelope(SealPublicPayload(FCrypto,FAdmissionSessionKey,UTF8String(Format('overlay %s %d',
    [FOverlay.Address, OVERLAY_QUIC_PORT]))));
  { Said where it is; from here a call should follow, and if none does this
    machine is holding a network open for nobody. }
  FOverlayIdleDeadlineTick := GetTickCount64 + OVERLAY_IDLE_TIMEOUT_MS;
end;

{ Where the assisted machine says it can be found on the private network.

  Nothing is dialled here. The technician may still be joining, and the one
  place that decides what to connect to is the timer, which sees both sides of
  the wait. }
procedure TLetsAssistMainForm.ReceiveOverlayOffer(const AEnvelope: UTF8String);
var
  Offer: string;
  Separator: Integer;
begin
  Offer := Trim(Copy(string(AEnvelope), 9, Length(string(AEnvelope))));
  Separator := Pos(' ', Offer);
  if Separator = 0 then
  begin
    Log(llWarning, 'An unreadable private network address was offered: ' +
      Offer);
    Exit;
  end;
  FOverlayPeerAddress := Trim(Copy(Offer, 1, Separator - 1));
  FOverlayPeerPort := Word(StrToIntDef(Trim(Copy(Offer, Separator + 1,
    Length(Offer))), 0));
  if (FOverlayPeerAddress = '') or (FOverlayPeerPort = 0) then
  begin
    Log(llWarning, 'An unusable private network address was offered: ' +
      Offer);
    FOverlayPeerAddress := '';
    FOverlayPeerPort := 0;
    Exit;
  end;
  Log(llInfo, Format('The assisted machine is on the private network at %s:%d',
    [FOverlayPeerAddress, FOverlayPeerPort]));
end;

{ The technician's end. What MsQuic is given is a loopback port; what is on
  the other side of it is the assisted machine's overlay address. }
function TLetsAssistMainForm.ProxyOverlayPrepared: Boolean;
var Paths, Description: string; Taken: TDateTime; Ready: Boolean;
begin
  Result := True;
  if not ProxyConfigured then Exit;
  Result := False;
  if FOverlayPrepareDeadlineTick = 0 then
  begin
    FOverlayPrepareDeadlineTick := GetTickCount64 + 30000;
    FOverlayPrepareReported := '';
    Log(llInfo, 'Preparing proxy peer path before QUIC; deadline 30 seconds');
    UpdateShellStatus('Preparing connection through proxy...');
  end;
  if FOverlayPreparedPort = 0 then
    if not FOverlay.DialThrough(FOverlayPeerAddress, FOverlayPeerPort,
      FOverlayPreparedPort) then
    begin
      AbortOverlayPreparation('The proxy path probe could not start: ' + FOverlay.Failure);
      Exit;
    end;
  Paths := FOverlay.PeerPaths(Taken);
  Ready := OverlayPeerPathReady(Paths, FOverlayPeerAddress, Description);
  if (Taken = 0) or (Abs(Now - Taken) * 86400 > 5) then
  begin Ready := False; Description := 'awaiting fresh peer status'; end;
  if Description <> FOverlayPrepareReported then
  begin
    FOverlayPrepareReported := Description;
    Log(llInfo, 'Proxy peer preparation: ' + Description);
  end;
  if GetTickCount64 >= FOverlayPrepareDeadlineTick then
  begin
    AbortOverlayPreparation('The proxy connection to the remote computer was not ready within 30 seconds');
    Exit;
  end;
  if not Ready then Exit;
  if Pos('probe-ready=true', FOverlay.RelayStats) = 0 then Exit;
  Log(llInfo, 'Proxy end-to-end path verified (1200-byte round trip); starting QUIC');
  FOverlayPrepareDeadlineTick := 0;
  Result := True;
end;

procedure TLetsAssistMainForm.AbortOverlayPreparation(const AReason: string);
begin
  Log(llWarning, AReason);
  AbandonAdmission(AReason);
  LeaveOverlay;
  FSessionRole := urNone;
  ReturnToBeingReachable;
  HoldShellStatus(AReason);
end;

function TLetsAssistMainForm.QualityMonitorProxy:string;
 function Flag(C:TSessionCapabilities):string;
 begin
  if (C and LETSASSIST_CAPABILITY_PROXY_STATUS)=0 then Exit('--');
  if (C and LETSASSIST_CAPABILITY_PROXY_ENABLED)<>0 then Result:='YES' else Result:='NO';
 end;
begin
 Result:='--/--';if Assigned(FSession) then Result:=Flag(FSession.PeerCapabilities)+'/'+Flag(FSession.LocalCapabilities);
end;
function TLetsAssistMainForm.QualityMonitorNetBird: string;
var Paths: string; Taken: TDateTime;
begin
  Result := 'Not used';
  if not FSessionUsesOverlay then Exit;
  Result := 'Unknown';
  if not Assigned(FOverlay) then Exit;
  Paths := FOverlay.PeerPaths(Taken);
  if (Taken = 0) or ((Now - Taken) * 86400 > 10) then Exit;
  Result := OverlayPeerConnectionLabel(Paths, FOverlayPeerAddress);
end;

procedure TLetsAssistMainForm.DialThroughOverlay;
var
  LocalPort: Integer;
begin
  LocalPort := FOverlayPreparedPort;
  if (LocalPort = 0) and not FOverlay.DialThrough(FOverlayPeerAddress,
    FOverlayPeerPort, LocalPort) then
  begin
    DialTheLocalAddress('the relay would not start: ' + FOverlay.Failure);
    Exit;
  end;
  FOverlayFallbackHeld := False;
  FOverlayDeadlineTick := 0;
  Log(llInfo, Format('Dialling %s:%d over the private network, through ' +
    '127.0.0.1:%d', [FOverlayPeerAddress, FOverlayPeerPort, LocalPort]));
  UpdateShellStatus(StrConnectingOverPrivateNetwork);
  try
    FSessionUsesOverlay := True;
    FSession.Connect('127.0.0.1', LocalPort);
  except
    on E: Exception do
    begin
      FSessionRole := urNone;
      Log(llError, 'The private network connection could not be started: ' +
        E.Message);
      UpdateShellStatus(Format(StrConnectionFailed, [E.Message]));
    end;
  end;
end;

{ What was held back, dialled after all. }
procedure TLetsAssistMainForm.DialTheLocalAddress(const AReason: string);
var
  Host: string;
  Port: Word;
begin
  FSessionUsesOverlay := False;
  if ProxyConfigured then
  begin
    AbortOverlayPreparation('Proxy connection failed: ' + AReason);
    Exit;
  end;
  Host := FOverlayFallbackHost;
  Port := FOverlayFallbackPort;
  FOverlayFallbackHeld := False;
  FOverlayFallbackHost := '';
  FOverlayDeadlineTick := 0;
  if Host = '' then
    Exit;
  Log(llInfo, 'Connecting over the local network instead: ' + AReason);
  UpdateShellStatus(Format(StrConnectingTo, [Host]));
  try
    FSession.Connect(Host, Port);
  except
    on E: Exception do
    begin
      FSessionRole := urNone;
      Log(llError, 'The address offered for that identity could not be ' +
        'used: ' + E.Message);
      UpdateShellStatus(Format(StrAddressUnusable, [E.Message]));
    end;
  end;
end;

{ Kept rather than dialled, for as long as the private network is worth
  waiting for. }
procedure TLetsAssistMainForm.HoldLocalAddress(const AHost: string;
  APort: Word);
begin
  FSessionUsesOverlay := False;
  FOverlayPreparedPort := 0;
  FOverlayPrepareDeadlineTick := 0;
  FOverlayPrepareReported := '';
  FOverlayFallbackHost := AHost;
  FOverlayFallbackPort := APort;
  FOverlayFallbackHeld := True;
  FOverlayDeadlineTick := GetTickCount64 + OVERLAY_WAIT_TIMEOUT_MS;
  Log(llInfo, Format('Holding %s:%d while the private network comes up',
    [AHost, APort]));
  UpdateShellStatus(StrPreparingPrivateNetwork);
end;

{ A network is for one session, on both sides. The assisted machine's peer
  registration disappears with it; the technician's enrolment is kept, and
  only the running client is stopped. }
procedure TLetsAssistMainForm.LeaveOverlay;
var
  Carried: string;
  MintFailure: string;
  MintNotice: string;
begin
  FSessionUsesOverlay := False;
  FOverlayPreparedPort := 0;
  FOverlayPrepareDeadlineTick := 0;
  FOverlayPrepareReported := '';
  FOverlayFallbackHeld := False;
  FOverlayFallbackHost := '';
  FOverlayFallbackPort := 0;
  FOverlayPeerAddress := '';
  FOverlayPeerPort := 0;
  FOverlayDeadlineTick := 0;
  FOverlayIdleDeadlineTick := 0;
  FOverlayPathSettleDeadlineTick := 0;
  FOverlayExpected := False;
  if Assigned(FNetBirdMint) then
  begin
    { A mint still in flight is waited for rather than abandoned. It holds the
      HTTP client, and whatever it made has to be withdrawn whether or not
      anybody is still waiting for it. }
    FNetBirdMint.WaitFor;
    FNetBirdMint.Outcome(FSessionKeys, MintFailure, MintNotice);
    FreeAndNil(FNetBirdMint);
  end;
  if Assigned(FOverlay) then
  begin
    { Read before it is torn down. A session that saw no video and a relay
      that carried nothing are the same complaint from the outside, and this
      is what tells them apart.

      Named for what it is. It was called 'Private network relay', which reads
      as an answer to the question of whether the two machines met directly or
      through NetBird's relay - and it is not that answer, it is the loopback
      hop in front of MsQuic, which is there either way. }
    ReportOverlayPathAtEnd;
    Carried := FOverlay.RelayStats;
    if Carried <> '' then
      Log(llInfo, 'Loopback relay: ' + Carried);
    try
      FreeAndNil(FOverlay);
      Log(llInfo, 'Left the private network');
    except
      on E: Exception do
        Log(llWarning, 'The private network did not stop cleanly: ' +
          E.Message);
    end;
  end;
  { Cleared last of all, and not at the top with the rest: what the session
    ran over is read out of them by the line above. }
  FOverlayPathReported := '';
  FOverlayPathSettled := '';
  FOverlayPathSettledAt := '';
  { And only then the keys. Withdrawing them while this machine was still on
    the network would be asking NetBird to take away what it is standing on. }
  DisposeOfSessionCredentials;
end;

{ One line per peer, under whatever description the caller has for the moment
  it was taken. }
procedure TLetsAssistMainForm.LogOverlayPath(const AWhen, APaths: string);
var
  Line: string;
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := APaths;
    for Line in Lines do
      if Trim(Line) <> '' then
        Log(llInfo, 'Private network path (' + AWhen + '): ' + Trim(Line));
  finally
    Lines.Free;
  end;
end;

{ Which way the two machines are actually reaching each other.

  The one question the rest of the log cannot answer. A session carried by
  NetBird's relay and one carried by a hole punched through two address
  translators look identical from up here and feel nothing alike, and the
  loopback relay in front of MsQuic is running either way - so its counters,
  which are the only other overlay figures written down, say nothing about it.

  Asked repeatedly while the session runs, which is the correction. It used to
  be asked once, at the moment the session became ready, and that is one
  moment too early: NetBird carries a peer over its relay while it attempts
  the hole punch and moves it to the direct path when that succeeds. The one
  `path=relayed` this project has ever recorded came from that - a session
  which by its own closing line was direct, described as relayed because it
  was read three seconds into its life. It read `candidates=none`, which is
  ICE saying it had not finished, and nothing was looking at that.

  So: a reading every two seconds; the first settled one written down; a later
  one written down when it differs, because a path that moves is exactly what
  this line exists to show; and the last settled one kept for the end, where
  it can no longer be asked for. }
procedure TLetsAssistMainForm.SampleOverlayPath;
var
  Description: string;
  NowTick: QWord;
  Paths: string;
  Taken: TDateTime;
begin
  if not Assigned(FOverlay) then
    Exit;
  NowTick := GetTickCount64;
  if FOverlayPathSettleDeadlineTick = 0 then
    FOverlayPathSettleDeadlineTick := NowTick + OVERLAY_PATH_SETTLE_TIMEOUT_MS;
  { Read on every tick, because reading is now free: the answer comes from
    the background sampler's last reading rather than from the bridge. The
    cadence that matters is the sampler's. }
  Paths := Trim(FOverlay.PeerPaths(Taken));
  if Paths = '' then
    Exit;
  if OverlayPathsHaveSettled(Paths) then
  begin
    FOverlayPathSettled := Paths;
    FOverlayPathSettledAt := FormatDateTime('hh:nn:ss', Taken);
    { Compared by what describes the path, not by the whole line: the byte
      counters climb with every frame, so comparing the line reports a change
      every time it is looked at. }
    Description := OverlayPathsDescription(Paths);
    if Description <> FOverlayPathReported then
    begin
      if FOverlayPathReported = '' then
        LogOverlayPath('session ready', Paths)
      else
        LogOverlayPath('path changed', Paths);
      FOverlayPathReported := Description;
    end;
  end
  else if (FOverlayPathReported = '') and
    (NowTick >= FOverlayPathSettleDeadlineTick) then
  begin
    { Half a minute of a session running over something ICE will not name.
      Written down once, said to be what it is, and not asked about again -
      the closing line will say the same thing more usefully. }
    FOverlayPathReported := OverlayPathsDescription(Paths);
    LogOverlayPath('session ready, path not settled', Paths);
  end;
end;

{ What the session ran over, written at its end.

  The most recent reading is preferred, and the last settled one is used when
  that one is not. Which matters, because stopping the transport takes several
  seconds and the assisted machine's ephemeral peer leaves the account in
  them: what is there to be read at the end is often a peer back in
  `Connecting` with its counters at zero, which is how three of the first four
  sessions to carry this line reported having transferred nothing at all.

  Every line here says when its reading was taken. None of them is live -
  they all come from the background sampler - and a figure that looks like the
  last word on a session should say how far short of the end it stops. }
procedure TLetsAssistMainForm.ReportOverlayPathAtEnd;
var
  Paths: string;
  Taken: TDateTime;
begin
  if not Assigned(FOverlay) then
    Exit;
  Paths := Trim(FOverlay.PeerPaths(Taken));
  if OverlayPathsHaveSettled(Paths) then
  begin
    LogOverlayPath('session end, read at ' +
      FormatDateTime('hh:nn:ss', Taken), Paths);
    Exit;
  end;
  if FOverlayPathSettled <> '' then
  begin
    LogOverlayPath('session end, last settled at ' + FOverlayPathSettledAt,
      FOverlayPathSettled);
    Exit;
  end;
  if Paths = '' then
    Log(llInfo, 'Private network path (session end): no peer to report')
  else
    LogOverlayPath('session end, path never settled', Paths);
end;

{ A private network with nobody on it.

  Reached when the far machine proved the password and then said nothing more,
  or was told where to call and never called. There is no connection to fail
  and therefore nothing else that would ever notice; without this the client
  runs, the peer stays registered and the keys stay in the account until they
  expire on their own. }
procedure TLetsAssistMainForm.GiveUpOnUnusedOverlay;
var
  WasAssistant: Boolean;
begin
  FOverlayIdleDeadlineTick := 0;
  WasAssistant := FSessionRole = urAssistant;
  Log(llWarning, Format('No session followed within %d seconds; the private ' +
    'network is being taken down', [OVERLAY_IDLE_TIMEOUT_MS div 1000]));
  AbandonAdmission('no session followed');
  LeaveOverlay;
  if WasAssistant then
  begin
    FSessionRole := urNone;
    HoldShellStatus(StrNoSessionRemoteSilent);
    ReturnToBeingReachable;
  end
  else
    { The assisted machine goes on being reachable; only what it was holding
      open for one caller goes away. }
    HoldShellStatus(StrNoTechnicianConnected);
end;

{ Drops a half-finished admission, whatever the reason. }
procedure TLetsAssistMainForm.AbandonAdmission(const AReason: string);
begin
  FDialDeadlineTick := 0;
  if not Assigned(FAdmission) then
    Exit;
  if FAdmission.Step <> adsGranted then
  begin
    Log(llInfo, 'The admission ended before it finished: ' + AReason);
    RestoreShellStatus;
  end;
  FreeAndNil(FAdmission);
end;

{ Says where this machine can be reached. Reached only once the password has
  been proved. }
procedure TLetsAssistMainForm.OfferLocalAddress;
var
  Reachable: string;
begin
  Reachable := LocalIPv4Address;
  if Reachable = '' then
  begin
    Log(llWarning, 'The password was proved but this machine has no address ' +
      'to offer');
    Exit;
  end;
  { A stepping stone, and worth naming as one: this address is reachable on
    the same network and by nobody behind address translation. The overlay
    network replaces what travels in this envelope, and nothing above it
    changes - which is exactly why the password had to move ahead of it. }
  Log(llInfo, 'The password was proved; offering ' + Reachable);
  FRendezvousPresence.SendEnvelope(SealPublicPayload(FCrypto,FAdmissionSessionKey,UTF8String('address ' + Reachable + ' ' +
    IntToStr(FListeningPort))));
end;

{ An assistant is asking for this machine. It is answered with a challenge,
  not with an address. }
procedure TLetsAssistMainForm.OpenAdmission;
var
  Envelope: UTF8String;
  RemainingMs: QWord;
begin
  AbandonAdmission('a new request arrived');
  SecureClearBytes(FAdmissionSessionKey);
  if not Assigned(FRendezvousPresence) then
    Exit;
  RemainingMs := FAdmissionThrottle.RemainingDelayMs(GetTickCount64);
  if RemainingMs > 0 then
  begin
    { Refused with nothing said about why. Somebody guessing passwords should
      learn nothing from the shape of the refusal; the person sitting at this
      machine is told on their own screen instead. }
    Log(llWarning, Format('An assistant asked for this machine while ' +
      'authentication is delayed for %d more second(s)',
      [(RemainingMs + 999) div 1000]));
    HoldShellStatus(Format(StrTooManyAttempts,
      [(RemainingMs + 999) div 1000]));
    Exit;
  end;
  if FTemporaryPassword = '' then
  begin
    Log(llWarning, 'An assistant asked for this machine before it had a ' +
      'temporary password');
    Exit;
  end;
  FAdmission := TAdmissionExchange.Create(FCrypto, adReceiver, FLocalName);
  FAdmission.BindTransport(FRendezvousPresence.AdmissionBinding);
  if not FAdmission.Open(FTemporaryPassword, Envelope) then
  begin
    Log(llWarning, 'This machine could not offer an admission: ' +
      FAdmission.Detail);
    FreeAndNil(FAdmission);
    Exit;
  end;
  Log(llInfo, 'An assistant asked for this machine; asking for the password');
  UpdateShellStatus(StrTechnicianAskingPassword);
  FShellStatusHoldTick := 0;
  FRendezvousPresence.SendEnvelope(Envelope);
end;

{ One step of the exchange that decides whether this session may happen at
  all.

  All of it runs on the user interface thread, which is what lets the password
  be asked for in the middle: the dialog is modal, the presence thread keeps
  the socket alive underneath it, and whatever arrives while somebody is
  typing waits in the queue. }
procedure TLetsAssistMainForm.HandleAdmissionEnvelope(
  const AEnvelope: UTF8String);
var
  Outgoing: UTF8String;
  Problem: string;
  Reply: UTF8String;
  Typed: string;
begin
  if not Assigned(FAdmission) then
  begin
    { An assistant that never asked, or a machine that has already given up.
      Either way there is no exchange for this envelope to belong to. }
    Log(llWarning, 'An admission envelope arrived with no exchange to ' +
      'answer it');
    Exit;
  end;
  Reply := '';
  case FAdmission.Accept(AEnvelope, Reply) of
    adsAwaitingPassword:
      begin
        { The assisted machine answered, so it is there and listening. That is
          the same moment the session used to ask at, and the earliest one at
          which asking a person for a password means anything - and the moment
          the clock on an unanswered dial stops. }
        FDialDeadlineTick := 0;
        Problem := '';
        repeat
          Typed := AskTemporaryPassword(Self, string(FAdmission.PeerName),
            Problem);
          if Typed = '' then
          begin
            Log(llInfo, 'The connection was cancelled before the password ' +
              'was supplied');
            FSessionRole := urNone;
            AbandonAdmission('the operator cancelled');
            HoldShellStatus(StrConnectionCancelled);
            { Told, rather than left to wonder. The assisted machine is
              holding a challenge open and saying so on its own status bar;
              going back to being reachable closes this socket, which is what
              lets it hear that nobody is asking any more. }
            ReturnToBeingReachable;
            Exit;
          end;
          Problem := StrPasswordFormatWrong;
        until FAdmission.SupplyPassword(Typed, Outgoing);
        FAdmittedPassword := Typed;
        UpdateShellStatus(StrCheckingPassword);
        FRendezvousPresence.SendEnvelope(Outgoing);
      end;
    adsGranted:
      begin
        if Reply <> '' then
          FRendezvousPresence.SendEnvelope(Reply);
        { Kept apart from the exchange that made it. The exchange is let go
          of as soon as it has done its job; the key it produced is needed
          for as long as the session lasts, by the technician to seal the
          credential and by the assisted machine to open it. }
        SecureClearBytes(FAdmissionSessionKey);
        FAdmissionSessionKey := FAdmission.SessionKey;
        if Assigned(FRendezvousPresence) then begin
          if Pos('Nostr',FRendezvousPresence.RouteDescription)>0 then FSessionRendezvous:='Nostr'
          else if Pos('ntfy',FRendezvousPresence.RouteDescription)>0 then FSessionRendezvous:='Ntfy';
        end;
        if FSessionRole = urAssistant then
        begin
          UpdateShellStatus(StrPasswordVerified);
          SendNetworkCredential;
          { From here a session should follow. Nothing else would notice if it
            did not: the dial deadline was cleared when the admission began to
            answer, and no connection has been attempted that could fail. }
          FOverlayIdleDeadlineTick := GetTickCount64 + OVERLAY_IDLE_TIMEOUT_MS;
        end
        else
        begin
          FAdmissionThrottle.RecordSuccess;
          OfferLocalAddress;
          FreeAndNil(FAdmission);
        end;
      end;
    adsRefused:
      begin
        if Reply <> '' then
          FRendezvousPresence.SendEnvelope(Reply);
        if FSessionRole = urAssistant then
        begin
          Log(llWarning, 'The password was refused: ' + FAdmission.Detail);
          UpdateShellStatus(StrPasswordRefused);
          FSessionRole := urNone;
          SecureClearString(FAdmittedPassword);
        end
        else
        begin
          { Counted here and nowhere else. This is the one place a wrong
            password can be tried from outside without a connection having to
            be made first. }
          FAdmissionThrottle.RecordFailure(GetTickCount64);
          Log(llWarning, 'An assistant failed to prove the password');
          HoldShellStatus(StrConnectionAttemptRefused);
        end;
        FreeAndNil(FAdmission);
      end;
    adsFailed:
      begin
        Log(llWarning, 'The admission exchange failed: ' + FAdmission.Detail);
        if FSessionRole = urAssistant then
        begin
          UpdateShellStatus(Format(StrCheckFailed, [FAdmission.Detail]));
          FSessionRole := urNone;
        end;
        FreeAndNil(FAdmission);
      end;
  else
    if Reply <> '' then
      FRendezvousPresence.SendEnvelope(Reply);
  end;
end;

{ What the rendezvous had to say, handled on the user interface thread.

  An assistant asking for this machine is answered with a challenge; only once
  it has answered that is it told where to connect. Everything that decides
  anything after the connection is made continues to travel over QUIC. }
procedure TLetsAssistMainForm.DrainRendezvousPresence;
var
  Endpoint: TRemoteEndpoint;
  Event: TRendezvousEvent;
  Host: string;
begin
  if not Assigned(FRendezvousPresence) then
    Exit;
  { Not re-entered while it is already running.

    Asking for the password opens a modal dialog, and a modal dialog pumps
    messages: the timer that called this goes on firing while somebody types,
    and without this guard the next tick would walk into the same queue and
    feed the exchange an envelope in the middle of the step that is waiting
    for the password. }
  if FDrainingRendezvous then
    Exit;
  FDrainingRendezvous := True;
  try
  { Checked on every turn, not once: cancelling a connection puts this machine
    back to being reachable, which replaces the connection underneath this
    loop. Reading the next event off the object that was here when the loop
    started would be reading a freed one. }
  while Assigned(FRendezvousPresence) and
    FRendezvousPresence.NextEvent(Event) do
  begin
    if (Event.Kind=rekEnvelope) and ((Copy(Event.Payload,1,8)='address ') or (Copy(Event.Payload,1,8)='overlay ')) then begin
      Log(llWarning,'Rejected unsealed rendezvous endpoint');Continue;
    end;
    if (Event.Kind=rekEnvelope) and (Copy(Event.Payload,1,7)='sealed ') then begin
      try Event.Payload:=OpenPublicPayload(FCrypto,FAdmissionSessionKey,Event.Payload);
      except on E:Exception do begin Log(llWarning,'Rejected unauthenticated rendezvous endpoint');Continue;end;end;
    end;
    case Event.Kind of
      rekSessionRequest:
        { The address is no longer the answer to this. An assistant that has
          asked for this machine has proved nothing yet, and what it will be
          told next - today an address, tomorrow a key into a private network
          - is not owed to whoever types nine digits. It is asked for the
          password first. }
        OpenAdmission;
      rekEnvelope:
        if IsAdmissionEnvelope(Event.Payload) then
          begin
            if Assigned(FAdmission) then FAdmission.BindTransport(Event.Binding);
            HandleAdmissionEnvelope(Event.Payload);
          end
        else if IsNetworkCredentialEnvelope(Event.Payload) then
          ReceiveNetworkCredential(Event.Payload)
        else if (FSessionRole = urAssistant) and
          Assigned(FAdmission) and (FAdmission.Step = adsGranted) and
          (Copy(string(Event.Payload), 1, 8) = 'address ') then
        begin
          Host := Trim(Copy(string(Event.Payload), 9,
            Length(string(Event.Payload))));
          try
            Endpoint := ParseRemoteEndpoint(
              StringReplace(Host, ' ', ':', []),
              DEFAULT_LETSASSIST_PORT);
            Log(llInfo, Format('Identity resolved to %s:%d',
              [Endpoint.Host, Endpoint.Port]));
            FreeAndNil(FAdmission);
            { Held rather than dialled whenever this machine is joining a
              private network. The address that arrived is reachable on the
              same local network and by nobody else, and the one worth having
              is a few seconds behind it. }
            if FOverlayExpected then
              HoldLocalAddress(Endpoint.Host, Endpoint.Port)
            else
            begin
              UpdateShellStatus(Format(StrConnectingTo, [Endpoint.Host]));
              FSession.Connect(Endpoint.Host, Endpoint.Port);
            end;
          except
            on E: Exception do
            begin
              FSessionRole := urNone;
              Log(llError, 'The address offered for that identity could ' +
                'not be used: ' + E.Message);
              UpdateShellStatus(Format(StrAddressUnusable, [E.Message]));
            end;
          end;
        end
        else if (FSessionRole = urAssistant) and
          (Copy(string(Event.Payload), 1, 8) = 'overlay ') then
          ReceiveOverlayOffer(Event.Payload);
      rekPeerGone:
        begin
          Log(llInfo, 'The other peer left the rendezvous');
          AbandonAdmission('the other peer left');
        end;
      rekError:
        begin
          Log(llWarning, 'The rendezvous refused something: ' +
            string(Event.Payload));
          { The one refusal that has an answer. This machine is holding a
            number the rendezvous has given to somebody else, or taken back
            after ninety days of not seeing it, and no amount of retrying will
            change that - so a new one is asked for, which is the only case in
            which the number on the note is allowed to change. }
          if (FSessionRole <> urAssistant) and
            (Pos('not this identity', string(Event.Payload)) > 0) then
          begin
            Log(llWarning, 'The rendezvous no longer knows this machine by ' +
              FDeviceId + '; a new number will be asked for');
            StopRendezvousPresence;
            if not Assigned(FRendezvousIdentityTask) then
              StartRendezvousIdentity(FRendezvousSigningSecret);
          end;
        end;
    end;
  end;
  finally
    FDrainingRendezvous := False;
  end;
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
begin
    if StartRendezvousPresence(rrAssistant, Target) then
    begin
      { Ready before the offer can arrive. The assisted machine answers the
        introduction with a challenge, and an answer that lands with nothing
        to receive it is an answer thrown away. }
      FAdmission := TAdmissionExchange.Create(FCrypto, adAssistant,
        FLocalName);
      { Bounded. Nobody answers when the other machine is switched off, or is
        attached somewhere else, and waiting for ever looks exactly like
        working. }
      FDialTarget := Target;
      if FPublicRendezvous then FDialDeadlineTick:=GetTickCount64+45000
      else FDialDeadlineTick := GetTickCount64 + DIAL_ANSWER_TIMEOUT_MS;
      UpdateShellStatus(Format(StrLookingForComputer, [Target]));
    end
    else
    begin
      FSessionRole := urNone;
      UpdateShellStatus(StrRendezvousUnreachable);
    end;
end;

procedure TLetsAssistMainForm.PollLanIdentity;
var Host,Pin:string;Port:Word;Status:Integer;
begin
  if not Assigned(FNetworkAvailability) then Exit;
  if not FBackgroundClosing and not FProxyApplyPending and not FProxyApplyFailed and
    not ProxyConfigured and Assigned(FSession) and (FSession.State=ssListening) and
    not Assigned(FAdmission) and not Assigned(FOverlay) and
    (FSessionRole<>urAssistant) then FNetworkAvailability.SetListeningPort(FListeningPort)
  else FNetworkAvailability.SetListeningPort(0);
  if not FLanLookupPending then Exit;
  if FBackgroundClosing or FProxyApplyPending or FProxyApplyFailed or ProxyConfigured or
    not Assigned(FSession) or not (FSession.State in [ssIdle,ssListening,ssFailed]) then begin
    FLanLookupPending:=False;FNetworkAvailability.CancelLookup;Exit;
  end;
  Status:=FNetworkAvailability.Lookup(Host,Pin,Port);
  if Status<0 then Exit;
  FLanLookupPending:=False;FNetworkAvailability.CancelLookup;
  if Status=0 then begin
    Log(llInfo,'LAN ID discovery timed out; continuing with public rendezvous');
    BeginPublicIdDial(FDialTarget);Exit;
  end;
  try
    FLanCertificatePin:=Pin;FSessionRendezvous:='LAN';FSessionUsesOverlay:=False;
    FSessionRole:=urAssistant;
    Log(llInfo,Format('LAN ID discovery verified; connecting directly to %s:%d',[Host,Port]));
    FSession.Connect(Host,Port);
  except on E:Exception do begin
    Log(llWarning,'LAN connection failed: '+E.Message);FSessionRole:=urNone;
    ReturnToBeingReachable;
  end;end;
end;

procedure TLetsAssistMainForm.ConnectClicked(ASender: TObject);
var
  Digits: Integer;
  Index: Integer;
  RemoteEndpoint: TRemoteEndpoint;
  Target: string;
begin
  if FProxyApplyPending or FProxyApplyFailed then begin UpdateShellStatus('Apply valid proxy settings before connecting.');Exit;end;
  if FLanLookupPending then begin UpdateShellStatus('Local network lookup is still in progress.');Exit;end;
  Target := Trim(FRemoteIdEdit.Text);
  if Target = '' then
  begin
    UpdateShellStatus(StrEnterRemoteId);
    Exit;
  end;
  Digits := 0;
  for Index := 1 to Length(Target) do
    if (Target[Index] >= '0') and (Target[Index] <= '9') then
      Inc(Digits)
    else if Target[Index] <> ' ' then
    begin
      Digits := -1;
      Break;
    end;
  if Digits=9 then begin
    UpdateShellStatus('Enter the new 12-digit ID shown on the remote computer.');Exit;
  end;
  { Twelve digits identify a public rendezvous peer; other inputs are addresses. }
  if Digits = 12 then
  begin
    if Assigned(FSession) and (FSession.State in [ssConnecting, ssNegotiating,
      ssAwaitingPassword, ssAuthenticating, ssAwaitingConsent, ssReady,
      ssDisconnecting]) then
    begin
      UpdateShellStatus(StrSessionAlreadyRunning);
      Exit;
    end;
    { This machine's own number, which cannot answer itself.

      Dialling it attached this machine to its own endpoint as an assistant,
      which replaced the connection it was listening on, so it stopped being
      reachable and then waited twenty seconds for a reply from the socket it
      had just displaced. Two numbers are on screen at once - the one to read
      out and the one to type - and reading them off the wrong window is the
      easiest mistake this application offers. }
    if DigitsOnly(Target) = DigitsOnly(FDeviceId) then
    begin
      Log(llWarning, 'The number dialled is this machine''s own: ' + Target);
      HoldShellStatus(StrOwnNumberDialled);
      Exit;
    end;
    { The identity is asked for at the rendezvous, which introduces the two
      peers; the machine then says where it can be reached, and the session
      itself is opened directly to it as it always was. }
    FSessionRendezvous:='--';
    FSessionRole := urAssistant;
    AbandonAdmission('a new connection was started');
    SecureClearBytes(FAdmissionSessionKey);
    RememberRemoteTarget(Target);
    SecureClearString(FAdmittedPassword);
    FLanCertificatePin:='';
    if not ProxyConfigured and Assigned(FNetworkAvailability) then begin
      try
        StopRendezvousPresence;FDialTarget:=Target;FDialDeadlineTick:=0;
        FNetworkAvailability.BeginLookup(Target);FLanLookupPending:=True;
        UpdateShellStatus(Format('Looking for computer %s on the local network...',[Target]));
        Log(llInfo,'LAN ID discovery started');
      except on E:Exception do begin Log(llWarning,'LAN discovery unavailable: '+E.Message);BeginPublicIdDial(Target);end;end;
    end else BeginPublicIdDial(Target);
    Exit;
  end;
  { Pressing Connect during a session used to tear that session down from the
    user interface thread and start another one, while the transport was still
    delivering into it. The operator has to end the session deliberately. }
  if Assigned(FSession) and (FSession.State in [ssConnecting, ssNegotiating,
    ssAwaitingPassword, ssAuthenticating, ssAwaitingConsent, ssReady,
    ssDisconnecting]) then
  begin
    UpdateShellStatus(StrSessionAlreadyRunning);
    Exit;
  end;
  try
    if not Assigned(FSession) then
      raise Exception.Create('MsQuic transport is not available');
    FLanCertificatePin:='';
    RemoteEndpoint := ParseRemoteEndpoint(Target,
      DEFAULT_LETSASSIST_PORT);
    RememberRemoteTarget(Target);
    FSessionRendezvous:='--';
    FSessionRole := urAssistant;
    FSession.Connect(RemoteEndpoint.Host, RemoteEndpoint.Port);
  except
    on E: Exception do
    begin
      FSessionRole := urNone;
      UpdateShellStatus(E.Message);
      Log(llError, E.Message);
    end;
  end;
end;

{ Reached only once the peer has answered and identified itself, so the
  operator is asked for a secret that has something to authenticate against.
  Cancelling ends the attempt rather than leaving a half-open connection
  waiting for a password that is not coming. }
function TLetsAssistMainForm.PasswordPromptStillValid:Boolean;
begin
  Result:=not FBackgroundClosing and Assigned(FSession) and
    (FSessionRole=urAssistant) and FSession.AwaitingTemporaryPassword;
end;

procedure TLetsAssistMainForm.PromptForTemporaryPassword;
var
  Problem: string;
  TypedPassword: string;
begin
  if FLanCertificatePin<>'' then begin
    if not Assigned(FTransport) or not LanCertificateMatches(FLanCertificatePin,FTransport.AuthenticationChannelBinding) then begin
      Log(llError,'LAN identity certificate mismatch; connection rejected before password entry');
      FSession.Disconnect('LAN identity verification failed');Exit;
    end;
    Log(llInfo,'LAN identity certificate verified');
  end;
  { Already answered. An identity was dialled, the password was typed once and
    proved over the rendezvous before this machine was told where to connect;
    asking again for the secret somebody has just read out over the telephone
    would make one connection look like two. If the session refuses it - which
    would mean the two exchanges disagree - the loop below asks properly. }
  if FAdmittedPassword <> '' then
  begin
    try
      FSession.SupplyTemporaryPassword(FAdmittedPassword);
      Exit;
    except
      on E: Exception do
        Log(llWarning, 'The password proved at the rendezvous was not ' +
          'accepted by the session: ' + E.Message);
    end;
  end;
  Problem := '';
  { Asked again if it is refused. A refusal used to close the window, write
    the reason to a log the operator was not reading, and leave the session
    waiting for a password that would never arrive - which looked exactly
    like a connection that had succeeded and then done nothing. }
  while Assigned(FSession) and FSession.AwaitingTemporaryPassword do
  begin
    TypedPassword := AskTemporaryPassword(Self, string(FSession.PeerName),
      Problem,@PasswordPromptStillValid);
    if not PasswordPromptStillValid then begin
      SecureClearString(TypedPassword);
      Log(llInfo,'Password entry dismissed because the connection attempt ended');
      HoldShellStatus('The connection ended before password entry was completed. Please connect again.');
      Exit;
    end;
    if TypedPassword = '' then
    begin
      Log(llInfo, 'Connection cancelled before the temporary password was ' +
        'supplied');
      try
        FSession.Disconnect('Connection cancelled before authentication');
      except
        on E: Exception do
          Log(llWarning, 'Cancelled connection did not close cleanly: ' +
            E.Message);
      end;
      Exit;
    end;
    try
      FSession.SupplyTemporaryPassword(TypedPassword);
      SecureClearString(TypedPassword);
      Exit;
    except
      on E: Exception do
      begin
        SecureClearString(TypedPassword);
        if not PasswordPromptStillValid then begin
          Log(llInfo,'Password entry interrupted because the connection is no longer awaiting authentication');
          Exit;
        end;
        Problem := E.Message;
        Log(llError, 'The temporary password was not accepted for sending: ' +
          E.Message);
        UpdateShellStatus(Format(StrPasswordRefusedWithReason, [E.Message]));
      end;
    end;
  end;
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
          'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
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
          'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
          not FRemoteFirstFrameLogged);
      if not PresentedAccelerated then
      begin
        if Assigned(Frame.Surface) then
          Frame.Surface.Materialize(Frame.Pixels, Frame.Stride);
        PresentedAccelerated := FRemoteSessionForm.SetVideoPixels(Frame.Pixels,
          Frame.Width, Frame.Height, Frame.Stride,
          'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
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
          'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
          False)
      else if Assigned(FRemoteSessionForm) then
        { The session window opens on its own now, so this is the narrow case
          of a frame arriving before it is up: show it and bring the window
          with it. }
        FRemoteSessionForm.SetVideoImage(IntfImage,
          'Remote session active - F11 full screen; Ctrl+Alt+Shift+F12 emergency stop',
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

end.
