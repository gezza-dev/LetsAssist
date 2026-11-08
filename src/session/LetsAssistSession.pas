unit LetsAssistSession;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  LetsAssistDisplayResolutionProtocol,
  LetsAssistAuthContext,
  LetsAssistAuthenticationThrottle,
  LetsAssistCrypto,
  LetsAssistCursorProtocol,
  LetsAssistEndpoint,
  LetsAssistHeartbeat,
  LetsAssistInputProtocol,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistRemoteInputIntf,
  LetsAssistTransportIntf,
  LetsAssistVideoProtocol,
  SysUtils;

const
  SESSION_PASSWORD_WAIT_TIMEOUT_MS = 120000;
  SESSION_AUTHENTICATION_TIMEOUT_MS = 30000;

type
  TSessionState = (
    ssIdle,
    ssListening,
    ssConnecting,
    ssNegotiating,
    { The peer answered, agreed a protocol version and a codec, and sent its
      authentication nonce. It is therefore demonstrably there and listening -
      which is the moment, and the earliest one, at which asking a human for
      the temporary password is meaningful. Reached only by an assistant that
      connected without one. }
    ssAwaitingPassword,
    ssAuthenticating,
    ssAwaitingConsent,
    ssReady,
    ssDisconnecting,
    ssFailed
  );

  ILetsAssistSessionObserver = interface
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure SessionClipboardTextReceived(const AText: UTF8String);
    { A batch of the assisted machine's log lines, each already carrying its
      own timestamp and level. Arrives only at the technician's end. }
    procedure SessionLogLinesReceived(const ALines: UTF8String);
    procedure SessionRemoteCursorStateReceived(
      const AState: TRemoteCursorState);
    procedure SessionVideoReceiverFeedbackReceived(
      const AFeedback: TVideoReceiverFeedback);
    procedure SessionVideoSenderActivityReceived(
      const AActivity: TVideoSenderActivity);
  end;

  TFileMessageEvent = procedure(const AMessage: UTF8String) of object;
  TSessionController = class(TObject, ILetsAssistTransportObserver)
  private
    FOnVideoCodecMessage: TFileMessageEvent;
    FEncodeProfiles, FDecodeProfiles: TVideoCodecProfiles;
    FPreferH264: Boolean;
    FActiveCodecProfile: TVideoCodecProfile;
    FOnScreenResolutionMessage: TFileMessageEvent;
    FScreenResolutionReceiveSupported: Boolean;
    FOnVideoQualityMessage: TFileMessageEvent;
    FOnWallpaperMessage: TFileMessageEvent;
    FWallpaperReceiveSupported: Boolean;
    FOnFileMessage: TFileMessageEvent;
    FDecoder: TProtocolDecoder;
    FAuthenticationContext: TBytes;
    FPasswordWaitDeadline: QWord;
    FAuthenticationDeadline: QWord;
    FAuthenticationThrottle: TAuthenticationThrottle;
    FClientLogin: TOpaqueClientLogin;
    FConsentRequestReceived: Boolean;
    FControlGranted: Boolean;
    FRemoteControlSuspended: Boolean;
    FControlRequestReceived: Boolean;
    FControlRequestSent: Boolean;
    FCrypto: TOpaqueCryptoLibrary;
    FLogger: ILogger;
    FInputInjector: IRemoteInputInjector;
    FInputSequenceValidator: TInputSequenceValidator;
    FHeartbeat: THeartbeatTracker;
    FHeartbeatSentTick: QWord;
    FLocalCapabilities: TSessionCapabilities;
    FCapabilityMask: TSessionCapabilities;
    FDiagnosticLogSharingEnabled: Boolean;
    FHevcEncode, FHevcDecode: Boolean;
    FLocalVideoReceiveReady: Boolean;
    FLocalNonce: TBytes;
    FLocalName: UTF8String;
    FNextInputSequence: QWord;
    FObserver: ILetsAssistSessionObserver;
    FPeerCapabilities: TSessionCapabilities;
    FLastSentCursorImage:QWord;
    FLastReceivedCursor:TRemoteCursorState;
    FPeerVersion: TProtocolVersion;
    FPeerCapabilitiesReceived: Boolean;
    FPeerHelloReceived: Boolean;
    FPeerName: UTF8String;
    FPeerNonce: TBytes;
    FPeerNonceReceived: Boolean;
    FPeerVersionReceived: Boolean;
    FPeerVideoReceiveReady: Boolean;
    FRole: TAuthenticationRole;
    FReceiverAuthenticationCompleted: Boolean;
    FReceiverAttemptRecorded: Boolean;
    FServer: TOpaqueServer;
    FServerLogin: TOpaqueServerLogin;
    FSessionKey: TBytes;
    FState: TSessionState;
    FAwaitingTemporaryPassword: Boolean;
    FTemporaryPassword: TBytes;
    FTransport: ILetsAssistTransport;
    FDiagnosticTransport: ILetsAssistDiagnosticTransport;
    FFileTransport: ILetsAssistFileTransport;
    FVideoTransport: ILetsAssistVideoTransport;
    procedure FilePacketReceived(const Packet: UTF8String);
    procedure AuthenticationFailed(const ADetail: string);
    function CodeBytes(const ACode: string): TBytes;
    function DetermineLocalCapabilities: TSessionCapabilities;
    procedure DisableInputInjector;
    procedure HandleFrame(const AFrame: TProtocolFrame);
    procedure NotifyMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure RecordIncompleteReceiverAuthentication;
    procedure ResetAuthentication;
    procedure SetReady;
    procedure SetState(AState: TSessionState; const ADetail: string);
    procedure StartAssistantLogin;
    procedure StartNegotiation;
    procedure TryStartAuthentication;
  public
    constructor Create(ATransport: ILetsAssistTransport; ALogger: ILogger;
      const ALocalName: UTF8String; ACrypto: TOpaqueCryptoLibrary;
      AVideoTransport: ILetsAssistVideoTransport = nil;
      AInputInjector: IRemoteInputInjector = nil;
      ADiagnosticTransport: ILetsAssistDiagnosticTransport = nil;
      AHevcEncode: Boolean = False; AHevcDecode: Boolean = False;
      AFileTransport: ILetsAssistFileTransport = nil;
      ACapabilityMask: TSessionCapabilities = High(QWord));
    destructor Destroy; override;
    procedure SetObserver(AObserver: ILetsAssistSessionObserver);
    procedure Listen(APort: Word; const ATemporaryPassword: string);
    procedure StopListening;
    procedure Connect(const AHost: string; APort: Word);
    procedure SupplyTemporaryPassword(const ATemporaryPassword: string);
    function AwaitingTemporaryPassword: Boolean;
    { The name the peer announced in its HELLO, so a person can see which
      machine they are about to authenticate against. }
    function PeerName: UTF8String;
    procedure Ping(ANonce: QWord);
    function CheckHeartbeatTimeout(ANowTick: QWord): Boolean;
    function CheckAuthenticationTimeout(ANowTick: QWord): Boolean;
    procedure Disconnect(const AReason: UTF8String);
    procedure DenyConsent(const AReason: UTF8String);
    procedure GrantConsent;
    procedure RequestControl;
    procedure GrantControl;
    procedure DenyControl(const AReason: UTF8String);
    procedure RevokeControl(const AReason: UTF8String);
    function ToggleRemoteControlSuspension: Boolean;
    function IsRemoteControlSuspended: Boolean;
    procedure SendRemoteInput(const AEvent: TRemoteInputEvent);
    function CanExchangeClipboard:Boolean;
    procedure SendClipboardText(const AText: UTF8String);
    { One batch of this machine's log for the other end. Returns whether it
      went; never raises, because it is driven by a timer and a diagnostic
      must not be able to spoil the session it is describing. }
    function SendLogLines(const ALines: UTF8String): Boolean;
    function CanSendLogLines: Boolean;
    procedure ConfigureCodecSelection(const EncodeProfiles, DecodeProfiles: TVideoCodecProfiles; PreferH264: Boolean);
    function CodecSelectionNegotiated: Boolean;
    function AvailableCodecProfiles: TVideoCodecProfiles;
    function InitialCodecProfile: TVideoCodecProfile;
    procedure ConfirmCodecProfile(Profile: TVideoCodecProfile);
    function SendVideoCodecMessage(const Message: UTF8String): Boolean;
    property OnVideoCodecMessage: TFileMessageEvent read FOnVideoCodecMessage write FOnVideoCodecMessage;
    function ValidScreenResolutionDirection(const Frame:TProtocolFrame):Boolean;
    function ScreenResolutionNegotiated: Boolean;
    function SendScreenResolutionMessage(const Message: UTF8String): Boolean;
    property OnScreenResolutionMessage: TFileMessageEvent read FOnScreenResolutionMessage write FOnScreenResolutionMessage;
    property ScreenResolutionReceiveSupported: Boolean read FScreenResolutionReceiveSupported write FScreenResolutionReceiveSupported;
    function VideoQualityNegotiated: Boolean;
    function SendVideoQualityMessage(const AMessage: UTF8String): Boolean;
    property OnVideoQualityMessage: TFileMessageEvent read FOnVideoQualityMessage write FOnVideoQualityMessage;
    { Set before a session starts: a viewer may support the command without
      having a local desktop backend. Defaults to True for existing Windows. }
    property WallpaperReceiveSupported: Boolean read FWallpaperReceiveSupported write FWallpaperReceiveSupported;
    function WallpaperNegotiated: Boolean;
    function SendWallpaperMessage(const AMessage: UTF8String): Boolean;
    property OnWallpaperMessage: TFileMessageEvent read FOnWallpaperMessage write FOnWallpaperMessage;
    function FilesNegotiated: Boolean;
    function SendFileMessage(const AMessage: UTF8String): Boolean;
    property OnFileMessage: TFileMessageEvent read FOnFileMessage write FOnFileMessage;
    function DiagnosticLogsNegotiated: Boolean;
    property DiagnosticLogSharingEnabled: Boolean read FDiagnosticLogSharingEnabled write FDiagnosticLogSharingEnabled;
    procedure SendRemoteCursorState(const AState: TRemoteCursorState);
    procedure SendVideoReceiverFeedback(
      const AFeedback: TVideoReceiverFeedback);
    procedure SendVideoSenderActivity(const AActivity: TVideoSenderActivity);
    function CanSendVideoSenderActivity: Boolean;
    procedure AnnounceVideoReceiveReady;
    procedure RequestVideoKeyFrame;
    procedure SetVideoObserver(AObserver: ILetsAssistVideoTransportObserver);
    procedure StartVideoSend;
    procedure SendVideo(const AData: TBytes);
    procedure FinishVideoSend;
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoTransportSendStatistics: TVideoTransportSendStatistics;
    function CanSendVideo: Boolean;
    function CanSendVideoReceiverFeedback: Boolean;
    function CanStartVideoSend: Boolean;
    function CanGrantConsent: Boolean;
    function CanGrantControl: Boolean;
    function CanRequestControl: Boolean;
    function CanReceiveRemoteInput: Boolean;
    function CanSendRemoteInput: Boolean;
    function AuthenticationFailureCount: Cardinal;
    function AuthenticationRetryDelayMs: QWord;
    function IsControlRequestPending: Boolean;
    function LocalCapabilities: TSessionCapabilities;
    function PeerCapabilities: TSessionCapabilities;
    function State: TSessionState;
    { The negotiated peer version, available once PROTOCOL_VERSION has been
      received. Features that only newer builds have are gated by capabilities
      rather than by this, but it belongs in diagnostics. }
    function PeerProtocolVersion: TProtocolVersion;
    { The codec both peers advertised, valid once capabilities have been
      exchanged. Video must not start on a session that agreed on none. }
    function NegotiatedVideoCodec: TNegotiatedVideoCodec;
    procedure TransportStateChanged(AState: TTransportState;
      const ADetail: string);
    procedure TransportDataReceived(const AData: TBytes);
  end;

{ True when a state event reporting an idle session is the session actually
  ending, rather than one that has already been overtaken.

  Connecting stops whatever the transport was doing first - a listener the
  operator abandoned in order to connect, or a session being replaced - and
  the transport reports that as idle. The event reaches the user interface
  after the operator's request has already moved the session on, so acting on
  it undoes the request. Compare the event against where the session is now. }
{ Whether the application should put its listener back now.

  Listening is the resting state, not something that happens once at launch.
  A session that ended used to leave the assisted machine unreachable until it
  was restarted: it had been listening, it stopped in order to hold the
  session, and nothing ever asked it to start again. It stays stopped only
  while the operator has stopped it deliberately, or while an authentication
  retry delay is still running. }
function ShouldResumeListening(AAutomatic: Boolean; AState: TSessionState;
  ARetryDelayMilliseconds: QWord): Boolean;

function SessionIdleIsFinal(AEventState,
  ACurrentState: TSessionState): Boolean;

function SessionStateName(AState: TSessionState): string;

implementation

uses LetsAssistProxy;

constructor TSessionController.Create(ATransport: ILetsAssistTransport;
  ALogger: ILogger; const ALocalName: UTF8String;
  ACrypto: TOpaqueCryptoLibrary; AVideoTransport: ILetsAssistVideoTransport;
  AInputInjector: IRemoteInputInjector;
  ADiagnosticTransport: ILetsAssistDiagnosticTransport;
  AHevcEncode: Boolean; AHevcDecode: Boolean; AFileTransport: ILetsAssistFileTransport;
  ACapabilityMask: TSessionCapabilities);
begin
  inherited Create;
  if not Assigned(ATransport) then
    raise EArgumentNilException.Create('Transport is required');
  FCapabilityMask := ACapabilityMask;
  FWallpaperReceiveSupported := True;
  FTransport := ATransport;
  FFileTransport := AFileTransport;
  if Assigned(FFileTransport) then FFileTransport.SetFileHandler(@FilePacketReceived);
  FHevcEncode:=AHevcEncode;FHevcDecode:=AHevcDecode;
  FDiagnosticTransport := ADiagnosticTransport;
  FVideoTransport := AVideoTransport;
  FInputInjector := AInputInjector;
  if not Assigned(ACrypto) then
    raise EArgumentNilException.Create('OPAQUE crypto provider is required');
  FCrypto := ACrypto;
  FAuthenticationThrottle := TAuthenticationThrottle.Create;
  FHeartbeat := THeartbeatTracker.Create;
  FLogger := ALogger;
  FLocalName := ALocalName;
  FDecoder := TProtocolDecoder.Create;
  FInputSequenceValidator := TInputSequenceValidator.Create;
  FState := ssIdle;
  FTransport.SetObserver(Self);
end;

destructor TSessionController.Destroy;
begin
  if Assigned(FFileTransport) then FFileTransport.SetFileHandler(nil);
  if Assigned(FVideoTransport) then
    FVideoTransport.ResetVideo;
  FTransport.SetObserver(nil);
  FTransport.Stop;
  ResetAuthentication;
  FHeartbeat.Free;
  FAuthenticationThrottle.Free;
  FInputSequenceValidator.Free;
  FDecoder.Free;
  inherited Destroy;
end;

function TSessionController.CodeBytes(const ACode: string): TBytes;
var
  Normalized: UTF8String;
begin
  Result := nil;
  Normalized := UTF8String(NormalizeTemporaryPassword(ACode));
  SetLength(Result, Length(Normalized));
  if Length(Normalized) > 0 then
    Move(Normalized[1], Result[0], Length(Normalized));
end;

function TSessionController.DetermineLocalCapabilities: TSessionCapabilities;
begin
  Result := LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or LETSASSIST_CAPABILITY_PROXY_STATUS or
    LETSASSIST_CAPABILITY_CURSOR_IMAGES;
  if ProxyConfigured then Result:=Result or LETSASSIST_CAPABILITY_PROXY_ENABLED;
  if Assigned(FOnScreenResolutionMessage) and ((FRole=arAssistant) or FScreenResolutionReceiveSupported) then
    Result:=Result or LETSASSIST_CAPABILITY_SCREEN_RESOLUTION;
  if Assigned(FOnVideoQualityMessage) then Result := Result or LETSASSIST_CAPABILITY_VIDEO_QUALITY;
  if Assigned(FOnWallpaperMessage) and ((FRole=arAssistant) or FWallpaperReceiveSupported) then
    Result := Result or LETSASSIST_CAPABILITY_DESKTOP_WALLPAPER;
  if Assigned(FOnFileMessage) and Assigned(FFileTransport) then
    Result := Result or LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED;
  { Only the receiver opts in. The assistant always supports collection. }
  if (FRole = arAssistant) or FDiagnosticLogSharingEnabled then
    Result := Result or LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION;
  if Assigned(FVideoTransport) and (((FRole=arReceiver) and FHevcEncode) or
    ((FRole<>arReceiver) and FHevcDecode)) then
    Result:=Result or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC;
  if Assigned(FOnVideoCodecMessage) and Assigned(FVideoTransport) then begin
    if FRole=arReceiver then
      Result:=Result or CodecProfileCapabilities(FEncodeProfiles)
    else Result:=Result or CodecProfileCapabilities(FDecodeProfiles);
    if ((FRole=arReceiver) and (FEncodeProfiles<>[])) or
       ((FRole<>arReceiver) and (FDecodeProfiles<>[])) then
      Result:=Result or LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION;
  end;
  if FPreferH264 then begin
    Result:=Result or LETSASSIST_CAPABILITY_VIDEO_PREFER_H264;
    { Older peers always prefer legacy HEVC. Withhold it, retaining the extended
      HEVC catalog for updated peers and an explicit menu override. }
    Result:=Result and not LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC;
  end;
  if FRole = arReceiver then
  begin
    if Assigned(FVideoTransport) then
      Result := Result or LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
        LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND or
        LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or
        LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
        LETSASSIST_CAPABILITY_VIDEO_CODEC_H264;
    if Assigned(FInputInjector) then
      Result := Result or LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE;
  end
  else
  begin
    if Assigned(FVideoTransport) then
      Result := Result or LETSASSIST_CAPABILITY_SCREEN_VIEW or
        LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE or
        LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or
        LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
        LETSASSIST_CAPABILITY_VIDEO_CODEC_H264;
    Result := Result or LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND;
  end;
end;

procedure TSessionController.ResetAuthentication;
begin
  FPasswordWaitDeadline := 0;
  FAuthenticationDeadline := 0;
  FActiveCodecProfile:=vcpNone;
  FAwaitingTemporaryPassword := False;
  FHeartbeat.Reset;
  DisableInputInjector;
  FInputSequenceValidator.Reset;
  FNextInputSequence := 0;
  if Assigned(FVideoTransport) then
    FVideoTransport.ResetVideo;
  FClientLogin.Free;
  FClientLogin := nil;
  FServerLogin.Free;
  FServerLogin := nil;
  FServer.Free;
  FServer := nil;
  SecureClearBytes(FTemporaryPassword);
  SecureClearBytes(FSessionKey);
  SecureClearBytes(FAuthenticationContext);
  SecureClearBytes(FLocalNonce);
  SecureClearBytes(FPeerNonce);
  FLocalCapabilities := 0;
  FLocalVideoReceiveReady := False;
  FPeerCapabilities := 0;
  FLastSentCursorImage:=0;
  FLastReceivedCursor:=Default(TRemoteCursorState);
  FPeerVersion := Default(TProtocolVersion);
  FPeerCapabilitiesReceived := False;
  FPeerHelloReceived := False;
  FPeerVersionReceived := False;
  FPeerNonceReceived := False;
  FPeerVideoReceiveReady := False;
  FPeerName := '';
  FConsentRequestReceived := False;
  FRemoteControlSuspended := False;
  FControlGranted := False;
  FControlRequestReceived := False;
  FControlRequestSent := False;
  FReceiverAuthenticationCompleted := False;
  FReceiverAttemptRecorded := False;
end;

procedure TSessionController.RecordIncompleteReceiverAuthentication;
var
  RetryDelayMs: QWord;
begin
  if (FRole <> arReceiver) or FReceiverAuthenticationCompleted or
    FReceiverAttemptRecorded then
    Exit;
  FAuthenticationThrottle.RecordFailure(GetTickCount64);
  FReceiverAttemptRecorded := True;
  RetryDelayMs := FAuthenticationThrottle.RemainingDelayMs(GetTickCount64);
  if Assigned(FLogger) then
    FLogger.Log(llWarning, Format(
      'Incomplete authentication attempt; receiver retry delayed by %d ms',
      [RetryDelayMs]));
end;

procedure TSessionController.DisableInputInjector;
begin
  if not Assigned(FInputInjector) then
    Exit;
  try
    FInputInjector.SetEnabled(False);
  except
    on E: Exception do
      if Assigned(FLogger) then
        FLogger.Log(llError, 'Remote input disable failed');
  end;
end;

procedure TSessionController.SetVideoObserver(
  AObserver: ILetsAssistVideoTransportObserver);
begin
  if not Assigned(FVideoTransport) then
    raise Exception.Create('Video transport is not available');
  if not Assigned(AObserver) then
  begin
    FVideoTransport.SetVideoObserver(nil);
    Exit;
  end;
  if (FState <> ssReady) or (FRole <> arAssistant) or
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0) or
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0) then
    raise Exception.Create(
      'Video receive requires negotiated support and a ready assistant session');
  FVideoTransport.SetVideoObserver(AObserver);
