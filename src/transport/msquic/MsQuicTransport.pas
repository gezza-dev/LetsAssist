unit MsQuicTransport;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  Classes,
  LetsAssistLog,
  LetsAssistEventTiming,
  LetsAssistVersion,
  LetsAssistEndpoint,
  LetsAssistTransportIntf,
  MsQuicApi,
  MsQuicCredentialIntf,
  MsQuicTypes,
  MsQuicFileChannel,
  SysUtils,
  SyncObjs;

type
  TMsQuicTransport = class(TObject, ILetsAssistTransport,
    ILetsAssistVideoTransport, ILetsAssistDiagnosticTransport, ILetsAssistFileTransport)
  private
    FAlpn: TQuicBuffer;
    FFiles: TMsQuicFileChannel;
    FAlpnText: AnsiString;
    FApi: PMsQuicApiTable;
    FConfiguration: HQUIC;
    FConnection: HQUIC;
    FDisconnectRequested: Boolean;
    FAuthenticationChannelBinding: TBytes;
    FCredential: IMsQuicCredentialSource;
    FLibrary: TMsQuicLibrary;
    FListener: HQUIC;
    FLoopbackOnly: Boolean;
    FLock: TRTLCriticalSection;
    FStateLock: TRTLCriticalSection;
    FLogger: ILogger;
    FObserver: ILetsAssistTransportObserver;
    FPendingSendCount: Integer;
    FControlStatistics: TControlTransportStatistics;
    FControlReceiveTiming, FControlCompletionTiming: TEventTimingAccumulator;
    FPendingVideoBytes: QWord;
    FPendingVideoSendCount: Integer;
    FVideoCompletedBytes: QWord;
    FVideoCompletedSendCount: QWord;
    FVideoCanceledSendCount: QWord;
    FVideoIdealSendBufferBytes: QWord;
    FVideoMaximumPendingBytes: QWord;
    FVideoMaximumPendingSends: QWord;
    FVideoSubmittedBytes: QWord;
    FVideoSubmittedSendCount: QWord;
    FRegistration: HQUIC;
    FShutdownEvent: TEvent;
    FState: TTransportState;
    FStream: HQUIC;
    FStreamStarted: Boolean;
    FWaitingForPeerStream: Boolean;
    FVideoObserver: ILetsAssistVideoTransportObserver;
    FVideoCallbackCount: Integer;
    FVideoCallbacksIdleEvent: TEvent;
    FVideoReceiveChunkCount: QWord;
    FVideoReceiveAllowed: Boolean;
    FVideoSendOpened: Boolean;
    FVideoStream: HQUIC;
    FVideoStreamStarted: Boolean;
    FVideoSendChunkCount: QWord;
    FVideoSendContexts: TList;
    procedure CheckStatus(const AOperation: string; AStatus: TQuicStatus);
    procedure CloseSessionHandles;
    procedure ReleaseOutstandingVideoSends;
    procedure ConfigureCommon(out ASettings: TQuicSettings);
    function HandleCertificateEvent(AConnection: HQUIC;
      AEvent: PQuicConnectionEvent): TQuicStatus;
    function HandleConnectionEvent(AConnection: HQUIC;
      AEvent: PQuicConnectionEvent): TQuicStatus;
    function HandleListenerEvent(AEvent: PQuicListenerEvent): TQuicStatus;
    function HandleStreamEvent(AStream: HQUIC;
      AEvent: PQuicStreamEvent): TQuicStatus;
    function HandleVideoStreamEvent(AStream: HQUIC;
      AEvent: PQuicStreamEvent): TQuicStatus;
    procedure NotifyData(const AData: TBytes);
    procedure NotifyVideoClosed;
    procedure NotifyVideoData(const AData: TBytes);
    function SendInternal(const AData: TBytes; AFinal: Boolean;
      ADiagnostic: Boolean = False): Boolean;
    procedure SetControlPriority(AStream: HQUIC);
    function SetState(AState: TTransportState; const ADetail: string): Boolean;
  public
    { Records a fault that escaped an MsQuic event handler. Public because the
      C callbacks that catch it are plain functions, not methods. }
    procedure LogCallbackFailure(const AWhat, ADescription: string);
    { The credential is supplied rather than looked up: which certificate
      store, file or blob holds it, and which MsQuic credential type applies,
      are platform questions that this transport does not need to answer. }
    constructor Create(ALogger: ILogger; const ALibraryName: string;
      const ACredential: IMsQuicCredentialSource = nil;
      ALoopbackOnly: Boolean = False);
    destructor Destroy; override;
    procedure SetObserver(AObserver: ILetsAssistTransportObserver);
    procedure StartListener(APort: Word);
    procedure Connect(const AHost: string; APort: Word);
    procedure Send(const AData: TBytes);
    procedure SendFinal(const AData: TBytes);
    function CanSendDiagnostic: Boolean;
    function TrySendDiagnostic(const AData: TBytes): Boolean;
    function TrySendFile(const Data: TBytes): Boolean;
    procedure SetFileHandler(Handler: TFilePacketHandler);
    procedure SetFileForeground(Foreground: Boolean);
    function ControlSendStatistics: TControlTransportStatistics;
    function TakeControlReceiveTiming: TEventTimingWindow;
    function TakeControlCompletionTiming: TEventTimingWindow;
    procedure SetVideoObserver(AObserver: ILetsAssistVideoTransportObserver);
    procedure OpenVideoSend;
    procedure SendVideo(const AData: TBytes);
    procedure FinishVideoSend;
    procedure ResetVideo;
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoSendStatistics: TVideoTransportSendStatistics;
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    function AuthenticationChannelBinding: TBytes;
  end;

implementation

uses
  ctypes,
  {$ifdef windows}
  WindowsFaultReport,
  WindowsCertificate;
  {$else}
  {$ifdef darwin}MacCertificate{$else}LetsAssistPemCertificate{$endif};
  {$endif}