end;

procedure TSessionController.StartVideoSend;
begin
  if not CanSendVideo then
    raise Exception.Create(
      'Video send requires negotiated support and receiver readiness');
  FVideoTransport.OpenVideoSend;
end;

procedure TSessionController.SendVideo(const AData: TBytes);

var Sequence, Timestamp, Started, Finished: QWord; Traced: Boolean;

begin
  if not CanSendVideo then
    raise Exception.Create(
      'Video send requires negotiated support and receiver readiness');

  Sequence := 0; Timestamp := 0;
  Traced := Assigned(FLogger) and TryReadVideoFrameTrace(AData, Sequence, Timestamp);
  Traced := Traced and ((Sequence <= 4) or (Sequence mod 30 = 0));
  Started := GetTickCount64;

  FVideoTransport.SendVideo(AData);

  Finished := GetTickCount64;
  if Traced then
    FLogger.Log(llInfo, Format('Video transport: wire_seq=%d pts=%d submit_tick_ms=%d queued_tick_ms=%d bytes=%d; transport accepted, not peer presentation; tick clock differs from native microsecond clock',
      [Sequence, Timestamp, Started, Finished, Length(AData)]));

end;

procedure TSessionController.FinishVideoSend;
begin
  if not CanSendVideo then
    raise Exception.Create(
      'Video send requires negotiated support and receiver readiness');
  FVideoTransport.FinishVideoSend;
end;

function TSessionController.VideoSendClosed: Boolean;
begin
  Result := Assigned(FVideoTransport) and FVideoTransport.VideoSendClosed;
end;

function TSessionController.PendingVideoBytes: QWord;
begin
  if not Assigned(FVideoTransport) then
    Exit(0);
  Result := FVideoTransport.PendingVideoBytes;
end;

function TSessionController.VideoTransportSendStatistics:
  TVideoTransportSendStatistics;
begin
  Result := Default(TVideoTransportSendStatistics);
  Result.TimestampMilliseconds := GetTickCount64;
  if Assigned(FVideoTransport) then
    Result := FVideoTransport.VideoSendStatistics;
end;

function TSessionController.CanSendVideo: Boolean;
begin
  { Sending video to a peer that shares no codec would produce a stream it
    cannot decode, so the agreed codec is a precondition alongside the roles
    and the screen capabilities. }
  Result := Assigned(FVideoTransport) and (FState = ssReady) and
    (FRole = arReceiver) and FPeerVideoReceiveReady and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) <> 0) and
    (NegotiatedVideoCodec <> nvcNone);
end;

function TSessionController.CanSendVideoReceiverFeedback: Boolean;
begin
  Result := (FRole = arAssistant) and (FState = ssReady) and
    FLocalVideoReceiveReady and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE) <> 0);
end;

function TSessionController.CanStartVideoSend: Boolean;
begin
  Result := CanSendVideo;
end;

function TSessionController.CanSendVideoSenderActivity: Boolean;
begin
  Result := CanSendVideo and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY) <> 0);
end;

procedure TSessionController.SendVideoSenderActivity(
  const AActivity: TVideoSenderActivity);
begin
  if not CanSendVideoSenderActivity then
    raise EProtocolError.Create('Video sender activity is not negotiated');
  FTransport.Send(EncodeVideoSenderActivity(AActivity));
end;

procedure TSessionController.AuthenticationFailed(const ADetail: string);
begin
  RecordIncompleteReceiverAuthentication;
  SecureClearBytes(FTemporaryPassword);
  SecureClearBytes(FSessionKey);
  SetState(ssFailed, ADetail);
  FTransport.Disconnect;
end;

procedure TSessionController.SetObserver(AObserver: ILetsAssistSessionObserver);
begin
  FObserver := AObserver;
end;

procedure TSessionController.SetState(AState: TSessionState;
  const ADetail: string);
begin
  if not (AState in [ssNegotiating, ssAwaitingPassword, ssAuthenticating]) then
  begin
    FPasswordWaitDeadline := 0;
    FAuthenticationDeadline := 0;
  end;
  if (FState = ssReady) and (AState <> ssReady) then
  begin
    FHeartbeat.Reset;
    FControlGranted := False;
    FControlRequestReceived := False;
    FControlRequestSent := False;
    DisableInputInjector;
  end;
  FState := AState;
  if Assigned(FLogger) then
    FLogger.Log(llInfo, SessionStateName(AState) + ': ' + ADetail);
  if Assigned(FObserver) then
    FObserver.SessionStateChanged(AState, ADetail);
end;

procedure TSessionController.NotifyMessage(AMessageType: TMessageType;
  const ADetail: string);
begin
  if Assigned(FLogger) then
    FLogger.Log(llDebug, MessageTypeName(AMessageType) + ': ' + ADetail);
  if Assigned(FObserver) then
    FObserver.SessionMessage(AMessageType, ADetail);
end;

procedure TSessionController.Listen(APort: Word;
  const ATemporaryPassword: string);
var
  Identity: TBytes;
  RetryDelayMs: QWord;
begin
  RetryDelayMs := AuthenticationRetryDelayMs;
  if RetryDelayMs > 0 then
    raise EAuthenticationThrottled.CreateFmt(
      'Authentication retry delayed for %d more second(s)',
      [(RetryDelayMs + 999) div 1000]);
  ResetAuthentication;
  FDecoder.Clear;
  FRole := arReceiver;
  FTemporaryPassword := CodeBytes(ATemporaryPassword);
  Identity := OpaqueServerIdentityBytes;
  try
    FServer := FCrypto.CreateServer(FTemporaryPassword, Identity);
  finally
    SecureClearBytes(Identity);
    SecureClearBytes(FTemporaryPassword);
  end;
  SetState(ssListening, Format('UDP port %d', [APort]));
  FTransport.StartListener(APort);
end;

procedure TSessionController.StopListening;
begin
  if FState <> ssListening then
    raise Exception.Create('The session is not listening');
  FTransport.Stop;
end;

{ The password is deliberately not a parameter. An assistant cannot know
  whether the address it was given is even answering until the connection is
  up and the peer has identified itself, so demanding the password first asks
  the operator to type a secret against nothing. It is supplied later through
  SupplyTemporaryPassword, once the session reports ssAwaitingPassword. }
procedure TSessionController.Connect(const AHost: string; APort: Word);
begin
  ResetAuthentication;
  FDecoder.Clear;
  FRole := arAssistant;
  SecureClearBytes(FTemporaryPassword);
  FTemporaryPassword := nil;
  FAwaitingTemporaryPassword := False;
  SetState(ssConnecting, FormatRemoteEndpoint(AHost, APort));
  FTransport.Connect(AHost, APort);
end;