const
  ALPN_VALUE = 'letsassist-' + LETSASSIST_VERSION;
  HANDSHAKE_TIMEOUT_MS = 10000;
  { Direct LAN/IP sessions ask for the password after QUIC connects. Allow
    human entry time; authenticated sessions retain their application heartbeat. }
  IDLE_TIMEOUT_MS = 120000;
  { QUIC PING/ACK works before OPAQUE without accepting application messages
    from unauthenticated peers. Loss detection remains MsQuic's own policy. }
  KEEP_ALIVE_INTERVAL_MS = 5000;
  SHUTDOWN_WAIT_MS = 5000;
  MAX_PENDING_VIDEO_BYTES = 16 * 1024 * 1024;
  MAX_PENDING_VIDEO_SENDS = 64;

type
  PSendContext = ^TSendContext;
  TSendContext = record
    Buffer: TQuicBuffer;
    Data: TBytes;
    SubmittedTick: QWord;
  end;

function FingerprintBytes(const AFingerprint: string): TBytes;
var
  ByteIndex: Integer;
  Normalized: string;
begin
  Result := nil;
  Normalized := NormalizeCertificateFingerprint(AFingerprint, 32);
  SetLength(Result, 32);
  for ByteIndex := 0 to High(Result) do
    Result[ByteIndex] := StrToInt('$' + Copy(Normalized,
      ByteIndex * 2 + 1, 2));
end;

type
  PVideoSendContext = ^TVideoSendContext;
  TVideoSendContext = record
    Buffer: TQuicBuffer;
    Data: TBytes;
    ByteCount: Cardinal;
  end;

{ MsQuic delivers every event on its own worker threads and calls straight
  into these four functions from C - the library's Execution documentation is
  explicit that it runs in-process and does not hand upcalls to a thread of
  its own. An exception that leaves one of them therefore unwinds through C
  frames that have no handler for it, and the process dies where it stands:
  no error, no log, no Application.OnException. That is how a dangling control
  reference in 0.3.107 managed to destroy the evidence of its own crash twice.

  So nothing escapes. The fault is written to the log first, and MsQuic is
  told the event failed, which is the truthful answer when the application is
  in a state it did not expect. }
function ReportCallbackFailure(AContext: Pointer; const AWhat: string;
  AFault: TObject): TQuicStatus;
var
  Description: string;
begin
  Result := QUIC_STATUS_INTERNAL_ERROR;
  if AContext = nil then
    Exit;
  try
    if AFault is Exception then
      Description := Exception(AFault).ClassName + ': ' +
        Exception(AFault).Message + ' at ' +
        {$ifdef windows}DescribeFaultLocation(ExceptAddr){$else}
        BackTraceStrFunc(ExceptAddr){$endif}
    else if Assigned(AFault) then
      Description := AFault.ClassName
    else
      Description := 'unknown fault';
    TMsQuicTransport(AContext).LogCallbackFailure(AWhat, Description);
  except
    { Logging is the last thing left that can fail, and there is nowhere to
      report it to. It must not become the thing that escapes. }
  end;
end;

function ListenerCallback(AListener: HQUIC; AContext: Pointer;
  AEvent: Pointer): TQuicStatus; cdecl;
begin
  try
    Result := TMsQuicTransport(AContext).HandleListenerEvent(
      PQuicListenerEvent(AEvent));
  except
    on E: TObject do
      Result := ReportCallbackFailure(AContext, 'listener', E);
  end;
end;

function ConnectionCallback(AConnection: HQUIC; AContext: Pointer;
  AEvent: Pointer): TQuicStatus; cdecl;
begin
  try
    Result := TMsQuicTransport(AContext).HandleConnectionEvent(
      AConnection, PQuicConnectionEvent(AEvent));
  except
    on E: TObject do
      Result := ReportCallbackFailure(AContext, 'connection', E);
  end;
end;

function StreamCallback(AStream: HQUIC; AContext: Pointer;
  AEvent: Pointer): TQuicStatus; cdecl;
begin
  try
    Result := TMsQuicTransport(AContext).HandleStreamEvent(AStream,
      PQuicStreamEvent(AEvent));
  except
    on E: TObject do
      Result := ReportCallbackFailure(AContext, 'control stream', E);
  end;
end;

function VideoStreamCallback(AStream: HQUIC; AContext: Pointer;
  AEvent: Pointer): TQuicStatus; cdecl;
begin
  try
    Result := TMsQuicTransport(AContext).HandleVideoStreamEvent(AStream,
      PQuicStreamEvent(AEvent));
  except
    on E: TObject do
      Result := ReportCallbackFailure(AContext, 'video stream', E);
  end;
end;

procedure TMsQuicTransport.LogCallbackFailure(const AWhat,
  ADescription: string);
begin
  if Assigned(FLogger) then
    FLogger.Log(llError, 'MsQuic ' + AWhat +
      ' event handler failed and the event was refused: ' + ADescription);
end;

constructor TMsQuicTransport.Create(ALogger: ILogger;
  const ALibraryName: string; const ACredential: IMsQuicCredentialSource;
  ALoopbackOnly: Boolean);
begin
  inherited Create;
  InitCriticalSection(FLock);
  InitCriticalSection(FStateLock);
  FVideoSendContexts := TList.Create;
  FShutdownEvent := TEvent.Create(nil, True, False, '');
  FVideoCallbacksIdleEvent := TEvent.Create(nil, True, True, '');
  FLoopbackOnly := ALoopbackOnly;
  FLogger := ALogger;
  FCredential := ACredential;
  FLibrary := TMsQuicLibrary.Create;
  FLibrary.Load(ALibraryName);
  FApi := FLibrary.ApiTable;
  FFiles := TMsQuicFileChannel.Create(FApi, FLogger);
  FRegistration := FLibrary.OpenRegistration('LetsAssist');
  FState := tsIdle;
end;

destructor TMsQuicTransport.Destroy;
begin
  FObserver := nil;
  SetVideoObserver(nil);
  Stop;
  ReleaseOutstandingVideoSends;
  FreeAndNil(FFiles);
  if Assigned(FLibrary) then
  begin
    FLibrary.CloseRegistration(FRegistration);
    FLibrary.Free;
  end;
  FShutdownEvent.Free;
  FVideoCallbacksIdleEvent.Free;
  FVideoSendContexts.Free;
  DoneCriticalSection(FStateLock);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

procedure TMsQuicTransport.ReleaseOutstandingVideoSends;
var
  Contexts: array of PVideoSendContext;
  Index: Integer;
begin
  if FVideoSendContexts = nil then Exit;
  EnterCriticalSection(FLock);
  try
    SetLength(Contexts, FVideoSendContexts.Count);
    for Index := 0 to FVideoSendContexts.Count - 1 do
      Contexts[Index] := PVideoSendContext(FVideoSendContexts[Index]);
    FVideoSendContexts.Clear;
    FPendingVideoBytes := 0;
    FPendingVideoSendCount := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
  for Index := 0 to High(Contexts) do
    Dispose(Contexts[Index]);
end;

procedure TMsQuicTransport.CheckStatus(const AOperation: string;
  AStatus: TQuicStatus);
begin
  if QuicFailed(AStatus) then
    raise EMsQuic.CreateFmt('%s failed: 0x%.8x', [AOperation, AStatus]);
end;

procedure TMsQuicTransport.SetObserver(
  AObserver: ILetsAssistTransportObserver);
begin
  EnterCriticalSection(FLock);
  try
    FObserver := AObserver;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.SetState(AState: TTransportState;
  const ADetail: string): Boolean;
var
  Observer: ILetsAssistTransportObserver;
begin
  Result := False;
  { State and its notification must stay ordered across the UI and QUIC
    workers. Do not hold the send/accounting lock while notifying observers. }
  EnterCriticalSection(FStateLock);
  try
    EnterCriticalSection(FLock);
    try
      if (AState = tsDisconnecting) and
        (FState in [tsIdle, tsListening, tsDisconnecting]) then Exit;
      FState := AState;
      Observer := FObserver;
    finally
      LeaveCriticalSection(FLock);
    end;
    if Assigned(FLogger) then
      FLogger.Log(llInfo, TransportStateName(AState) + ': ' + ADetail);
    if Assigned(Observer) then
      Observer.TransportStateChanged(AState, ADetail);
    Result := True;
  finally
    LeaveCriticalSection(FStateLock);
  end;
end;

procedure TMsQuicTransport.NotifyData(const AData: TBytes);
var
  Observer: ILetsAssistTransportObserver;
begin
  EnterCriticalSection(FLock);
  try
    Observer := FObserver;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(Observer) then
    Observer.TransportDataReceived(AData);
end;

procedure TMsQuicTransport.NotifyVideoData(const AData: TBytes);
var
  ChunkNumber: QWord;
  Observer: ILetsAssistVideoTransportObserver;
begin
  EnterCriticalSection(FLock);
  try
    Observer := FVideoObserver;
    Inc(FVideoReceiveChunkCount);
    ChunkNumber := FVideoReceiveChunkCount;
    if Assigned(Observer) then
    begin
      if FVideoCallbackCount = 0 then
        FVideoCallbacksIdleEvent.ResetEvent;
      Inc(FVideoCallbackCount);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(FLogger) and (ChunkNumber <= 3) then
    FLogger.Log(llInfo, Format('QUIC video receive chunk %d: %d bytes',
      [ChunkNumber, Length(AData)]));
  if Assigned(Observer) then
    try
      Observer.VideoTransportDataReceived(AData);
    finally
      EnterCriticalSection(FLock);
      try
        Dec(FVideoCallbackCount);
        if FVideoCallbackCount = 0 then
          FVideoCallbacksIdleEvent.SetEvent;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
end;

procedure TMsQuicTransport.NotifyVideoClosed;
var
  Observer: ILetsAssistVideoTransportObserver;
begin
  EnterCriticalSection(FLock);
  try
    Observer := FVideoObserver;
    if Assigned(Observer) then
    begin
      if FVideoCallbackCount = 0 then
        FVideoCallbacksIdleEvent.ResetEvent;
      Inc(FVideoCallbackCount);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(Observer) then
    try
      Observer.VideoTransportClosed;
    finally
      EnterCriticalSection(FLock);
      try
        Dec(FVideoCallbackCount);
        if FVideoCallbackCount = 0 then
          FVideoCallbacksIdleEvent.SetEvent;
      finally
        LeaveCriticalSection(FLock);
      end;
    end;
end;

procedure TMsQuicTransport.ConfigureCommon(
  out ASettings: TQuicSettings);
begin
  FAlpnText := ALPN_VALUE;
  FAlpn.Length := Length(FAlpnText);
  FAlpn.Buffer := @FAlpnText[1];
  ASettings := Default(TQuicSettings);
  ASettings.IsSetFlags := QUIC_SETTINGS_IS_SET_HANDSHAKE_IDLE_TIMEOUT or
    QUIC_SETTINGS_IS_SET_IDLE_TIMEOUT or
    QUIC_SETTINGS_IS_SET_KEEP_ALIVE_INTERVAL or
    QUIC_SETTINGS_IS_SET_PEER_BIDI_STREAM_COUNT or (QWord(1) shl 19) or
    QUIC_SETTINGS_IS_SET_SEND_BUFFERING_ENABLED;
  ASettings.HandshakeIdleTimeoutMs := HANDSHAKE_TIMEOUT_MS;
  ASettings.IdleTimeoutMs := IDLE_TIMEOUT_MS;
  ASettings.KeepAliveIntervalMs := KEEP_ALIVE_INTERVAL_MS;
  ASettings.PeerBidiStreamCount := 2;
  ASettings.PeerUnidiStreamCount := 1;
  ASettings.BooleanFlags := ASettings.BooleanFlags and not Byte(1);
end;

procedure TMsQuicTransport.StartListener(APort: Word);
var
  AddressLength: cuint32;
  LocalAddress: TQuicAddr;
  Settings: TQuicSettings;
begin
  Stop;
  try
    if not Assigned(FCredential) then
      raise Exception.Create('Local TLS credential is not configured');
    ConfigureCommon(Settings);
    CheckStatus('ConfigurationOpen', FApi^.ConfigurationOpen(FRegistration,
      @FAlpn, 1, @Settings, SizeOf(Settings), nil, FConfiguration));

    FAuthenticationChannelBinding := FingerprintBytes(
      FCredential.Sha256Fingerprint);
    FCredential.LoadInto(FApi, FConfiguration);

    CheckStatus('ListenerOpen', FApi^.ListenerOpen(FRegistration,
      Pointer(@ListenerCallback), Self, FListener));
    LocalAddress := Default(TQuicAddr);
    LocalAddress.Family := QUIC_ADDRESS_FAMILY_UNSPEC;
    if FLoopbackOnly then
    begin
      LocalAddress.Family := QUIC_ADDRESS_FAMILY_INET;
      {$ifdef darwin}LocalAddress.AddressLength := 16;{$endif}
      LocalAddress.Data[2] := 127;
      LocalAddress.Data[5] := 1;
    end;
    QuicAddrSetPort(LocalAddress, APort);
    CheckStatus('ListenerStart', FApi^.ListenerStart(FListener, @FAlpn, 1,
      @LocalAddress));

    AddressLength := SizeOf(LocalAddress);
    CheckStatus('Get listener address', FApi^.GetParam(FListener,
      QUIC_PARAM_LISTENER_LOCAL_ADDRESS, AddressLength, @LocalAddress));
    SetState(tsListening, Format('UDP port %d',
      [QuicAddrGetPort(LocalAddress)]));
  except
    on E: Exception do
    begin
      CloseSessionHandles;
      SetState(tsFailed, E.Message);
      raise;
    end;
  end;
end;

procedure TMsQuicTransport.Connect(const AHost: string; APort: Word);
var
  Credentials: TQuicCredentialConfig;
  HostUtf8: UTF8String;
  Settings: TQuicSettings;
begin
  Stop;
  try
    ConfigureCommon(Settings);
    CheckStatus('ConfigurationOpen', FApi^.ConfigurationOpen(FRegistration,
      @FAlpn, 1, @Settings, SizeOf(Settings), nil, FConfiguration));

    Credentials := Default(TQuicCredentialConfig);
    Credentials.CredentialType := QUIC_CREDENTIAL_TYPE_NONE;
    Credentials.Flags := QUIC_CREDENTIAL_FLAG_CLIENT or
      QUIC_CREDENTIAL_FLAG_INDICATE_CERTIFICATE_RECEIVED or
      QUIC_CREDENTIAL_FLAG_DEFER_CERTIFICATE_VALIDATION or
      QUIC_CREDENTIAL_FLAG_USE_PORTABLE_CERTIFICATES;
    CheckStatus('ConfigurationLoadCredential',
      FApi^.ConfigurationLoadCredential(FConfiguration, @Credentials));
    CheckStatus('ConnectionOpen', FApi^.ConnectionOpen(FRegistration,
      Pointer(@ConnectionCallback), Self, FConnection));
    FShutdownEvent.ResetEvent;
    HostUtf8 := UTF8String(AHost);
    SetState(tsConnecting, FormatRemoteEndpoint(AHost, APort));
    CheckStatus('ConnectionStart', FApi^.ConnectionStart(FConnection,
      FConfiguration, QUIC_ADDRESS_FAMILY_UNSPEC, PAnsiChar(HostUtf8), APort));
  except
    on E: Exception do
    begin
      CloseSessionHandles;
      SetState(tsFailed, E.Message);
      raise;
    end;
  end;
end;

function TMsQuicTransport.HandleListenerEvent(
  AEvent: PQuicListenerEvent): TQuicStatus;
begin
  Result := QUIC_STATUS_SUCCESS;
  if AEvent^.EventType <> QUIC_LISTENER_EVENT_NEW_CONNECTION then
    Exit;
  EnterCriticalSection(FLock);
  try
    { A failure return leaves ownership with MsQuic. Returning success without
      a callback on this new handle violates its listener contract. }
    if Assigned(FConnection) then
    begin
      Result := QUIC_STATUS_ABORTED;
      Exit;
    end;
    FConnection := AEvent^.Connection;
  finally
    LeaveCriticalSection(FLock);
  end;
  FWaitingForPeerStream := True;
  FShutdownEvent.ResetEvent;
  FApi^.SetCallbackHandler(FConnection, Pointer(@ConnectionCallback), Self);
  Result := FApi^.ConnectionSetConfiguration(FConnection, FConfiguration);
  if QuicFailed(Result) then
    SetState(tsFailed, Format('ConnectionSetConfiguration failed: 0x%.8x',
      [Result]));
end;

function TMsQuicTransport.HandleCertificateEvent(AConnection: HQUIC;
  AEvent: PQuicConnectionEvent): TQuicStatus;
var
  ActualFingerprint: string;
  BindingAvailable: Boolean;
  CompletionStatus: TQuicStatus;
  PortableCertificate: PQuicBuffer;
begin
  BindingAvailable := False;
  try
    PortableCertificate := PQuicBuffer(AEvent^.EventPointer);
    if not Assigned(PortableCertificate) then
      raise Exception.Create('Peer certificate is missing');
    ActualFingerprint := EncodedCertificateSha256Hex(
      PortableCertificate^.Buffer, PortableCertificate^.Length);
    EnterCriticalSection(FLock);
    try
      FAuthenticationChannelBinding := FingerprintBytes(ActualFingerprint);
    finally
      LeaveCriticalSection(FLock);
    end;
    BindingAvailable := True;
    if Assigned(FLogger) then
      FLogger.Log(llDebug,
        'Peer certificate deferred to OPAQUE channel binding');
  except
    on E: Exception do
    begin
      if Assigned(FLogger) then
        FLogger.Log(llError, 'Certificate validation failed: ' + E.Message);
    end;
  end;
  if BindingAvailable then
    CompletionStatus := FApi^.ConnectionCertificateValidationComplete(
      AConnection, 1, QUIC_TLS_ALERT_CODE_SUCCESS)
  else
    CompletionStatus := FApi^.ConnectionCertificateValidationComplete(
      AConnection, 0, QUIC_TLS_ALERT_CODE_BAD_CERTIFICATE);
  if QuicFailed(CompletionStatus) then
    SetState(tsFailed, Format('Certificate validation completion failed: 0x%.8x',
      [CompletionStatus]));
  if not BindingAvailable then
    SetState(tsFailed, 'TLS authentication channel binding is unavailable');
  Result := QUIC_STATUS_PENDING;
end;

function TMsQuicTransport.HandleConnectionEvent(AConnection: HQUIC;
  AEvent: PQuicConnectionEvent): TQuicStatus;
var
  AcceptVideoStream: Boolean;
  PeerStream: HQUIC;
  ShutdownStatus: TQuicStatus;
begin
  Result := QUIC_STATUS_SUCCESS;
  if Assigned(FLogger) then
    FLogger.Log(llDebug, Format('MsQuic connection event %d',
      [AEvent^.EventType]));
  case AEvent^.EventType of
    QUIC_CONNECTION_EVENT_CONNECTED:
      if not FWaitingForPeerStream then
      begin
        Result := FApi^.StreamOpen(AConnection, QUIC_STREAM_OPEN_FLAG_NONE,
          Pointer(@StreamCallback), Self, FStream);
        if QuicFailed(Result) then
          SetState(tsFailed, Format('StreamOpen failed: 0x%.8x', [Result]))
        else
        begin
          SetControlPriority(FStream);
          FStreamStarted := False;
          SetState(tsConnected,
            'QUIC/TLS connected; certificate awaiting OPAQUE binding');
        end;
      end;
    QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_TRANSPORT:
      begin
        ShutdownStatus := PQuicStatus(PByte(AEvent) + 8)^;
        SetState(tsDisconnecting, Format(
          'Transport initiated shutdown: 0x%.8x', [ShutdownStatus]));
      end;
    QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_PEER:
      SetState(tsDisconnecting, 'Peer initiated shutdown');
    QUIC_CONNECTION_EVENT_SHUTDOWN_COMPLETE:
      begin
        FShutdownEvent.SetEvent;
        SetState(tsIdle, 'Connection closed');
      end;
    QUIC_CONNECTION_EVENT_PEER_STREAM_STARTED:
      if (AEvent^.EventFlags and 1) <> 0 then
        FFiles.Accept(HQUIC(AEvent^.EventPointer))
      else if FWaitingForPeerStream then
      begin
        FStream := HQUIC(AEvent^.EventPointer);
        FStreamStarted := True;
        FWaitingForPeerStream := False;
        FApi^.SetCallbackHandler(FStream, Pointer(@StreamCallback), Self);
        SetControlPriority(FStream);
        SetState(tsConnected, 'QUIC/TLS peer connected');
      end
      else
      begin
        PeerStream := HQUIC(AEvent^.EventPointer);
        AcceptVideoStream := False;
        EnterCriticalSection(FLock);
        try
          if FVideoReceiveAllowed and not Assigned(FVideoStream) then
          begin
            FVideoStream := PeerStream;
            FVideoStreamStarted := True;
            AcceptVideoStream := True;
          end
        finally
          LeaveCriticalSection(FLock);
        end;
        FApi^.SetCallbackHandler(PeerStream,
          Pointer(@VideoStreamCallback), Self);
        if not AcceptVideoStream then
        begin
          FApi^.StreamShutdown(PeerStream,
            QUIC_STREAM_SHUTDOWN_FLAG_ABORT_SEND or
            QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE, 1);
        end;
      end;
    QUIC_CONNECTION_EVENT_PEER_CERTIFICATE_RECEIVED:
      Result := HandleCertificateEvent(AConnection, AEvent);
  end;
end;

function TMsQuicTransport.HandleVideoStreamEvent(AStream: HQUIC;
  AEvent: PQuicStreamEvent): TQuicStatus;
var
  Buffer: PQuicBuffer;
  BufferIndex: cuint32;
  ByteCount: Cardinal;
  Data: TBytes;
  Offset: SizeInt;
    SendContext: PVideoSendContext;
    Canceled: Boolean;
    TrackedSendContext: Boolean;
begin
  Result := QUIC_STATUS_SUCCESS;
  Data := nil;
  case AEvent^.EventType of
    QUIC_STREAM_EVENT_RECEIVE:
      begin
        if AEvent^.ReceiveData.TotalBufferLength > High(SizeInt) then
        begin
          FApi^.StreamShutdown(AStream,
            QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE, 2);
          Exit;
        end;
        SetLength(Data, AEvent^.ReceiveData.TotalBufferLength);
        Buffer := AEvent^.ReceiveData.Buffers;
        Offset := 0;
        if AEvent^.ReceiveData.BufferCount > 0 then
          for BufferIndex := 0 to AEvent^.ReceiveData.BufferCount - 1 do
          begin
            if (Buffer^.Length > AEvent^.ReceiveData.TotalBufferLength -
              QWord(Offset)) or
              ((Buffer^.Length > 0) and not Assigned(Buffer^.Buffer)) then
            begin
              FApi^.StreamShutdown(AStream,
                QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE, 3);
              Exit;
            end;
            if Buffer^.Length > 0 then
            begin
              Move(Buffer^.Buffer^, Data[Offset], Buffer^.Length);
              Inc(Offset, Buffer^.Length);
            end;
            Inc(Buffer);
          end;
        if Offset <> Length(Data) then
        begin
          FApi^.StreamShutdown(AStream,
            QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE, 4);
          Exit;
        end;
        if Length(Data) > 0 then
          NotifyVideoData(Data);
      end;
    QUIC_STREAM_EVENT_SEND_COMPLETE:
      begin
        SendContext := PVideoSendContext(AEvent^.SendComplete.ClientContext);
        Canceled := AEvent^.SendComplete.Canceled <> 0;
        ByteCount := 0;
        TrackedSendContext := False;
        EnterCriticalSection(FLock);
        try
          if Assigned(SendContext) and
            (FVideoSendContexts.Remove(SendContext) >= 0) then
          begin
            TrackedSendContext := True;
            ByteCount := SendContext^.ByteCount;
            if FPendingVideoSendCount > 0 then
              Dec(FPendingVideoSendCount);
            if FPendingVideoBytes >= ByteCount then
              Dec(FPendingVideoBytes, ByteCount)
            else
              FPendingVideoBytes := 0;
            if Canceled then
              Inc(FVideoCanceledSendCount)
            else
            begin
              Inc(FVideoCompletedBytes, ByteCount);
              Inc(FVideoCompletedSendCount);
            end;
          end;
        finally
          LeaveCriticalSection(FLock);
        end;
        { Only the first callback for a context owns it. This also makes a
          late callback after stream shutdown harmless. }
        if TrackedSendContext then
          Dispose(SendContext);
      end;
    QUIC_STREAM_EVENT_IDEAL_SEND_BUFFER_SIZE:
      begin
        EnterCriticalSection(FLock);
        try
          FVideoIdealSendBufferBytes :=
            AEvent^.IdealSendBufferSize.ByteCount;
        finally
          LeaveCriticalSection(FLock);
        end;
        if Assigned(FLogger) then
          FLogger.Log(llDebug, Format(
            'QUIC video ideal send buffer: %d bytes',
            [AEvent^.IdealSendBufferSize.ByteCount]));
      end;
    QUIC_STREAM_EVENT_PEER_SEND_SHUTDOWN:
      NotifyVideoClosed;
    QUIC_STREAM_EVENT_PEER_SEND_ABORTED:
      NotifyVideoClosed;
    QUIC_STREAM_EVENT_SHUTDOWN_COMPLETE:
      begin
        EnterCriticalSection(FLock);
        try
          if FVideoStream = AStream then
            FVideoStream := nil;
          FVideoStreamStarted := False;
        finally
          LeaveCriticalSection(FLock);
        end;
        FApi^.StreamClose(AStream);
      end;
  end;
end;

procedure TMsQuicTransport.SetVideoObserver(
  AObserver: ILetsAssistVideoTransportObserver);
var
  WaitForCallbacks: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    FVideoObserver := AObserver;
    FVideoReceiveAllowed := Assigned(AObserver);
    if Assigned(AObserver) then
      FVideoReceiveChunkCount := 0;
    WaitForCallbacks := not Assigned(AObserver) and
      (FVideoCallbackCount > 0);
  finally
    LeaveCriticalSection(FLock);
  end;
  if WaitForCallbacks then
    FVideoCallbacksIdleEvent.WaitFor(High(Cardinal));
end;

procedure TMsQuicTransport.OpenVideoSend;
var
  Connection: HQUIC;
  Status: TQuicStatus;
  VideoStream: HQUIC;
  Priority: Word;
begin
  EnterCriticalSection(FLock);
  try
    if FState <> tsConnected then
      raise EMsQuic.Create('QUIC connection is not ready for video');
    if Assigned(FVideoStream) then
      raise EMsQuic.Create('QUIC video stream is already open');
    Connection := FConnection;
  finally
    LeaveCriticalSection(FLock);
  end;
  VideoStream := nil;
  Status := FApi^.StreamOpen(Connection, QUIC_STREAM_OPEN_FLAG_NONE,
    Pointer(@VideoStreamCallback), Self, VideoStream);
  CheckStatus('Video StreamOpen', Status);
  Priority:=32768;
  FApi^.SetParam(VideoStream,QUIC_PARAM_STREAM_PRIORITY,SizeOf(Priority),@Priority);
  EnterCriticalSection(FLock);
  try
    FVideoStream := VideoStream;
    FVideoSendOpened := True;
    FVideoStreamStarted := False;
    FVideoSendChunkCount := 0;
    FVideoCompletedBytes := 0;
    FVideoCompletedSendCount := 0;
    FVideoCanceledSendCount := 0;
    FVideoIdealSendBufferBytes := 0;
    FVideoMaximumPendingBytes := 0;
    FVideoMaximumPendingSends := 0;
    FVideoSubmittedBytes := 0;
    FVideoSubmittedSendCount := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TMsQuicTransport.SendVideo(const AData: TBytes);
var
  ChunkNumber: QWord;
  Flags: cuint32;
  SendContext: PVideoSendContext;
  Status: TQuicStatus;
  Stream: HQUIC;
begin
  if Length(AData) = 0 then
    Exit;
  New(SendContext);
  SendContext^.Data := Copy(AData);
  SendContext^.ByteCount := Length(SendContext^.Data);
  SendContext^.Buffer.Length := SendContext^.ByteCount;
  SendContext^.Buffer.Buffer := @SendContext^.Data[0];
  EnterCriticalSection(FLock);
  try
    Stream := FVideoStream;
    if not Assigned(Stream) then
    begin
      Dispose(SendContext);
      raise EMsQuic.Create('QUIC video stream is not open');
    end;
    if (FPendingVideoSendCount >= MAX_PENDING_VIDEO_SENDS) or
      (FPendingVideoBytes + QWord(Length(AData)) > MAX_PENDING_VIDEO_BYTES) then
    begin
      Dispose(SendContext);
      raise EMsQuic.Create('QUIC video backpressure limit reached');
    end;
    if FVideoStreamStarted then
      Flags := QUIC_SEND_FLAG_NONE
    else
    begin
      Flags := QUIC_SEND_FLAG_START;
      FVideoStreamStarted := True;
    end;
    Inc(FPendingVideoSendCount);
    Inc(FPendingVideoBytes, Length(AData));
    Inc(FVideoSubmittedBytes, Length(AData));
    Inc(FVideoSubmittedSendCount);
    if FPendingVideoBytes > FVideoMaximumPendingBytes then
      FVideoMaximumPendingBytes := FPendingVideoBytes;
    if QWord(FPendingVideoSendCount) > FVideoMaximumPendingSends then
      FVideoMaximumPendingSends := FPendingVideoSendCount;
    FVideoSendContexts.Add(SendContext);
  finally
    LeaveCriticalSection(FLock);
  end;
  Status := FApi^.StreamSend(Stream, @SendContext^.Buffer, 1, Flags,
    SendContext);
  if QuicFailed(Status) then
  begin
    EnterCriticalSection(FLock);
    try
      if FVideoSendContexts.Remove(SendContext) >= 0 then
      begin
        Dec(FPendingVideoSendCount);
        Dec(FPendingVideoBytes, SendContext^.ByteCount);
        if FVideoSubmittedBytes >= SendContext^.ByteCount then
          Dec(FVideoSubmittedBytes, SendContext^.ByteCount)
        else
          FVideoSubmittedBytes := 0;
        if FVideoSubmittedSendCount > 0 then
          Dec(FVideoSubmittedSendCount);
      end;
    finally
      LeaveCriticalSection(FLock);
    end;
    Dispose(SendContext);
    { Told apart from a fault. When a session ends, the peer's shutdown and
      this send race, and the send losing that race is how an ordinary
      disconnection came to be recorded as `Screen video failed`. }
    if QuicStatusMeansStreamIsGone(Status) then
      raise ETransportStreamGone.CreateFmt(
        'Video stream closed while sending: 0x%.8x', [Status]);
    raise EMsQuic.CreateFmt('Video StreamSend failed: 0x%.8x', [Status]);
  end;
  EnterCriticalSection(FLock);
  try
    Inc(FVideoSendChunkCount);
    ChunkNumber := FVideoSendChunkCount;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(FLogger) and (ChunkNumber <= 3) then
    FLogger.Log(llInfo, Format('QUIC video send chunk %d: %d bytes',
      [ChunkNumber, Length(AData)]));
end;

procedure TMsQuicTransport.FinishVideoSend;
var
  Status: TQuicStatus;
  Stream: HQUIC;
begin
  EnterCriticalSection(FLock);
  try
    Stream := FVideoStream;
  finally
    LeaveCriticalSection(FLock);
  end;
  if not Assigned(Stream) then
    Exit;
  Status := FApi^.StreamShutdown(Stream, QUIC_STREAM_SHUTDOWN_FLAG_GRACEFUL, 0);
  CheckStatus('Video StreamShutdown', Status);
end;

procedure TMsQuicTransport.ResetVideo;
var
  Stream: HQUIC;
begin
  SetVideoObserver(nil);
  EnterCriticalSection(FLock);
  try
    Stream := FVideoStream;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(Stream) then
    FApi^.StreamShutdown(Stream,
      QUIC_STREAM_SHUTDOWN_FLAG_ABORT_SEND or
      QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE, 0);
end;

function TMsQuicTransport.VideoSendClosed: Boolean;
begin
  { Deliberately not merely "no stream": a send attempted before the stream
    was ever opened is a programming error, not a teardown race, and must stay
    fatal. Only the open-then-gone transition is reported here. }
  EnterCriticalSection(FLock);
  try
    Result := FVideoSendOpened and not Assigned(FVideoStream);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.PendingVideoBytes: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := FPendingVideoBytes;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.VideoSendStatistics:
  TVideoTransportSendStatistics;
begin
  Result := Default(TVideoTransportSendStatistics);
  Result.TimestampMilliseconds := GetTickCount64;
  EnterCriticalSection(FLock);
  try
    Result.PendingBytes := FPendingVideoBytes;
    Result.PendingSends := FPendingVideoSendCount;
    Result.SubmittedBytes := FVideoSubmittedBytes;
    Result.SubmittedSends := FVideoSubmittedSendCount;
    Result.CompletedBytes := FVideoCompletedBytes;
    Result.CompletedSends := FVideoCompletedSendCount;
    Result.CanceledSends := FVideoCanceledSendCount;
    Result.IdealSendBufferBytes := FVideoIdealSendBufferBytes;
    Result.MaximumPendingBytes := FVideoMaximumPendingBytes;
    Result.MaximumPendingSends := FVideoMaximumPendingSends;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.HandleStreamEvent(AStream: HQUIC;
  AEvent: PQuicStreamEvent): TQuicStatus;
var
  Buffer: PQuicBuffer;
  BufferIndex: cuint32;
  Data: TBytes;
  Offset: SizeInt;
  ReceiveTick: QWord;
  RequestShutdown: Boolean;
  SendContext: PSendContext;
begin
  Result := QUIC_STATUS_SUCCESS;
  Data := nil;
  case AEvent^.EventType of
    QUIC_STREAM_EVENT_RECEIVE:
      begin
        ReceiveTick:=GetTickCount64;
        try
          if AEvent^.ReceiveData.TotalBufferLength > High(SizeInt) then
          begin
            SetState(tsFailed, 'Received QUIC segment is too large');
            Exit;
          end;
          SetLength(Data, AEvent^.ReceiveData.TotalBufferLength);
          Buffer := AEvent^.ReceiveData.Buffers;
          Offset := 0;
          if AEvent^.ReceiveData.BufferCount > 0 then
            for BufferIndex := 0 to AEvent^.ReceiveData.BufferCount - 1 do
            begin
              if (Buffer^.Length > AEvent^.ReceiveData.TotalBufferLength -
                QWord(Offset)) or
                ((Buffer^.Length > 0) and not Assigned(Buffer^.Buffer)) then
              begin
                SetState(tsFailed, 'Invalid QUIC receive buffer layout');
                Exit;
              end;
              if Buffer^.Length > 0 then
              begin
                Move(Buffer^.Buffer^, Data[Offset], Buffer^.Length);
                Inc(Offset, Buffer^.Length);
              end;
              Inc(Buffer);
            end;
          if Offset <> Length(Data) then
          begin
            SetState(tsFailed, 'Incomplete QUIC receive buffer layout');
            Exit;
          end;
          if Length(Data) > 0 then
            NotifyData(Data);
        finally
          EnterCriticalSection(FLock);
          try
            FControlReceiveTiming.Arrival(ReceiveTick,AEvent^.ReceiveData.TotalBufferLength);
            FControlReceiveTiming.CallElapsed(ReceiveTick,GetTickCount64);
          finally LeaveCriticalSection(FLock);end;
        end;
      end;
    QUIC_STREAM_EVENT_SEND_COMPLETE:
      begin
        SendContext := PSendContext(PPointer(PByte(AEvent) + 16)^);
        RequestShutdown := False;
        EnterCriticalSection(FLock);
        try
          if FPendingSendCount > 0 then
            Dec(FPendingSendCount);
          if Assigned(SendContext) then
          begin
            Dec(FControlStatistics.PendingBytes, Length(SendContext^.Data));
            if AEvent^.SendComplete.Canceled <> 0 then
              Inc(FControlStatistics.CanceledSends)
            else
            begin
              Inc(FControlStatistics.CompletedBytes, Length(SendContext^.Data));
              FControlStatistics.LastCompletionTick := GetTickCount64;
              FControlCompletionTiming.Arrival(FControlStatistics.LastCompletionTick,Length(SendContext^.Data));
              FControlCompletionTiming.CallElapsed(SendContext^.SubmittedTick,FControlStatistics.LastCompletionTick);
              if GetTickCount64 - SendContext^.SubmittedTick >
                FControlStatistics.MaximumSendAgeMilliseconds then
                FControlStatistics.MaximumSendAgeMilliseconds :=
                  GetTickCount64 - SendContext^.SubmittedTick;
            end;
          end;
          if FPendingSendCount = 0 then FControlStatistics.BusySinceTick := 0;
        finally
          LeaveCriticalSection(FLock);
        end;
        if Assigned(SendContext) then Dispose(SendContext);
      end;
    QUIC_STREAM_EVENT_PEER_SEND_SHUTDOWN:
      begin
        SetState(tsDisconnecting, 'Peer completed the application stream');
        if Assigned(FConnection) then
          FApi^.ConnectionShutdown(FConnection,
            QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
      end;
    QUIC_STREAM_EVENT_SHUTDOWN_COMPLETE:
      begin
        EnterCriticalSection(FLock);
        try
          RequestShutdown := FDisconnectRequested and Assigned(FConnection);
        finally
          LeaveCriticalSection(FLock);
        end;
        if RequestShutdown then
          FApi^.ConnectionShutdown(FConnection,
            QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
      end;
    QUIC_STREAM_EVENT_PEER_SEND_ABORTED:
      SetState(tsDisconnecting, 'Peer aborted the application stream');
  end;
end;

procedure TMsQuicTransport.Send(const AData: TBytes);
begin
  SendInternal(AData, False);
end;

procedure TMsQuicTransport.SendFinal(const AData: TBytes);
begin
  if not SetState(tsDisconnecting, 'Local disconnect requested') then Exit;
  SendInternal(AData, True);
end;

function TMsQuicTransport.SendInternal(const AData: TBytes;
  AFinal: Boolean; ADiagnostic: Boolean): Boolean;
var
  Flags: cuint32;
  SendContext: PSendContext;
  Status: TQuicStatus;
  Stream: HQUIC;
begin
  Result := False;
  if Length(AData) = 0 then
    Exit;
  if ADiagnostic and (Length(AData) > MAX_DIAGNOSTIC_FRAME_BYTES) then Exit;
  New(SendContext);
  try
    SendContext^.Data := Copy(AData);
  except
    Dispose(SendContext);
    raise;
  end;
  SendContext^.Buffer.Length := Length(AData);
  SendContext^.Buffer.Buffer := @SendContext^.Data[0];
  SendContext^.SubmittedTick := GetTickCount64;
  EnterCriticalSection(FLock);
  try
    if ADiagnostic and (FDisconnectRequested or not Assigned(FStream) or
      (FState <> tsConnected) or (FPendingSendCount <> 0) or
      (FPendingVideoBytes > DIAGNOSTIC_VIDEO_PENDING_LIMIT)) then
    begin
      Inc(FControlStatistics.DiagnosticDeferrals);
      Dispose(SendContext);
      Exit;
    end;
    Stream := FStream;
    if not Assigned(Stream) then
    begin
      Dispose(SendContext);
      raise EMsQuic.Create('The QUIC stream is not ready');
    end;
    if FStreamStarted then
      Flags := QUIC_SEND_FLAG_NONE
    else
    begin
      Flags := QUIC_SEND_FLAG_START;
      FStreamStarted := True;
    end;
    if AFinal then
    begin
      Flags := Flags or QUIC_SEND_FLAG_FIN;
      FDisconnectRequested := True;
    end;
    if FPendingSendCount = 0 then
      FControlStatistics.BusySinceTick := SendContext^.SubmittedTick;
    Inc(FPendingSendCount);
    Inc(FControlStatistics.PendingBytes, Length(AData));
    Inc(FControlStatistics.SubmittedBytes, Length(AData));
    if FControlStatistics.PendingBytes > FControlStatistics.MaximumPendingBytes then
      FControlStatistics.MaximumPendingBytes := FControlStatistics.PendingBytes;
  finally
    LeaveCriticalSection(FLock);
  end;

  Status := FApi^.StreamSend(Stream, @SendContext^.Buffer, 1, Flags,
    SendContext);
  if QuicFailed(Status) then
  begin
    EnterCriticalSection(FLock);
    try
      Dec(FPendingSendCount);
      Dec(FControlStatistics.PendingBytes, Length(AData));
      Inc(FControlStatistics.FailedSends);
      if FPendingSendCount = 0 then FControlStatistics.BusySinceTick := 0;
    finally
      LeaveCriticalSection(FLock);
    end;
    Dispose(SendContext);
    { A stream that has gone must not put the transport into tsFailed. The
      state is what the rest of the application reads to decide whether
      something went wrong, and a session closing normally is not that: the
      shutdown that refused this send is already on its way through the
      connection's own events, carrying the true reason with it. }
    if QuicStatusMeansStreamIsGone(Status) then
      raise ETransportStreamGone.CreateFmt(
        'Stream closed while sending: 0x%.8x', [Status]);
    SetState(tsFailed, Format('StreamSend failed: 0x%.8x', [Status]));
    raise EMsQuic.CreateFmt('StreamSend failed: 0x%.8x', [Status]);
  end;
  Result := True;
end;

procedure TMsQuicTransport.SetControlPriority(AStream: HQUIC);
var
  Priority: Word;
  Status: TQuicStatus;
begin
  Priority := $FFFF;
  Status := FApi^.SetParam(AStream, QUIC_PARAM_STREAM_PRIORITY, SizeOf(Priority), @Priority);
  EnterCriticalSection(FLock);
  try
    FControlStatistics.PriorityApplied := not QuicFailed(Status);
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(FLogger) then
    FLogger.Log(llInfo, Format('QUIC control priority: 65535, applied %s, status 0x%.8x',
      [BoolToStr(not QuicFailed(Status), True), Status]));
end;

function TMsQuicTransport.TrySendFile(const Data:TBytes):Boolean;
begin
  Result:=(FState=tsConnected) and not FDisconnectRequested;
  if Result then Result:=FFiles.Send(FConnection,Data);
end;
procedure TMsQuicTransport.SetFileHandler(Handler:TFilePacketHandler);
begin FFiles.OnPacket:=Handler; end;
procedure TMsQuicTransport.SetFileForeground(Foreground:Boolean);
begin FFiles.SetPriority(Foreground); end;
function TMsQuicTransport.CanSendDiagnostic: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := Assigned(FStream) and (FState = tsConnected) and
      not FDisconnectRequested and (FPendingSendCount = 0) and
      (FPendingVideoBytes <= DIAGNOSTIC_VIDEO_PENDING_LIMIT);
    if not Result then Inc(FControlStatistics.DiagnosticDeferrals);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.TrySendDiagnostic(const AData: TBytes): Boolean;
begin
  Result := SendInternal(AData, False, True);
end;

function TMsQuicTransport.ControlSendStatistics: TControlTransportStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FControlStatistics;
    Result.PendingSends := FPendingSendCount;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.TakeControlReceiveTiming:TEventTimingWindow;
begin
  EnterCriticalSection(FLock);
  try Result:=FControlReceiveTiming.Take;
  finally LeaveCriticalSection(FLock);end;
end;

function TMsQuicTransport.TakeControlCompletionTiming:TEventTimingWindow;
begin
  EnterCriticalSection(FLock);
  try Result:=FControlCompletionTiming.Take;
  finally LeaveCriticalSection(FLock);end;
end;

procedure TMsQuicTransport.Disconnect;
var
  Connection: HQUIC;
begin
  EnterCriticalSection(FLock);
  try
    Connection := FConnection;
    FDisconnectRequested := Assigned(Connection);
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(Connection) then
  begin
    if not SetState(tsDisconnecting, 'Local disconnect requested') then Exit;
    FApi^.ConnectionShutdown(Connection,
      QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
  end;
end;

procedure TMsQuicTransport.CloseSessionHandles;
begin
  if Assigned(FFiles) then FFiles.Close;
  if Assigned(FListener) then
  begin
    FApi^.ListenerStop(FListener);
    FApi^.ListenerClose(FListener);
    FListener := nil;
  end;
  if Assigned(FStream) then
  begin
    FApi^.StreamClose(FStream);
    FStream := nil;
  end;
  if Assigned(FVideoStream) then
  begin
    FApi^.StreamClose(FVideoStream);
    FVideoStream := nil;
  end;
  if Assigned(FConnection) then
  begin
    FApi^.ConnectionClose(FConnection);
    FConnection := nil;
  end;
  if Assigned(FConfiguration) then
  begin
    FApi^.ConfigurationClose(FConfiguration);
    FConfiguration := nil;
  end;
  FStreamStarted := False;
  FWaitingForPeerStream := False;
  FDisconnectRequested := False;
  FPendingSendCount := 0;
  FControlStatistics := Default(TControlTransportStatistics);
  FControlReceiveTiming.Reset;FControlCompletionTiming.Reset;
  FPendingVideoBytes := 0;
  FPendingVideoSendCount := 0;
  FVideoObserver := nil;
  FVideoReceiveAllowed := False;
  FVideoSendOpened := False;
  FVideoStreamStarted := False;
  if Length(FAuthenticationChannelBinding) > 0 then
    FillChar(FAuthenticationChannelBinding[0],
      Length(FAuthenticationChannelBinding), 0);
  FAuthenticationChannelBinding := nil;
  FAlpn.Buffer := nil;
  FAlpn.Length := 0;
  FAlpnText := '';
end;

procedure TMsQuicTransport.Stop;
var
  Connection: HQUIC;
  CurrentState: TTransportState;
begin
  EnterCriticalSection(FLock);
  try
    Connection := FConnection;
    CurrentState := FState;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Assigned(Connection) and not (CurrentState in [tsIdle, tsFailed]) then
  begin
    FApi^.ConnectionShutdown(Connection, QUIC_CONNECTION_SHUTDOWN_FLAG_NONE,
      0);
    FShutdownEvent.WaitFor(SHUTDOWN_WAIT_MS);
  end;
  CloseSessionHandles;
  ReleaseOutstandingVideoSends;
  if FState <> tsIdle then
    SetState(tsIdle, 'Transport stopped');
end;

function TMsQuicTransport.State: TTransportState;
begin
  EnterCriticalSection(FLock);
  try
    Result := FState;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TMsQuicTransport.AuthenticationChannelBinding: TBytes;
begin
  EnterCriticalSection(FLock);
  try
    Result := Copy(FAuthenticationChannelBinding);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