{ Hands over the secret the operator typed and resumes authentication from
  exactly where it paused. }
procedure TSessionController.SupplyTemporaryPassword(
  const ATemporaryPassword: string);
begin
  if FRole <> arAssistant then
    raise Exception.Create(
      'Only an assistant supplies a temporary password');
  if not AwaitingTemporaryPassword then
    raise Exception.Create(
      'The session is not waiting for a temporary password');
  if ATemporaryPassword = '' then
    raise Exception.Create('The temporary password is empty');
  FAwaitingTemporaryPassword := False;
  SecureClearBytes(FTemporaryPassword);
  FTemporaryPassword := CodeBytes(ATemporaryPassword);
  StartAssistantLogin;
end;

function TSessionController.AwaitingTemporaryPassword: Boolean;
begin
  Result := FAwaitingTemporaryPassword and (FRole=arAssistant) and
    (FState=ssAwaitingPassword);
end;

function TSessionController.PeerName: UTF8String;
begin
  Result := FPeerName;
end;

{ The local nonce and the capability set are built here, immediately before
  they are sent, and not when the session was asked to listen or connect.

  Stopping a listener to make room for an outgoing connection is asynchronous,
  and the transport reports the stop as an idle state. That idle resets the
  session - which is right when a session ends, and wrong when it belongs to a
  listener the operator has just abandoned in order to connect. Prepared in
  Connect, the nonce and capabilities were wiped by that late idle, and the
  peer was told this build has no capabilities at all and sent no nonce, so
  negotiation could not finish. It depended on the order two threads happened
  to run in, which is why the first attempt failed and the second succeeded.

  Nothing can arrive between building them and sending them here. }
procedure TSessionController.StartNegotiation;
begin
  { QUIC keepalive detects an unreachable peer, but must not let an idle,
    unauthenticated connection reserve the receiver indefinitely. }
  FPasswordWaitDeadline := GetTickCount64 + SESSION_PASSWORD_WAIT_TIMEOUT_MS;
  FAuthenticationDeadline := 0;
  FLocalCapabilities := DetermineLocalCapabilities and FCapabilityMask;
  SecureClearBytes(FLocalNonce);
  FLocalNonce := FCrypto.RandomBytes(LETSASSIST_AUTH_NONCE_SIZE);
  SetState(ssNegotiating,
    'Exchanging protocol identity, capabilities, and authentication nonce');
  FTransport.Send(EncodeTextMessage(mtHello, FLocalName));
  FTransport.Send(EncodeProtocolVersion);
  FTransport.Send(EncodeSessionCapabilities(FLocalCapabilities));
  FTransport.Send(EncodeAuthenticationMessage(mtAuthNonce, FLocalNonce));
  TryStartAuthentication;
end;

procedure TSessionController.TryStartAuthentication;
var
  CertificateBinding: TBytes;
  Request: TBytes;
  ServerIdentity: TBytes;
begin
  if not (FPeerHelloReceived and FPeerVersionReceived and
    FPeerCapabilitiesReceived and FPeerNonceReceived) then
    Exit;
  if Length(FAuthenticationContext) > 0 then
    Exit;
  CertificateBinding := FTransport.AuthenticationChannelBinding;
  try
    FAuthenticationContext := BuildAuthenticationContext(FRole, FLocalName,
      FPeerName, FLocalNonce, FPeerNonce, CertificateBinding,
      FLocalCapabilities, FPeerCapabilities,
      LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINOR,
      LETSASSIST_PROTOCOL_PATCH,
      FPeerVersion.Major, FPeerVersion.Minor, FPeerVersion.Patch);
  finally
    SecureClearBytes(CertificateBinding);
  end;
  if FRole <> arAssistant then
  begin
    SetState(ssAuthenticating, 'Authenticating the temporary password');
    Exit;
  end;
  { Everything the authentication transcript binds is now settled: both names,
    both nonces, both capability sets, both versions and the TLS channel. The
    peer has proved it is listening and speaks this protocol, so this is where
    an operator can sensibly be asked for the password - and where the wait
    costs nothing, because no further exchange can precede it. }
  if Length(FTemporaryPassword) = 0 then
  begin
    FAwaitingTemporaryPassword := True;
    SetState(ssAwaitingPassword,
      'Waiting for the temporary password of ' + string(FPeerName));
    Exit;
  end;
  StartAssistantLogin;
end;

procedure TSessionController.StartAssistantLogin;
var
  Request: TBytes;
  ServerIdentity: TBytes;
begin
  Request := nil;
  { Arm before sending: transports can synchronously deliver the response. }
  FAuthenticationDeadline := GetTickCount64 + SESSION_AUTHENTICATION_TIMEOUT_MS;
  SetState(ssAuthenticating, 'Authenticating the temporary password');
  ServerIdentity := OpaqueServerIdentityBytes;
  try
    FClientLogin := FCrypto.StartClientLogin(FTemporaryPassword,
      ServerIdentity, FAuthenticationContext, Request);
    SecureClearBytes(FTemporaryPassword);
    FTransport.Send(EncodeAuthenticationMessage(
      mtOpaqueCredentialRequest, Request));
    SecureClearBytes(Request);
  finally
    SecureClearBytes(ServerIdentity);
  end;
end;

procedure TSessionController.SetReady;
begin
  if Length(FSessionKey) <> LETSASSIST_SESSION_KEY_SIZE then
    raise ELetsAssistCrypto.Create('Authenticated session key is unavailable');
  FHeartbeat.Reset;
  SetState(ssReady,
    'Protocol negotiation, authentication, and local consent complete');
end;

procedure TSessionController.Ping(ANonce: QWord);
begin
  if FState <> ssReady then
    raise Exception.Create('The session is not ready');
  if not FHeartbeat.StartPing(ANonce, GetTickCount64) then
    Exit;
  FHeartbeatSentTick := GetTickCount64;
  if Assigned(FLogger) then
    FLogger.Log(llInfo, Format('Heartbeat tx ping: nonce %d, deadline in 15000 ms', [ANonce]));
  NotifyMessage(mtPing, UIntToStr(ANonce));
  FTransport.Send(EncodeNonceMessage(mtPing, ANonce));
end;

function TSessionController.CheckHeartbeatTimeout(ANowTick: QWord): Boolean;
begin
  Result := (FState = ssReady) and FHeartbeat.HasTimedOut(ANowTick);
  if not Result then
    Exit;
  SetState(ssDisconnecting, 'Heartbeat timeout: peer did not respond');
  FTransport.Disconnect;
end;

function TSessionController.CheckAuthenticationTimeout(ANowTick: QWord): Boolean;
var
  Detail: string;
begin
  Result := False;
  if not (FState in [ssNegotiating, ssAwaitingPassword, ssAuthenticating]) then
    Exit;
  if FAuthenticationDeadline <> 0 then
  begin
    if ANowTick < FAuthenticationDeadline then Exit;
    Detail := 'Authentication timeout: peer did not complete OPAQUE';
  end
  else
  begin
    if (FPasswordWaitDeadline = 0) or (ANowTick < FPasswordWaitDeadline) then Exit;
    Detail := 'Authentication timeout: temporary password wait expired';
  end;
  Result := True;
  SetState(ssDisconnecting, Detail);
  { Do not enqueue a final application message behind a stalled send. QUIC
    shutdown is independent of the authentication stream's ACK progress. }
  FTransport.Disconnect;
end;

procedure TSessionController.Disconnect(const AReason: UTF8String);
begin
  if FState in [ssIdle, ssListening, ssDisconnecting] then Exit;
  if Assigned(FLogger) then FLogger.Log(llInfo,'Local session disconnect reason: '+string(AReason));
  if FState in [ssNegotiating, ssAuthenticating, ssAwaitingConsent,
    ssReady] then
  begin
    { The transport owns the transition: it serializes this request with
      shutdown callbacks. Setting session state here could overwrite Idle. }
    FTransport.SendFinal(EncodeTextMessage(mtDisconnect, AReason));
  end
  else
    FTransport.Disconnect;
end;

function TSessionController.CanGrantConsent: Boolean;
begin
  Result := (FRole = arReceiver) and (FState = ssAwaitingConsent) and
    FConsentRequestReceived;
end;

procedure TSessionController.GrantConsent;
begin
  if not CanGrantConsent then
    raise Exception.Create('No authenticated consent request is pending');
  SetReady;
  NotifyMessage(mtConsentGranted, 'Local user accepted the session');
  FTransport.Send(EncodeConsentMessage(mtConsentGranted));
end;

procedure TSessionController.DenyConsent(const AReason: UTF8String);
begin
  if not CanGrantConsent then
    raise Exception.Create('No authenticated consent request is pending');
  NotifyMessage(mtConsentDenied, 'Local user rejected the session');
  SetState(ssDisconnecting, 'Local user rejected the session');
  FTransport.SendFinal(EncodeConsentMessage(mtConsentDenied, AReason));
end;

procedure TSessionController.RequestControl;
begin
  if not CanRequestControl then
    raise Exception.Create(
      'Remote control is unavailable, already granted, or pending');
  FControlRequestSent := True;
  NotifyMessage(mtControlRequest, 'Local assistant requested remote control');
  FTransport.Send(EncodeControlPermissionMessage(mtControlRequest));
end;

function TSessionController.CanGrantControl: Boolean;
begin
  Result := (FRole = arReceiver) and (FState = ssReady) and
    FControlRequestReceived and not FControlGranted and not FRemoteControlSuspended and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) <> 0);
end;

function TSessionController.CanRequestControl: Boolean;
begin
  Result := (FRole = arAssistant) and (FState = ssReady) and
    not FControlGranted and not FControlRequestSent and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) <> 0);
end;

function TSessionController.LocalCapabilities: TSessionCapabilities;
begin
  Result := FLocalCapabilities;
end;

function TSessionController.PeerCapabilities: TSessionCapabilities;
begin
  Result := FPeerCapabilities;
end;

function TSessionController.IsControlRequestPending: Boolean;
begin
  if FRole = arReceiver then
    Result := FControlRequestReceived
  else
    Result := FControlRequestSent;
end;

procedure TSessionController.GrantControl;
begin
  if not CanGrantControl then
    raise Exception.Create('No authenticated control request is pending');
  if not Assigned(FInputInjector) then
    raise Exception.Create('Remote input injector is not available');
  FInputInjector.SetEnabled(True);
  FControlRequestReceived := False;
  FControlGranted := True;
  NotifyMessage(mtControlGranted, 'Local user enabled remote control');
  FTransport.Send(EncodeControlPermissionMessage(mtControlGranted));
end;

procedure TSessionController.DenyControl(const AReason: UTF8String);
begin
  if not CanGrantControl then
    raise Exception.Create('No authenticated control request is pending');
  FControlRequestReceived := False;
  NotifyMessage(mtControlDenied, 'Local user denied remote control');
  FTransport.Send(EncodeControlPermissionMessage(mtControlDenied, AReason));
end;

function TSessionController.IsRemoteControlSuspended: Boolean;
begin
  Result := (FRole=arReceiver) and (FState=ssReady) and FControlGranted and
    FRemoteControlSuspended;
end;

function TSessionController.ToggleRemoteControlSuspension: Boolean;
begin
  Result:=False;
  { Only the assisted user's local action may reopen the input gate. Keep the
    authenticated grant and wire protocol unchanged, so existing assistants
    can resume without reconnecting or receiving an unsolicited grant. }
  if IsRemoteControlSuspended then begin
    if not Assigned(FInputInjector) then Exit;
    FInputInjector.SetEnabled(True);
    FRemoteControlSuspended:=False;
    Result:=True;
  end else if CanReceiveRemoteInput then begin
    FRemoteControlSuspended:=True;
    DisableInputInjector; { Also releases held keys and mouse buttons. }
    Result:=True;
  end;
end;

procedure TSessionController.RevokeControl(const AReason: UTF8String);
begin
  if (FState <> ssReady) or not FControlGranted then
    raise Exception.Create('Remote control is not enabled');
  FControlGranted := False;
  FRemoteControlSuspended := False;
  FControlRequestReceived := False;
  FControlRequestSent := False;
  DisableInputInjector;
  NotifyMessage(mtControlRevoked, 'Local endpoint disabled remote control');
  FTransport.Send(EncodeControlPermissionMessage(mtControlRevoked, AReason));
end;

procedure TSessionController.SendRemoteInput(const AEvent: TRemoteInputEvent);
var
  Data: TBytes;
  Event: TRemoteInputEvent;
begin
  if not CanSendRemoteInput then
    raise Exception.Create('Remote control permission is not active');
  Event := AEvent;
  Event.Sequence := FNextInputSequence;
  Data := EncodeRemoteInputEvent(Event);
  FTransport.Send(EncodeFrame(mtRemoteInputEvent, Data));
  Inc(FNextInputSequence);
end;

function TSessionController.CanExchangeClipboard:Boolean;
begin
  Result:=(FState=ssReady) and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_CLIPBOARD_TEXT)<>0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_CLIPBOARD_TEXT)<>0);
end;

procedure TSessionController.SendClipboardText(const AText: UTF8String);
var
  Data: TBytes;
begin
  if not CanExchangeClipboard then
    raise Exception.Create(
      'Clipboard text requires negotiated support and a ready session');
  Data := EncodeClipboardText(AText);
  FTransport.Send(Data);
  NotifyMessage(mtClipboardText, Format(
    'Local clipboard text sent (%d UTF-8 bytes)', [Length(AText)]));
end;

{ Sends one batch of this machine's log to the other end.

  Quietly refused rather than raised on when the session is not ready: this is
  called from a timer, not from anything a person did, and a diagnostic that
  threw at the moment a session was closing would be the one thing capable of
  spoiling the log it exists to produce. }
procedure TSessionController.FilePacketReceived(const Packet:UTF8String);
begin
  if FilesNegotiated and (Length(Packet)<=60000) and Assigned(FOnFileMessage) then FOnFileMessage(Packet);
end;
function ValidVideoQualityMessage(const S: UTF8String; Request: Boolean): Boolean;
begin
  if Request then Result := (S = 'quality') or (S = 'balanced') or (S = 'data-saver')
  else Result := (S = 'ok:quality') or (S = 'ok:balanced') or (S = 'ok:data-saver') or (S = 'error');
end;
procedure TSessionController.ConfigureCodecSelection(const EncodeProfiles, DecodeProfiles: TVideoCodecProfiles; PreferH264: Boolean);
begin
 if not (FState in [ssIdle,ssListening]) then raise EProtocolError.Create('Codec catalog cannot change in a session');
 FEncodeProfiles:=EncodeProfiles-[vcpNone,vcpHevcSoftware];FDecodeProfiles:=DecodeProfiles-[vcpNone];FPreferH264:=PreferH264;
end;
function TSessionController.CodecSelectionNegotiated: Boolean;
begin Result:=(FState=ssReady) and (AvailableCodecProfiles<>[]);end;
function TSessionController.AvailableCodecProfiles: TVideoCodecProfiles;
begin Result:=SessionCodecProfiles(FLocalCapabilities,FPeerCapabilities);end;
function TSessionController.InitialCodecProfile: TVideoCodecProfile;
begin Result:=DefaultCodecProfile(FLocalCapabilities,FPeerCapabilities);end;
procedure TSessionController.ConfirmCodecProfile(Profile: TVideoCodecProfile);
begin if CodecSelectionNegotiated and (Profile in AvailableCodecProfiles) then FActiveCodecProfile:=Profile;end;
function TSessionController.SendVideoCodecMessage(const Message: UTF8String): Boolean;
var Command:TCodecCommand;Revision:Cardinal;Profile:TVideoCodecProfile;
begin
 Result:=False;
 if not CodecSelectionNegotiated or not DecodeCodecCommand(Message,Command,Revision,Profile) then Exit;
 if ((FRole=arAssistant)<>(Command=ccRequest)) then Exit;
 try FTransport.Send(EncodeTextMessage(mtVideoCodec,Message));Result:=True;except Result:=False;end;
end;
function TSessionController.ValidScreenResolutionDirection(const Frame:TProtocolFrame):Boolean;
var M:TResolutionMessage;
begin
  Result:=False;
  if (Length(Frame.Payload)>MAX_RESOLUTION_MESSAGE) or
    not DecodeResolutionMessage(DecodeTextPayload(Frame),M) then Exit;
  if FRole=arReceiver then Result:=CanReceiveRemoteInput and (M.Command in [rcList,rcSet])
  else Result:=CanSendRemoteInput and (M.Command in [rcCatalog,rcError,rcLayout]);
end;
function TSessionController.ScreenResolutionNegotiated: Boolean;
begin
  Result:=(FState=ssReady) and
    ((FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_RESOLUTION)<>0);
end;
function TSessionController.SendScreenResolutionMessage(const Message: UTF8String): Boolean;
var M:TResolutionMessage;
begin
  Result:=False;
  if not ScreenResolutionNegotiated or not DecodeResolutionMessage(Message,M) then Exit;
  if FRole=arAssistant then begin
    if not CanSendRemoteInput or not (M.Command in [rcList,rcSet]) then Exit;
  end else if not CanReceiveRemoteInput or not (M.Command in [rcCatalog,rcError,rcLayout]) then Exit;
  try FTransport.Send(EncodeTextMessage(mtScreenResolution,Message));Result:=True;
  except on E:Exception do if Assigned(FLogger) then FLogger.Log(llWarning,'Screen resolution command failed: '+E.Message);end;
end;
function TSessionController.VideoQualityNegotiated: Boolean;
begin
  Result := (FState = ssReady) and
    ((FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_VIDEO_QUALITY) <> 0);
end;
function TSessionController.SendVideoQualityMessage(const AMessage: UTF8String): Boolean;
begin
  Result := False;
  if not VideoQualityNegotiated or not ValidVideoQualityMessage(AMessage, FRole = arAssistant) then Exit;
  try FTransport.Send(EncodeTextMessage(mtVideoQuality, AMessage)); Result := True;
  except Result := False; end;
end;
function TSessionController.WallpaperNegotiated: Boolean;
begin
  Result := (FState = ssReady) and
    ((FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_DESKTOP_WALLPAPER) <> 0);
end;
function TSessionController.SendWallpaperMessage(const AMessage: UTF8String): Boolean;
begin
  Result := False;
  if not WallpaperNegotiated then Exit;
  if FRole = arAssistant then
  begin
    if not CanSendRemoteInput or not ((AMessage = 'hide') or (AMessage = 'show')) then Exit;
  end
  else if not ((AMessage = 'hidden') or (AMessage = 'visible') or (AMessage = 'error')) then Exit;
  try FTransport.Send(EncodeTextMessage(mtDesktopWallpaper, AMessage)); Result := True;
  except Result := False; end;
end;
function TSessionController.FilesNegotiated: Boolean;
begin
  Result := (FState = ssReady) and
    ((FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED) <> 0);
end;

function TSessionController.SendFileMessage(const AMessage: UTF8String): Boolean;
begin
  Result := False;
  if not FilesNegotiated or not Assigned(FFileTransport) or
    (Length(AMessage) = 0) or (Length(AMessage) > 60000) then Exit;
  try
    Result := FFileTransport.TrySendFile(EncodeTextMessage(mtFileTransfer, AMessage));
  except
    Result := False;
  end;
end;

function TSessionController.SendLogLines(const ALines: UTF8String): Boolean;
begin
  Result := False;
  if not DiagnosticLogsNegotiated then Exit;
  if (Copy(ALines, 1, 5) = '@LA1|') and
    (((FLocalCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) = 0) or
     ((FPeerCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) = 0)) then Exit;
  { Also while disconnecting. The last thing an assisted machine has to say is
    written in the moments around a session closing, and the stream is usually
    still good for one more batch; if it is not, the attempt costs nothing,
    because every one of those lines is already in the local file. }
  if not (FState in [ssReady, ssDisconnecting]) or (Length(ALines) = 0) then
    Exit;
  try
    if Assigned(FDiagnosticTransport) then
    begin
      if FHeartbeat.Pending then Exit;
      Exit(FDiagnosticTransport.TrySendDiagnostic(EncodeLogLines(ALines)));
    end;
    FTransport.Send(EncodeLogLines(ALines));
    Result := True;
  except
    on E: Exception do
      { Not notified: a message about a failure to send the log would itself
        be logged, queued, and sent - or fail to be, and be logged again. }
      Result := False;
  end;
end;

function TSessionController.DiagnosticLogsNegotiated: Boolean;
begin
  Result := (FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) <> 0;
end;

function TSessionController.CanSendLogLines: Boolean;
begin
  Result := DiagnosticLogsNegotiated and (FState = ssReady) and not FHeartbeat.Pending;
  if Result and Assigned(FDiagnosticTransport) then
    Result := FDiagnosticTransport.CanSendDiagnostic;
end;

procedure TSessionController.SendRemoteCursorState(
  const AState: TRemoteCursorState);
var
  Payload: TBytes;
begin
  if (FRole <> arReceiver) or (FState <> ssReady) or
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND) = 0) or
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE) = 0) then
    raise Exception.Create(
      'Remote cursor state requires negotiated support and a ready receiver');
  if (FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_CURSOR_IMAGES)<>0 then
    Payload:=EncodeRemoteCursorImageState(AState,AState.ImageID<>FLastSentCursorImage)
  else Payload := EncodeRemoteCursorState(AState);
  FTransport.Send(EncodeFrame(mtRemoteCursorState, Payload));
  FLastSentCursorImage:=AState.ImageID;
end;

procedure TSessionController.SendVideoReceiverFeedback(
  const AFeedback: TVideoReceiverFeedback);
begin
  if not CanSendVideoReceiverFeedback then
    raise Exception.Create(
      'Video receiver feedback requires negotiated support and a ready assistant');
  FTransport.Send(EncodeVideoReceiverFeedback(AFeedback));
end;

function TSessionController.CanReceiveRemoteInput: Boolean;
begin
  Result := (FRole = arReceiver) and (FState = ssReady) and FControlGranted and
    not FRemoteControlSuspended and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) <> 0);
end;

function TSessionController.CanSendRemoteInput: Boolean;
begin
  Result := (FRole = arAssistant) and (FState = ssReady) and FControlGranted and
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) <> 0) and
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) <> 0);
end;

procedure TSessionController.AnnounceVideoReceiveReady;
begin
  if (FState <> ssReady) or (FRole <> arAssistant) or
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0) or
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0) then
    raise Exception.Create(
      'Video receive requires negotiated support and a ready assistant session');
  if FLocalVideoReceiveReady then
    raise Exception.Create('Video receive readiness was already announced');
  FLocalVideoReceiveReady := True;
  NotifyMessage(mtVideoReceiveReady, 'Local video decoder is ready');
  FTransport.Send(EncodeVideoControlMessage(mtVideoReceiveReady));
end;

procedure TSessionController.RequestVideoKeyFrame;
begin
  if (FState <> ssReady) or (FRole <> arAssistant) or
    not FLocalVideoReceiveReady or
    ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0) or
    ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0) then
    raise Exception.Create(
      'Video key-frame request requires an active assistant video receiver');
  NotifyMessage(mtVideoKeyFrameRequest,
    'Local assistant requested a fresh video key frame');
  FTransport.Send(EncodeVideoControlMessage(mtVideoKeyFrameRequest));
end;

procedure TSessionController.HandleFrame(const AFrame: TProtocolFrame);
var
  CursorState:TRemoteCursorState;
  AuthPayload: TBytes;
  ClipboardText: UTF8String;
  CredentialFinalization: TBytes;
  InputEvent: TRemoteInputEvent;
  Nonce: QWord;
  VideoFeedback: TVideoReceiverFeedback;
  PeerVersion: TProtocolVersion;
  Response: TBytes;
begin
  if (AFrame.Version.Major <> LETSASSIST_PROTOCOL_MAJOR) or
    (AFrame.Version.Minor <> LETSASSIST_PROTOCOL_MINOR) then
    raise EProtocolError.CreateFmt('Unsupported frame version %d.%d',
      [AFrame.Version.Major, AFrame.Version.Minor]);

  case AFrame.MessageType of
    mtHello:
      begin
        if FPeerHelloReceived then
          raise EProtocolError.Create('Duplicate HELLO message');
        FPeerHelloReceived := True;
        FPeerName := DecodeTextPayload(AFrame);
        if (Length(FPeerName) = 0) or (Length(FPeerName) > 255) then
          raise EProtocolError.Create('Invalid HELLO peer name');
        NotifyMessage(mtHello, string(FPeerName));
      end;
    mtProtocolVersion:
      begin
        if FPeerVersionReceived then
          raise EProtocolError.Create('Duplicate PROTOCOL_VERSION message');
        PeerVersion := DecodeProtocolVersion(AFrame);
        if not IsCompatibleProtocolVersion(PeerVersion) then
          raise EProtocolError.CreateFmt(
            'Unsupported peer version %s; this build negotiates %d.%d and ' +
            'later within major %d',
            [ProtocolVersionText(PeerVersion),
            LETSASSIST_PROTOCOL_MAJOR, LETSASSIST_PROTOCOL_MINIMUM_MINOR,
            LETSASSIST_PROTOCOL_MAJOR]);
        FPeerVersion := PeerVersion;
        FPeerVersionReceived := True;
        NotifyMessage(mtProtocolVersion, ProtocolVersionText(PeerVersion));
      end;
    mtSessionCapabilities:
      begin
        if not (FState in [ssListening, ssConnecting, ssNegotiating]) or
          FPeerCapabilitiesReceived then
          raise EProtocolError.Create('Unexpected SESSION_CAPABILITIES message');
        FPeerCapabilities := DecodeSessionCapabilities(AFrame);
        FPeerCapabilitiesReceived := True;
        NotifyMessage(mtSessionCapabilities,
          '0x' + IntToHex(FPeerCapabilities, 16) + ' (' +
          SessionCapabilitiesDescription(FPeerCapabilities) + ')');
      end;
    mtPing:
      begin
        if (FState = ssDisconnecting) and
          (Length(FSessionKey) = LETSASSIST_SESSION_KEY_SIZE) then
        begin
          if Assigned(FLogger) then
            FLogger.Log(llDebug, 'Ignored late PING during authenticated session shutdown');
          Exit;
        end;
        if FState <> ssReady then
          raise EProtocolError.Create('PING received before authentication');
        Nonce := DecodeNonce(AFrame);
        NotifyMessage(mtPing, UIntToStr(Nonce));
        if Assigned(FLogger) then
          FLogger.Log(llInfo, Format('Heartbeat rx ping / tx pong: nonce %d', [Nonce]));
        FTransport.Send(EncodeNonceMessage(mtPong, Nonce));
      end;
    mtPong:
      begin
        if (FState = ssDisconnecting) and
          (Length(FSessionKey) = LETSASSIST_SESSION_KEY_SIZE) then
        begin
          if Assigned(FLogger) then
            FLogger.Log(llDebug, 'Ignored late PONG during authenticated session shutdown');
          Exit;
        end;
        if FState <> ssReady then
          raise EProtocolError.Create('PONG received before authentication');
        Nonce := DecodeNonce(AFrame);
        if not FHeartbeat.AcceptPong(Nonce) then
          raise EProtocolError.Create('Unexpected PONG nonce');
        if Assigned(FLogger) then
          FLogger.Log(llInfo, Format('Heartbeat rx pong: nonce %d, round trip %d ms',
            [Nonce, GetTickCount64 - FHeartbeatSentTick]));
        NotifyMessage(mtPong, UIntToStr(Nonce));
      end;
    mtDisconnect:
      begin
        NotifyMessage(mtDisconnect, string(DecodeTextPayload(AFrame)));
        SetState(ssDisconnecting, 'Peer requested disconnect');
      end;
    mtAuthNonce:
      begin
        if FPeerNonceReceived then
          raise EProtocolError.Create('Duplicate AUTH_NONCE message');
        FPeerNonce := DecodeAuthenticationPayload(AFrame);
        FPeerNonceReceived := True;
        NotifyMessage(mtAuthNonce, '32-byte session nonce received');
      end;
    mtOpaqueCredentialRequest:
      begin
        if (FRole <> arReceiver) or (FState <> ssAuthenticating) or
          not Assigned(FServer) or Assigned(FServerLogin) then
          raise EProtocolError.Create('Unexpected OPAQUE credential request');
        AuthPayload := DecodeAuthenticationPayload(AFrame);
        try
          { The receiver's ssAuthenticating also covers human password entry.
            The short deadline starts only when the first request arrives. }
          FAuthenticationDeadline := GetTickCount64 + SESSION_AUTHENTICATION_TIMEOUT_MS;
          FServerLogin := FServer.StartLogin(AuthPayload,
            FAuthenticationContext, Response);
          NotifyMessage(mtOpaqueCredentialRequest,
            Format('%d-byte authentication message', [Length(AuthPayload)]));
          FTransport.Send(EncodeAuthenticationMessage(
            mtOpaqueCredentialResponse, Response));
        finally
          SecureClearBytes(AuthPayload);
          SecureClearBytes(Response);
        end;
      end;
    mtOpaqueCredentialResponse:
      begin
        if (FRole <> arAssistant) or (FState <> ssAuthenticating) or
          not Assigned(FClientLogin) then
          raise EProtocolError.Create('Unexpected OPAQUE credential response');
        AuthPayload := DecodeAuthenticationPayload(AFrame);
        try
          FClientLogin.Finish(AuthPayload, CredentialFinalization,
            FSessionKey);
          NotifyMessage(mtOpaqueCredentialResponse,
            Format('%d-byte authentication message', [Length(AuthPayload)]));
          FClientLogin.Free;
          FClientLogin := nil;
          FTransport.Send(EncodeAuthenticationMessage(
            mtOpaqueCredentialFinalization, CredentialFinalization));
        finally
          SecureClearBytes(AuthPayload);
          SecureClearBytes(CredentialFinalization);
        end;
      end;
    mtOpaqueCredentialFinalization:
      begin
        if (FRole <> arReceiver) or (FState <> ssAuthenticating) or
          not Assigned(FServerLogin) then
          raise EProtocolError.Create('Unexpected OPAQUE finalization');
        AuthPayload := DecodeAuthenticationPayload(AFrame);
        try
          FSessionKey := FServerLogin.Finish(AuthPayload);
          FReceiverAuthenticationCompleted := True;
          FAuthenticationThrottle.RecordSuccess;
          NotifyMessage(mtOpaqueCredentialFinalization,
            Format('%d-byte authentication message', [Length(AuthPayload)]));
          FServerLogin.Free;
          FServerLogin := nil;
          SetState(ssAwaitingConsent,
            'Waiting for an authenticated consent request');
          FTransport.Send(EncodeAuthenticationMessage(
            mtAuthenticationSuccess, nil));
        finally
          SecureClearBytes(AuthPayload);
        end;
      end;
    mtAuthenticationSuccess:
      begin
        if (FRole <> arAssistant) or (FState <> ssAuthenticating) or
          Assigned(FClientLogin) or
          (Length(FSessionKey) <> LETSASSIST_SESSION_KEY_SIZE) then
          raise EProtocolError.Create('Unexpected authentication success');
        DecodeAuthenticationPayload(AFrame);
        NotifyMessage(mtAuthenticationSuccess,
          'Receiver accepted OPAQUE authentication');
        SetState(ssAwaitingConsent, 'Waiting for receiver consent');
        FTransport.Send(EncodeConsentMessage(mtConsentRequest));
      end;
    mtConsentRequest:
      begin
        if (FRole <> arReceiver) or (FState <> ssAwaitingConsent) or
          FConsentRequestReceived then
          raise EProtocolError.Create('Unexpected consent request');
        DecodeConsentReason(AFrame);
        FConsentRequestReceived := True;
        SetState(ssAwaitingConsent, 'Local consent required');
        NotifyMessage(mtConsentRequest,
          'Authenticated assistant requested local consent');
      end;
    mtConsentGranted:
      begin
        if (FRole <> arAssistant) or (FState <> ssAwaitingConsent) then
          raise EProtocolError.Create('Unexpected consent grant');
        DecodeConsentReason(AFrame);
        NotifyMessage(mtConsentGranted, 'Receiver granted local consent');
        SetReady;
      end;
    mtConsentDenied:
      begin
        if (FRole <> arAssistant) or (FState <> ssAwaitingConsent) then
          raise EProtocolError.Create('Unexpected consent denial');
        NotifyMessage(mtConsentDenied, string(DecodeConsentReason(AFrame)));
        SetState(ssDisconnecting, 'Receiver denied local consent');
      end;
    mtVideoReceiveReady:
      begin
        if (FRole <> arReceiver) or (FState <> ssReady) or
          ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0) or
          ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0) then
          raise EProtocolError.Create('Unexpected video receive readiness');
        DecodeVideoControlMessage(AFrame);
        FPeerVideoReceiveReady := True;
        NotifyMessage(mtVideoReceiveReady,
          'Assistant video decoder is ready');
      end;
    mtVideoKeyFrameRequest:
      begin
        if (FRole <> arReceiver) or (FState <> ssReady) or
          not FPeerVideoReceiveReady or
          ((FLocalCapabilities and LETSASSIST_CAPABILITY_SCREEN_CAPTURE) = 0) or
          ((FPeerCapabilities and LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0) then
          raise EProtocolError.Create('Unexpected video key-frame request');
        DecodeVideoControlMessage(AFrame);
        NotifyMessage(mtVideoKeyFrameRequest,
          'Assistant requested a fresh video key frame');
      end;
    mtVideoSenderActivity:
      begin
        if (FRole <> arAssistant) or (FState <> ssReady) or
          not FLocalVideoReceiveReady or
          ((FLocalCapabilities and LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY) = 0) or
          ((FPeerCapabilities and LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY) = 0) then
          raise EProtocolError.Create('Unexpected video sender activity');
        if Assigned(FObserver) then
          FObserver.SessionVideoSenderActivityReceived(
            DecodeVideoSenderActivity(AFrame))
        else
          DecodeVideoSenderActivity(AFrame);
      end;
    mtVideoReceiverFeedback:
      begin
        if (FRole <> arReceiver) or (FState <> ssReady) or
          not FPeerVideoReceiveReady or
          ((FLocalCapabilities and
          LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE) = 0) or
          ((FPeerCapabilities and
          LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND) = 0) then
          raise EProtocolError.Create('Unexpected video receiver feedback');
        VideoFeedback := DecodeVideoReceiverFeedback(AFrame);
        if Assigned(FObserver) then
          FObserver.SessionVideoReceiverFeedbackReceived(VideoFeedback);
        NotifyMessage(mtVideoReceiverFeedback, Format(
          'Assistant display queue %d ms, decoded/displayed %d.%d/%d.%d FPS, ' +
          'stale %d, CPU %d.%d%%',
          [VideoFeedback.DisplayQueueMilliseconds,
          VideoFeedback.DecodedFramesPerSecondTenths div 10,
          VideoFeedback.DecodedFramesPerSecondTenths mod 10,
          VideoFeedback.DisplayedFramesPerSecondTenths div 10,
          VideoFeedback.DisplayedFramesPerSecondTenths mod 10,
          VideoFeedback.StaleFramesReplacedSinceLastReport,
          VideoFeedback.CpuPercentTenths div 10,
          VideoFeedback.CpuPercentTenths mod 10]));
      end;
    mtControlRequest:
      begin
        if (FRole <> arReceiver) or (FState <> ssReady) or
          FControlRequestReceived or FControlGranted or
          ((FLocalCapabilities and
          LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) = 0) or
          ((FPeerCapabilities and LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND) = 0) then
          raise EProtocolError.Create('Unexpected control request');
        DecodeControlPermissionReason(AFrame);
        FControlRequestReceived := True;
        NotifyMessage(mtControlRequest,
          'Authenticated assistant requested remote control');
      end;
    mtControlGranted:
      begin
        if (FRole <> arAssistant) or (FState <> ssReady) or
          not FControlRequestSent or FControlGranted then
          raise EProtocolError.Create('Unexpected control grant');
        DecodeControlPermissionReason(AFrame);
        FControlRequestSent := False;
        FControlGranted := True;
        NotifyMessage(mtControlGranted,
          'Receiver enabled remote control');
      end;
    mtControlDenied:
      begin
        if (FRole <> arAssistant) or (FState <> ssReady) or
          not FControlRequestSent or FControlGranted then
          raise EProtocolError.Create('Unexpected control denial');
        FControlRequestSent := False;
        NotifyMessage(mtControlDenied,
          string(DecodeControlPermissionReason(AFrame)));
      end;
    mtControlRevoked:
      begin
        if (FState <> ssReady) or not FControlGranted then
          raise EProtocolError.Create('Unexpected control revocation');
        DecodeControlPermissionReason(AFrame);
        FControlGranted := False;
        FControlRequestReceived := False;
        FControlRequestSent := False;
        DisableInputInjector;
        NotifyMessage(mtControlRevoked,
          'Peer disabled remote control');
      end;
    mtRemoteInputEvent:
      begin
        { Suspended input is still decoded and sequence-checked. It must not
          reach the injector, and its sequence must not be replayed on resume. }
        if (not CanReceiveRemoteInput and not IsRemoteControlSuspended) or
          not Assigned(FInputInjector) then
          raise EProtocolError.Create(
            'Remote input received without active permission');
        if Length(AFrame.Payload) <> INPUT_WIRE_MESSAGE_SIZE then
          raise EProtocolError.Create('Remote input payload has an invalid size');
        try
          AuthPayload := Copy(AFrame.Payload);
          try
            InputEvent := DecodeRemoteInputEvent(AuthPayload);
            FInputSequenceValidator.Accept(InputEvent);
            if not IsRemoteControlSuspended then FInputInjector.Inject(InputEvent);
          finally
            AuthPayload := nil;
          end;
        except
          on E: EInputWireProtocol do
            raise EProtocolError.Create('Invalid remote input event: ' + E.Message);
          on E: Exception do
            raise EProtocolError.Create('Remote input injection failed');
        end;
      end;
    mtClipboardText:
      begin
        if not CanExchangeClipboard then
          raise EProtocolError.Create(
            'Clipboard text received without negotiated support');
        ClipboardText := DecodeClipboardText(AFrame);
        if Assigned(FObserver) then
          FObserver.SessionClipboardTextReceived(ClipboardText);
        NotifyMessage(mtClipboardText, Format(
          'Remote clipboard text received (%d UTF-8 bytes)',
          [Length(ClipboardText)]));
      end;
    mtVideoCodec:
      begin
        if not CodecSelectionNegotiated or (Length(AFrame.Payload)>40) then Exit;
        ClipboardText:=DecodeTextPayload(AFrame);
        if Assigned(FOnVideoCodecMessage) then FOnVideoCodecMessage(ClipboardText);
      end;
    mtScreenResolution:
      begin
        if not ScreenResolutionNegotiated or not ValidScreenResolutionDirection(AFrame) then Exit;
        if Assigned(FOnScreenResolutionMessage) then FOnScreenResolutionMessage(DecodeTextPayload(AFrame));
      end;
    mtVideoQuality:
      begin
        if not VideoQualityNegotiated or (Length(AFrame.Payload) > 16) then Exit;
        ClipboardText := DecodeTextPayload(AFrame);
        if not ValidVideoQualityMessage(ClipboardText, FRole = arReceiver) then Exit;
        if Assigned(FOnVideoQualityMessage) then FOnVideoQualityMessage(ClipboardText);
      end;
    mtDesktopWallpaper:
      begin
        if not WallpaperNegotiated or (Length(AFrame.Payload) > 16) then Exit;
        ClipboardText := DecodeTextPayload(AFrame);
        if FRole = arReceiver then
        begin
          if not CanReceiveRemoteInput or not ((ClipboardText = 'hide') or (ClipboardText = 'show')) then Exit;
        end
        else if not ((ClipboardText = 'hidden') or (ClipboardText = 'visible') or (ClipboardText = 'error')) then Exit;
        if Assigned(FOnWallpaperMessage) then FOnWallpaperMessage(ClipboardText);
      end;
    mtFileTransfer: Exit; { V2 uses its dedicated stream exclusively. }
    mtLogLines:
      begin
        if not DiagnosticLogsNegotiated then Exit;
        { An authenticated peer can still have diagnostic packets in flight
          when local shutdown starts. Discard them without changing state. }
        if (FState = ssDisconnecting) and (Length(FSessionKey) > 0) then Exit;
        { Only where a session is running, and only the log of the machine
          being assisted: an assisted machine has no business collecting the
          technician's. }
        if FState <> ssReady then
          raise EProtocolError.Create(
            'Log lines received outside a ready session');
        ClipboardText := DecodeLogLines(AFrame);
        if (Copy(ClipboardText, 1, 5) = '@LA1|') and
          (((FLocalCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) = 0) or
           ((FPeerCapabilities and LETSASSIST_CAPABILITY_LOG_ARCHIVE) = 0)) then
          raise EProtocolError.Create('Log archive requires negotiated support');
        if Assigned(FObserver) then
          FObserver.SessionLogLinesReceived(ClipboardText);
        ClipboardText := '';
      end;
    mtRemoteCursorState:
      begin
        if (FRole <> arAssistant) or (FState <> ssReady) or
          ((FLocalCapabilities and
          LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE) = 0) or
          ((FPeerCapabilities and
          LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND) = 0) then
          raise EProtocolError.Create(
            'Remote cursor state received without negotiated support');
        try
          AuthPayload := Copy(AFrame.Payload);
          if (Length(AuthPayload)>0) and (AuthPayload[0]=REMOTE_CURSOR_IMAGE_VERSION) and
            ((FLocalCapabilities and FPeerCapabilities and LETSASSIST_CAPABILITY_CURSOR_IMAGES)=0) then
            raise ERemoteCursorProtocol.Create('Cursor images were not negotiated');
          CursorState:=DecodeRemoteCursorState(AuthPayload);
          ResolveRemoteCursorImage(CursorState,FLastReceivedCursor);
          FLastReceivedCursor:=CursorState;
          if Assigned(FObserver) then
            FObserver.SessionRemoteCursorStateReceived(CursorState);
        except
          on E: ERemoteCursorProtocol do
            raise EProtocolError.Create(
              'Invalid remote cursor state: ' + E.Message);
        end;
        AuthPayload := nil;
      end;
  end;

  if FState = ssNegotiating then
    TryStartAuthentication;
end;

procedure TSessionController.TransportStateChanged(AState: TTransportState;
  const ADetail: string);
begin
  case AState of
    tsIdle:
      begin
        if FState in [ssNegotiating, ssAuthenticating, ssDisconnecting,
          ssFailed] then
          RecordIncompleteReceiverAuthentication;
        ResetAuthentication;
        SetState(ssIdle, ADetail);
      end;
    tsListening:
      SetState(ssListening, ADetail);
    tsConnecting:
      SetState(ssConnecting, ADetail);
    tsConnected:
      StartNegotiation;
    tsDisconnecting:
      SetState(ssDisconnecting, ADetail);
    tsFailed:
      SetState(ssFailed, ADetail);
  end;
end;

procedure TSessionController.TransportDataReceived(const AData: TBytes);
var
  Frame: TProtocolFrame;
  SkippedAfter: QWord;
  SkippedBefore: QWord;
begin
  try
    SkippedBefore := FDecoder.SkippedFrameCount;
    FDecoder.Append(AData);
    while FDecoder.TryReadFrame(Frame) do
      HandleFrame(Frame);
    { A newer peer sending messages this build does not implement is normal
      once versions may differ, but it must never be silent: it is the first
      thing to look at when a feature appears not to work between peers on
      different builds. }
    SkippedAfter := FDecoder.SkippedFrameCount;
    if SkippedAfter > SkippedBefore then
      NotifyMessage(mtProtocolVersion, Format(
        'Ignored %d message(s) this build does not implement; last type %d, ' +
        '%d in this session', [SkippedAfter - SkippedBefore,
        FDecoder.LastSkippedMessageType, SkippedAfter]));
  except
    on E: EOpaqueAuthenticationFailed do
      AuthenticationFailed('Temporary password was rejected');
    on E: ELetsAssistCrypto do
      AuthenticationFailed('Authentication subsystem failed: ' + E.Message);
    on E: EProtocolError do
    begin
      SetState(ssFailed, E.Message);
      FTransport.Disconnect;
    end;
    on E: Exception do
      AuthenticationFailed('Session authentication processing failed');
  end;
end;

function TSessionController.PeerProtocolVersion: TProtocolVersion;
begin
  Result := FPeerVersion;
end;

function TSessionController.NegotiatedVideoCodec: TNegotiatedVideoCodec;
begin
  if FActiveCodecProfile<>vcpNone then Exit(CodecProfileCodec(FActiveCodecProfile));
  Result := LetsAssistProtocol.NegotiateVideoCodec(FLocalCapabilities,
    FPeerCapabilities);
end;

function TSessionController.State: TSessionState;
begin
  Result := FState;
end;

function TSessionController.AuthenticationFailureCount: Cardinal;
begin
  Result := FAuthenticationThrottle.FailureCount;
end;

function TSessionController.AuthenticationRetryDelayMs: QWord;
begin
  Result := FAuthenticationThrottle.RemainingDelayMs(GetTickCount64);
end;

function ShouldResumeListening(AAutomatic: Boolean; AState: TSessionState;
  ARetryDelayMilliseconds: QWord): Boolean;
begin
  Result := AAutomatic and (AState = ssIdle) and
    (ARetryDelayMilliseconds = 0);
end;

function SessionIdleIsFinal(AEventState,
  ACurrentState: TSessionState): Boolean;
begin
  Result := (AEventState = ssIdle) and (ACurrentState = ssIdle);
end;

function SessionStateName(AState: TSessionState): string;
begin
  case AState of
    ssIdle:
      Result := 'Idle';
    ssListening:
      Result := 'Listening';
    ssConnecting:
      Result := 'Connecting';
    ssNegotiating:
      Result := 'Negotiating';
    ssAwaitingPassword:
      Result := 'Awaiting password';
    ssAuthenticating:
      Result := 'Authenticating';
    ssAwaitingConsent:
      Result := 'Awaiting consent';
    ssReady:
      Result := 'Ready';
    ssDisconnecting:
      Result := 'Disconnecting';
    ssFailed:
      Result := 'Failed';
  end;
end;

end.
