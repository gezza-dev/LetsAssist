program SessionTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistAuthContext,
  LetsAssistAuthenticationThrottle,
  LetsAssistCrypto,
  LetsAssistCursorProtocol,
  LetsAssistHeartbeat,
  LetsAssistInputProtocol,
  LetsAssistRemoteInputIntf,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistSession,
  LetsAssistTransportIntf,
  LetsAssistVideoSessionPipeline,
  SysUtils{$IFDEF MSWINDOWS}, WindowsRemoteInputInjector{$ENDIF};

type
  {$IFDEF MSWINDOWS}
  TCountingWindowsInputSender = class(TInterfacedObject, IWindowsInputSender)
    Count:Integer;
    Fail:Boolean;
    procedure SendCommand(const Command:TWindowsInputCommand);
  end;
  {$ENDIF}
  TByteArrayList = array of TBytes;

  TMockTransport = class(TObject, ILetsAssistTransport, ILetsAssistDiagnosticTransport, ILetsAssistFileTransport)
  private
    FChannelBindingByte: Byte;
    FCapabilityXorMask: Byte;
    FDisconnected: Boolean;
    FDropPong: Boolean;
    FDropAuthentication: Boolean;
    FDropMessageType: TMessageType;
    FObserver: ILetsAssistTransportObserver;
    FPeer: TMockTransport;
    FSent: TByteArrayList;
    FState: TTransportState;
    FStopped: Boolean;
  public
    FileHandler:TFilePacketHandler;
    function TrySendFile(const Data:TBytes):Boolean;
    procedure SetFileHandler(Handler:TFilePacketHandler);
    procedure SetFileForeground(Foreground:Boolean);
  public
    DiagnosticBlocked: Boolean;
    DiagnosticAccepted: Integer;
    function CanSendDiagnostic: Boolean;
    function TrySendDiagnostic(const AData: TBytes): Boolean;
    function ControlSendStatistics: TControlTransportStatistics;
    procedure SetObserver(AObserver: ILetsAssistTransportObserver);
    procedure StartListener(APort: Word);
    procedure Connect(const AHost: string; APort: Word);
    procedure Send(const AData: TBytes);
    procedure SendFinal(const AData: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    function AuthenticationChannelBinding: TBytes;
    procedure EmitConnected;
    procedure SetPeer(APeer: TMockTransport);
    property DropAuthentication: Boolean read FDropAuthentication write FDropAuthentication;
    property DropMessageType: TMessageType read FDropMessageType write FDropMessageType;
    property Disconnected: Boolean read FDisconnected;
    property DropPong: Boolean read FDropPong write FDropPong;
    property ChannelBindingByte: Byte read FChannelBindingByte
      write FChannelBindingByte;
    property CapabilityXorMask: Byte read FCapabilityXorMask
      write FCapabilityXorMask;
    property Sent: TByteArrayList read FSent;
    property Stopped: Boolean read FStopped;
  end;

  TMockSessionObserver = class(TObject, ILetsAssistSessionObserver)
  private
    FClipboardText: UTF8String;
    FLogLines: UTF8String;
    FCursorCount: Cardinal;
    FCursorState: TRemoteCursorState;
    FVideoFeedback: TVideoReceiverFeedback;
    FVideoFeedbackCount: Cardinal;
    FSenderActivity: TVideoSenderActivity;
    FSenderActivityCount: Cardinal;
    FLastMessage: TMessageType;
    FLastMessageDetail: string;
    FState: TSessionState;
  public
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure SessionClipboardTextReceived(const AText: UTF8String);
    procedure SessionLogLinesReceived(const ALines: UTF8String);
    procedure SessionRemoteCursorStateReceived(
      const AState: TRemoteCursorState);
    procedure SessionVideoReceiverFeedbackReceived(
      const AFeedback: TVideoReceiverFeedback);
    procedure SessionVideoSenderActivityReceived(const AActivity: TVideoSenderActivity);
    property SenderActivity: TVideoSenderActivity read FSenderActivity;
    property SenderActivityCount: Cardinal read FSenderActivityCount;
    property ClipboardText: UTF8String read FClipboardText;
    property LogLines: UTF8String read FLogLines;
    property CursorCount: Cardinal read FCursorCount;
    property CursorState: TRemoteCursorState read FCursorState;
    property VideoFeedback: TVideoReceiverFeedback read FVideoFeedback;
    property VideoFeedbackCount: Cardinal read FVideoFeedbackCount;
    property LastMessage: TMessageType read FLastMessage;
    property LastMessageDetail: string read FLastMessageDetail;
    property State: TSessionState read FState;
  end;

  TMockVideoObserver = class(TObject, ILetsAssistVideoTransportObserver)
  public
    procedure VideoTransportDataReceived(const AData: TBytes);
    procedure VideoTransportClosed;
  end;

  TMockVideoTransport = class(TObject, ILetsAssistVideoTransport)
  public
    Finished: Boolean;
    Observer: ILetsAssistVideoTransportObserver;
    Opened: Boolean;
    ResetCount: Cardinal;
    SendClosed: Boolean;
    SendFailure: string;
    SentBytes: QWord;
    procedure SetVideoObserver(AObserver: ILetsAssistVideoTransportObserver);
    procedure OpenVideoSend;
    procedure SendVideo(const AData: TBytes);
    procedure FinishVideoSend;
    procedure ResetVideo;
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoSendStatistics: TVideoTransportSendStatistics;
  end;

  TMockInputInjector = class(TInterfacedObject, IRemoteInputInjector)
  public
    Enabled: Boolean;
    InjectedCount: Cardinal;
    LastEvent: TRemoteInputEvent;
    procedure SetEnabled(AEnabled: Boolean);
    function IsEnabled: Boolean;
    procedure Inject(const AEvent: TRemoteInputEvent);
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TestAuthenticationThrottle;
const
  EXPECTED_DELAYS_MS: array[1..AUTHENTICATION_FAILURE_LIMIT] of QWord =
    (2000, 5000, 15000, 30000, 60000);
var
  Failure: Cardinal;
  Throttle: TAuthenticationThrottle;
begin
  Throttle := TAuthenticationThrottle.Create;
  try
    Check(Throttle.CanAttempt(1000),
      'New authentication throttle rejected an attempt');
    for Failure := 1 to AUTHENTICATION_FAILURE_LIMIT do
    begin
      Throttle.RecordFailure(1000);
      Check(Throttle.FailureCount = Failure,
        'Authentication failure count mismatch');
      Check(not Throttle.CanAttempt(1000),
        'Authentication throttle did not block a repeated attempt');
      Check(Throttle.RemainingDelayMs(1000) = EXPECTED_DELAYS_MS[Failure],
        'Authentication throttle progressive delay mismatch');
    end;
    Check(Throttle.RemainingDelayMs(1000) = 60000,
      'Authentication throttle maximum delay mismatch');
    Throttle.RecordFailure(1000);
    Check(Throttle.FailureCount = AUTHENTICATION_FAILURE_LIMIT,
      'Authentication failure count exceeded its bound');
    Check(Throttle.RemainingDelayMs(1000) = 60000,
      'Authentication throttle did not retain its maximum delay');
    Check(Throttle.CanAttempt(61000),
      'Authentication throttle did not expire its maximum delay');
    Throttle.RecordSuccess;
    Check((Throttle.FailureCount = 0) and Throttle.CanAttempt(1000),
      'Authentication success did not reset the throttle');
  finally
    Throttle.Free;
  end;
end;

function TMockTransport.CanSendDiagnostic: Boolean;
begin
  Result := not DiagnosticBlocked;
end;

function TMockTransport.TrySendDiagnostic(const AData: TBytes): Boolean;
begin
  Result := not DiagnosticBlocked;
  if Result then
  begin
    Inc(DiagnosticAccepted);
    Send(AData);
  end;
end;

function TMockTransport.ControlSendStatistics: TControlTransportStatistics;
begin
  Result := Default(TControlTransportStatistics);
end;

procedure TMockTransport.SetObserver(AObserver: ILetsAssistTransportObserver);
begin
  FObserver := AObserver;
end;

procedure TMockTransport.StartListener(APort: Word);
begin
  FState := tsListening;
end;

procedure TMockTransport.Connect(const AHost: string; APort: Word);
begin
  FState := tsConnecting;
end;

procedure TMockTransport.Send(const AData: TBytes);
var
  ForwardData: TBytes;
  Index: SizeInt;
begin
  Index := Length(FSent);
  SetLength(FSent, Index + 1);
  FSent[Index] := Copy(AData);
  if FDropAuthentication and
    (Length(AData) >= LETSASSIST_FRAME_HEADER_SIZE) and
    (AData[6] = 0) and (AData[7] = Ord(FDropMessageType)) then Exit;
  if FDropPong and
    (Length(AData) >= LETSASSIST_FRAME_HEADER_SIZE) and
    (AData[6] = 0) and (AData[7] = Ord(mtPong)) then
    Exit;
  if Assigned(FPeer) and Assigned(FPeer.FObserver) then
  begin
    ForwardData := Copy(AData);
    if (FCapabilityXorMask <> 0) and
      (Length(ForwardData) = LETSASSIST_FRAME_HEADER_SIZE +
      SizeOf(TSessionCapabilities)) and
      (ForwardData[6] = 0) and
      (ForwardData[7] = Ord(mtSessionCapabilities)) then
      ForwardData[High(ForwardData)] :=
        ForwardData[High(ForwardData)] xor FCapabilityXorMask;
    FPeer.FObserver.TransportDataReceived(ForwardData);
  end;
end;

procedure TMockTransport.SendFinal(const AData: TBytes);
begin
  FState := tsDisconnecting;
  if Assigned(FObserver) then
    FObserver.TransportStateChanged(tsDisconnecting, 'mock final send');
  Send(AData);
  FDisconnected := True;
  FState := tsDisconnecting;
end;

procedure TMockTransport.Disconnect;
begin
  FDisconnected := True;
  FState := tsDisconnecting;
end;

procedure TMockTransport.Stop;
begin
  FStopped := True;
  FState := tsIdle;
  if Assigned(FObserver) then
    FObserver.TransportStateChanged(tsIdle, 'mock stopped');
end;

function TMockTransport.State: TTransportState;
begin
  Result := FState;
end;

function TMockTransport.AuthenticationChannelBinding: TBytes;
var
  ByteValue: Byte;
begin
  Result := nil;
  if FChannelBindingByte = 0 then
    ByteValue := $11
  else
    ByteValue := FChannelBindingByte;
  SetLength(Result, LETSASSIST_AUTH_CHANNEL_BINDING_SIZE);
  FillChar(Result[0], Length(Result), ByteValue);
end;

procedure TMockTransport.EmitConnected;
begin
  FState := tsConnected;
  FObserver.TransportStateChanged(tsConnected, 'mock connected');
end;

procedure TMockTransport.SetPeer(APeer: TMockTransport);
begin
  FPeer := APeer;
end;

procedure TMockSessionObserver.SessionStateChanged(AState: TSessionState;
  const ADetail: string);
begin
  FState := AState;
end;

procedure TMockSessionObserver.SessionMessage(AMessageType: TMessageType;
  const ADetail: string);
begin
  FLastMessage := AMessageType;
  FLastMessageDetail := ADetail;
end;

procedure TMockSessionObserver.SessionClipboardTextReceived(
  const AText: UTF8String);
begin
  FClipboardText := AText;
end;

procedure TMockSessionObserver.SessionLogLinesReceived(
  const ALines: UTF8String);
begin
  FLogLines := FLogLines + ALines;
end;

procedure TMockSessionObserver.SessionRemoteCursorStateReceived(
  const AState: TRemoteCursorState);
begin
  FCursorState := AState;
  Inc(FCursorCount);
end;

procedure TMockSessionObserver.SessionVideoReceiverFeedbackReceived(
  const AFeedback: TVideoReceiverFeedback);
begin
  FVideoFeedback := AFeedback;
  Inc(FVideoFeedbackCount);
end;

procedure TMockSessionObserver.SessionVideoSenderActivityReceived(
  const AActivity: TVideoSenderActivity);
begin
  FSenderActivity := AActivity;
  Inc(FSenderActivityCount);
end;

procedure TMockVideoObserver.VideoTransportDataReceived(const AData: TBytes);
begin
end;

procedure TMockVideoObserver.VideoTransportClosed;
begin
end;

procedure TMockVideoTransport.SetVideoObserver(
  AObserver: ILetsAssistVideoTransportObserver);
begin
  Observer := AObserver;
end;

procedure TMockVideoTransport.OpenVideoSend;
begin
  Opened := True;
end;

procedure TMockVideoTransport.SendVideo(const AData: TBytes);
begin
  if SendFailure <> '' then
    raise Exception.Create(SendFailure);
  Inc(SentBytes, Length(AData));
end;

procedure TMockVideoTransport.FinishVideoSend;
begin
  Finished := True;
end;

procedure TMockVideoTransport.ResetVideo;
begin
  Inc(ResetCount);
  Observer := nil;
  Opened := False;
  Finished := False;
  SendClosed := False;
  SendFailure := '';
  SentBytes := 0;
end;

function TMockVideoTransport.VideoSendClosed: Boolean;
begin
  Result := SendClosed;
end;

function TMockVideoTransport.PendingVideoBytes: QWord;
begin
  Result := SentBytes;
end;

function TMockVideoTransport.VideoSendStatistics:
  TVideoTransportSendStatistics;
begin
  Result := Default(TVideoTransportSendStatistics);
  Result.TimestampMilliseconds := GetTickCount64;
  Result.PendingBytes := SentBytes;
  Result.SubmittedBytes := SentBytes;
end;

procedure TMockInputInjector.SetEnabled(AEnabled: Boolean);
begin
  Enabled := AEnabled;
end;

function TMockInputInjector.IsEnabled: Boolean;
begin
  Result := Enabled;
end;

procedure TMockInputInjector.Inject(const AEvent: TRemoteInputEvent);
begin
  if not Enabled then
    raise Exception.Create('Mock input injector is disabled');
  Inc(InjectedCount);
  LastEvent := AEvent;
end;

function CryptoLibraryName: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) +
    {$ifdef linux}'libletsassist_crypto.so'{$else}'letsassist_crypto.dll'{$endif};
end;

procedure ConnectPair(AServerSession, AClientSession: TSessionController;
  AServerTransport, AClientTransport: TMockTransport;
  const AServerCode, AClientCode: string);
begin
  AServerSession.Listen(45820, AServerCode);
  AClientSession.Connect('127.0.0.1', 45820);
  AServerTransport.EmitConnected;
  AClientTransport.EmitConnected;
  { An assistant connects without a password and stops once the peer has
    identified itself, which is the first moment asking for one means
    anything. The mock transports forward synchronously, so by here the
    negotiation has run to that pause and no further. }
  Check(AClientSession.AwaitingTemporaryPassword,
    'The assistant did not pause for a temporary password after the peer ' +
    'identified itself');
  Check(AClientSession.State = ssAwaitingPassword,
    'The assistant reached ' + SessionStateName(AClientSession.State) +
    ' instead of waiting for a password');
  AClientSession.SupplyTemporaryPassword(AClientCode);
  Check(not AClientSession.AwaitingTemporaryPassword,
    'The assistant is still waiting for a password after one was supplied');
end;

{ An assistant that was already listening abandons its listener to connect.
  The transport reports that stop as an idle state, and the notification can
  arrive after Connect has prepared the session - on a thread of its own, in
  the real transport. The session must still negotiate: it used to announce an
  empty capability set and send no nonce, so the peer had nothing to agree a
  codec against, and whether it happened at all depended on which thread ran
  first. }
{ Connecting stops the listener first, and the transport reports that stop as
  an idle state. The event reaches the user interface after the operator's
  request has already moved the session on, and acting on it there undid the
  request: the assistant lost the role the button press had set, so nothing
  started when the session became ready. }
procedure TestStaleIdleEventIsRecognised;
begin
  Check(SessionIdleIsFinal(ssIdle, ssIdle),
    'A session that is idle now was not treated as ended');
  Check(not SessionIdleIsFinal(ssIdle, ssConnecting),
    'An idle event was treated as final while the session was connecting');
  Check(not SessionIdleIsFinal(ssIdle, ssReady),
    'An idle event was treated as final while the session was ready');
  Check(not SessionIdleIsFinal(ssListening, ssIdle),
    'A state event that was not idle was treated as a session ending');
end;

{ Listening is the resting state. A session that ended used to leave the
  assisted machine unreachable until it was restarted, because listening was
  started once at launch and never again. }
procedure TestListeningResumesWhenIdle;
begin
  Check(ShouldResumeListening(True, ssIdle, 0),
    'An idle session did not resume listening');
  Check(not ShouldResumeListening(True, ssListening, 0),
    'A listener that is already up was started again');
  Check(not ShouldResumeListening(True, ssReady, 0),
    'A live session was interrupted to start listening');
  Check(not ShouldResumeListening(True, ssAwaitingPassword, 0),
    'A session waiting for a password was interrupted to start listening');
  Check(not ShouldResumeListening(True, ssIdle, 2000),
    'Listening resumed while an authentication retry delay was running');
  Check(not ShouldResumeListening(False, ssIdle, 0),
    'Listening resumed after the operator stopped it deliberately');
end;

procedure TestAbandonedListenerDoesNotWipeNegotiation;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  ClientVideo: TMockVideoTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
  ServerVideo: TMockVideoTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerVideo := TMockVideoTransport.Create;
  ClientVideo := TMockVideoTransport.Create;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto, ServerVideo);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto, ClientVideo);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ServerSession.Listen(45820, TEMPORARY_PASSWORD);
    ClientSession.Connect('127.0.0.1', 45820);
    { The listener the assistant just abandoned reports itself stopped, after
      Connect has already run, and the transport then reports the outgoing
      connection again - the exact sequence the real transport logged. }
    ClientSession.TransportStateChanged(tsIdle, 'Transport stopped');
    ClientSession.TransportStateChanged(tsConnecting, '127.0.0.1:45820');
    ServerTransport.EmitConnected;
    ClientTransport.EmitConnected;
    Check(ClientSession.State = ssAwaitingPassword,
      'A stopped listener left the assistant in ' +
      SessionStateName(ClientSession.State) +
      ' instead of a completed negotiation waiting for a password');
    ClientSession.SupplyTemporaryPassword(TEMPORARY_PASSWORD);
    Check(ServerObserver.State = ssAwaitingConsent,
      'The receiver did not authenticate a connection made from a stopped ' +
      'listener');
    { A second connection expires while the operator is still typing. The
      automatic listener must not inherit the assistant's pending prompt. }
    ServerSession.TransportStateChanged(tsIdle,'fixture close');
    ClientSession.TransportStateChanged(tsIdle,'fixture close');
    ServerSession.Listen(45820,TEMPORARY_PASSWORD);
    ClientSession.Connect('127.0.0.1',45820);
    ServerTransport.EmitConnected;ClientTransport.EmitConnected;
    Check(ClientSession.AwaitingTemporaryPassword,'Fixture did not await password');
    ClientSession.TransportStateChanged(tsDisconnecting,'expired');
    Check(not ClientSession.AwaitingTemporaryPassword,'Closing session still awaits password');
    ClientSession.TransportStateChanged(tsIdle,'expired');
    ClientSession.Listen(45821,TEMPORARY_PASSWORD);
    Check(not ClientSession.AwaitingTemporaryPassword,'Listener retained stale password prompt');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientVideo.Free;
    ServerVideo.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure CheckLateHeartbeats(Session: TSessionController; Transport: TMockTransport);
var SentBefore: Integer; I: Integer;
begin
  SentBefore := Length(Transport.Sent);
  for I := 1 to 3 do
  begin
    Session.TransportDataReceived(EncodeNonceMessage(mtPing, I));
    Session.TransportDataReceived(EncodeNonceMessage(mtPong, I));
  end;
  Check(Session.State = ssDisconnecting, 'Late heartbeat changed shutdown state');
  Check(Length(Transport.Sent) = SentBefore, 'Late heartbeat sent data during shutdown');
  Check(not Session.CheckHeartbeatTimeout(High(QWord)),
    'Late heartbeat restarted the heartbeat timer');
end;

procedure TestPrematureHeartbeatsRejected;
var Session: TSessionController; Transport: TMockTransport; Logger: TNullLogger;
  Crypto: TOpaqueCryptoLibrary; Kind: TMessageType; Closing: Boolean;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  try
    for Closing := False to True do
      for Kind := mtPing to mtPong do
      begin
        Transport := TMockTransport.Create;
        Session := TSessionController.Create(Transport, Logger, 'test', Crypto);
        try
          if Closing then Session.TransportStateChanged(tsDisconnecting, 'unauthenticated close');
          Session.TransportDataReceived(EncodeNonceMessage(Kind, 123));
          Check(Session.State = ssFailed,
            'Heartbeat without authenticated session was silently accepted');
        finally Session.Free; Transport.Free; end;
      end;
  finally Logger.Free; Crypto.Free; end;
end;

procedure TestHevcRoleNegotiation;
const Password='a1b2c3d4';
var Crypto: TOpaqueCryptoLibrary; Logger: TNullLogger;
    ServerTransport,ClientTransport: TMockTransport;
    ServerVideo,ClientVideo: TMockVideoTransport;
    ServerSession,ClientSession: TSessionController;
    CaseIndex: Integer; Expected: TNegotiatedVideoCodec;
begin
  Crypto:=TOpaqueCryptoLibrary.Create(CryptoLibraryName);Logger:=TNullLogger.Create;
  try
    for CaseIndex:=0 to 3 do begin
      ServerTransport:=TMockTransport.Create;ClientTransport:=TMockTransport.Create;
      ServerVideo:=TMockVideoTransport.Create;ClientVideo:=TMockVideoTransport.Create;
      ServerTransport.SetPeer(ClientTransport);ClientTransport.SetPeer(ServerTransport);
      { Case 0: correct roles. 1/2: old or unavailable sender/viewer.
        Case 3: HEVC available exclusively in the wrong roles. }
      ServerSession:=TSessionController.Create(ServerTransport,Logger,'receiver',Crypto,
        ServerVideo,nil,ServerTransport,CaseIndex in [0,2],CaseIndex=3);
      ClientSession:=TSessionController.Create(ClientTransport,Logger,'assistant',Crypto,
        ClientVideo,nil,ClientTransport,CaseIndex=3,CaseIndex in [0,1]);
      try
        ConnectPair(ServerSession,ClientSession,ServerTransport,ClientTransport,Password,Password);
        ServerSession.GrantConsent;
        if CaseIndex=0 then Expected:=nvcHevc else Expected:=nvcH264;
        Check((ServerSession.NegotiatedVideoCodec=Expected) and
          (ClientSession.NegotiatedVideoCodec=Expected),'Role-aware HEVC negotiation failed');
      finally
        ClientSession.Free;ServerSession.Free;
        ClientTransport.Free;ServerTransport.Free;ClientVideo.Free;ServerVideo.Free;
      end;
    end;
  finally Logger.Free;Crypto.Free;end;
end;

procedure TMockTransport.SetFileHandler(Handler:TFilePacketHandler);
begin FileHandler:=Handler; end;
procedure TMockTransport.SetFileForeground(Foreground:Boolean);
begin end;
function TMockTransport.TrySendFile(const Data:TBytes):Boolean;
var Decoder:TProtocolDecoder; Frame:TProtocolFrame;
begin
  Result:=not DiagnosticBlocked; if not Result then Exit;
  Decoder:=TProtocolDecoder.Create;
  try Decoder.Append(Data); if Decoder.TryReadFrame(Frame) and Assigned(FPeer.FileHandler) then FPeer.FileHandler(DecodeTextPayload(Frame));
  finally Decoder.Free; end;
end;
procedure TestClipboardCapability;
var
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  R, T: TMockTransport;
  Receiver, Technician: TSessionController;
  Observer: TMockSessionObserver;
  ReceiverMask, TechnicianMask: QWord;
  CaseIndex: Integer;
  Rejected: Boolean;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  try
    for CaseIndex := 0 to 1 do
    begin
      ReceiverMask := High(QWord); TechnicianMask := High(QWord);
      if CaseIndex = 0 then ReceiverMask := ReceiverMask and not LETSASSIST_CAPABILITY_CLIPBOARD_TEXT
      else TechnicianMask := TechnicianMask and not LETSASSIST_CAPABILITY_CLIPBOARD_TEXT;
      R := TMockTransport.Create; T := TMockTransport.Create;
      R.SetPeer(T); T.SetPeer(R);
      Observer := TMockSessionObserver.Create;
      Receiver := TSessionController.Create(R, Logger, 'receiver', Crypto,
        nil, nil, nil, False, False, nil, ReceiverMask);
      Technician := TSessionController.Create(T, Logger, 'technician', Crypto,
        nil, nil, nil, False, False, nil, TechnicianMask);
      try
        Receiver.SetObserver(Observer);
        ConnectPair(Receiver, Technician, R, T, 'a1b2c3d4', 'a1b2c3d4');
        Receiver.GrantConsent;
        Check(not Receiver.CanExchangeClipboard and not Technician.CanExchangeClipboard,
          'Clipboard requires support from both peers');
        Rejected := False;
        try Technician.SendClipboardText('blocked');
        except on E: Exception do Rejected := True; end;
        Check(Rejected, 'Clipboard sent without negotiated capability');
        Receiver.TransportDataReceived(EncodeClipboardText('blocked'));
        Check(Observer.ClipboardText = '', 'Unnegotiated incoming clipboard applied');
      finally
        Technician.Free; Receiver.Free; Observer.Free; T.Free; R.Free;
      end;
    end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS clipboard capability required at both peers for sending and receiving.');
end;

procedure TestFileCapability;
var Crypto:TOpaqueCryptoLibrary; Logger:TNullLogger;
  R,T:TMockTransport; Receiver,Technician:TSessionController;
  RO,TO_:TMockSessionObserver; Enabled:Integer;
begin
  Crypto:=TOpaqueCryptoLibrary.Create(CryptoLibraryName); Logger:=TNullLogger.Create;
  try
    for Enabled:=0 to 1 do begin
      R:=TMockTransport.Create; T:=TMockTransport.Create; R.SetPeer(T); T.SetPeer(R);
      RO:=TMockSessionObserver.Create; TO_:=TMockSessionObserver.Create;
      Receiver:=TSessionController.Create(R,Logger,'receiver',Crypto,nil,nil,R,False,False,R);
      Technician:=TSessionController.Create(T,Logger,'technician',Crypto,nil,nil,T,False,False,T);
      try
        Receiver.OnFileMessage:=@RO.SessionLogLinesReceived;
        if Enabled=1 then Technician.OnFileMessage:=@TO_.SessionLogLinesReceived;
        Check(not Receiver.SendFileMessage('{}'),'File packet sent before authentication');
        Receiver.TransportDataReceived(EncodeTextMessage(mtFileTransfer,'{}'));
        Check(RO.LogLines='','Pre-authentication file data dispatched');
        ConnectPair(Receiver,Technician,R,T,'a1b2c3d4','a1b2c3d4');
        Check(not Technician.SendFileMessage('{}'),'File packet sent before session consent');
        Receiver.GrantConsent;
        Check(Receiver.FilesNegotiated=(Enabled=1),'File capability negotiation failed');
        Check(Receiver.SendFileMessage('{"op":"access"}')=(Enabled=1),'File message negotiation bypass');
        if Enabled=1 then begin
          Check(TO_.LogLines='{"op":"access"}','File packet not delivered');
          Check(Receiver.SendFileMessage(StringOfChar('x',45000)),'Large file packet rejected');
          Check(Copy(TO_.LogLines,Length(TO_.LogLines)-44999,45000)=StringOfChar('x',45000),'Large file packet truncated');
          R.DiagnosticBlocked:=True;
          Check(not Receiver.SendFileMessage('{}'),'Files bypassed transport backpressure');
          R.DiagnosticBlocked:=False;
          Check(not Receiver.SendFileMessage(StringOfChar('x',60001)),'Oversized file packet admitted');
        end;
        Receiver.Disconnect('test');
        RO.SessionLogLinesReceived('');
        Receiver.TransportDataReceived(EncodeTextMessage(mtFileTransfer,'{}'));
        Check(RO.LogLines='','Late file packet dispatched');
        Check(not Receiver.SendFileMessage('{}'),'File packet sent after disconnect');
      finally Technician.Free; Receiver.Free; RO.Free; TO_.Free; R.Free; T.Free; end;
    end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS file capability: authentication, session consent, support negotiation, size bounds, transport backpressure and late packets.');
end;
procedure TestWallpaperCapability;
var Crypto: TOpaqueCryptoLibrary; Logger: TNullLogger;
  R, T: TMockTransport; Receiver, Technician: TSessionController;
  RO, TO_: TMockSessionObserver; Enabled: Integer;
  Injector: IRemoteInputInjector;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName); Logger := TNullLogger.Create;
  try
    for Enabled := 0 to 2 do begin
      R := TMockTransport.Create; T := TMockTransport.Create; R.SetPeer(T); T.SetPeer(R);
      RO := TMockSessionObserver.Create; TO_ := TMockSessionObserver.Create;
      Injector := TMockInputInjector.Create;
      Receiver := TSessionController.Create(R, Logger, 'receiver', Crypto, nil, Injector, R);
      Technician := TSessionController.Create(T, Logger, 'technician', Crypto, nil, nil, T);
      try
        Receiver.OnWallpaperMessage := @RO.SessionLogLinesReceived;
        if Enabled > 0 then Technician.OnWallpaperMessage := @TO_.SessionLogLinesReceived;
        { A Mac viewer has no local wallpaper backend. It must still negotiate
          with Windows, but advertise no such backend when receiving. }
        Technician.WallpaperReceiveSupported := False;
        if Enabled = 2 then Receiver.WallpaperReceiveSupported := False;
        Receiver.TransportDataReceived(EncodeTextMessage(mtDesktopWallpaper, 'hide'));
        Check(RO.LogLines = '', 'Wallpaper request admitted before authentication');
        ConnectPair(Receiver, Technician, R, T, 'a1b2c3d4', 'a1b2c3d4');
        Check(not Technician.SendWallpaperMessage('hide'), 'Wallpaper request admitted before consent');
        Receiver.GrantConsent;
        Check(Receiver.WallpaperNegotiated = (Enabled = 1), 'Wallpaper capability mismatch');
        Check(not Technician.SendWallpaperMessage('hide'), 'Wallpaper request admitted before control grant');
        Receiver.TransportDataReceived(EncodeTextMessage(mtDesktopWallpaper, 'hide'));
        Check(RO.LogLines = '', 'Incoming wallpaper request bypassed control grant');
        Technician.RequestControl; Receiver.GrantControl;
        Check(Technician.SendWallpaperMessage('hide') = (Enabled = 1), 'Negotiated wallpaper request failed');
        if Enabled = 1 then begin
          Check(RO.LogLines = 'hide', 'Wallpaper request not delivered');
          Check(Receiver.SendWallpaperMessage('hidden'), 'Wallpaper response failed');
          Check(TO_.LogLines = 'hidden', 'Wallpaper response not delivered');
        end;
        Check(not Receiver.SendWallpaperMessage('hide'), 'Receiver sent a wallpaper request');
        Check(not Technician.SendWallpaperMessage('hidden'), 'Assistant forged wallpaper state');
        RO.FLogLines := '';
        Receiver.TransportDataReceived(EncodeTextMessage(mtDesktopWallpaper, StringOfChar('x', 17)));
        Receiver.TransportDataReceived(EncodeTextMessage(mtDesktopWallpaper, 'invalid'));
        Check(RO.LogLines = '', 'Invalid wallpaper payload admitted');
        Receiver.Disconnect('wallpaper test');
        Receiver.TransportDataReceived(EncodeTextMessage(mtDesktopWallpaper, 'hide'));
        Check(RO.LogLines = '', 'Late wallpaper request dispatched');
      finally Technician.Free; Receiver.Free; RO.Free; TO_.Free; R.Free; T.Free; Injector := nil; end;
    end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS wallpaper protocol: viewer-only support, absent receiver backend, capability, authentication, consent, control grant, roles, bounds and late messages.');
end;
procedure TestCodecSelectionCapability;
var Crypto:TOpaqueCryptoLibrary;Logger:TNullLogger;
 R,T:TMockTransport;RV,TV:TMockVideoTransport;Receiver,Technician:TSessionController;
 RO,TO_:TMockSessionObserver;Enabled:Integer;Request:UTF8String;
begin
 Crypto:=TOpaqueCryptoLibrary.Create(CryptoLibraryName);Logger:=TNullLogger.Create;
 try for Enabled:=0 to 1 do begin
   R:=TMockTransport.Create;T:=TMockTransport.Create;R.SetPeer(T);T.SetPeer(R);
   RV:=TMockVideoTransport.Create;TV:=TMockVideoTransport.Create;
   RO:=TMockSessionObserver.Create;TO_:=TMockSessionObserver.Create;
   Receiver:=TSessionController.Create(R,Logger,'receiver',Crypto,RV,nil,R,True,True);
   Technician:=TSessionController.Create(T,Logger,'technician',Crypto,TV,nil,T,True,True);
   try
     Receiver.ConfigureCodecSelection([vcpH264Hardware,vcpHevcHardware,vcpHevcSoftware],[vcpH264Hardware,vcpHevcHardware,vcpHevcSoftware],True);
     Technician.ConfigureCodecSelection([vcpH264Hardware,vcpHevcHardware,vcpHevcSoftware],[vcpH264Hardware,vcpHevcHardware,vcpHevcSoftware],False);
     Receiver.OnVideoCodecMessage:=@RO.SessionLogLinesReceived;
     if Enabled=1 then Technician.OnVideoCodecMessage:=@TO_.SessionLogLinesReceived;
     Request:=EncodeCodecCommand(ccRequest,1,vcpHevcHardware);
     Receiver.TransportDataReceived(EncodeTextMessage(mtVideoCodec,Request));
     Check(RO.LogLines='','Codec admitted before authentication');
     ConnectPair(Receiver,Technician,R,T,'a1b2c3d4','a1b2c3d4');
     Check((Receiver.NegotiatedVideoCodec=nvcH264) and (Technician.NegotiatedVideoCodec=nvcH264),'Authenticated conservative default/legacy H264');
     Check(not Technician.SendVideoCodecMessage(Request),'Codec admitted before session ready');
     Receiver.GrantConsent;
     Check((Receiver.LocalCapabilities and LETSASSIST_CAPABILITY_HEVC_SOFTWARE)=0,
       'Receiver advertised removed HEVC software encoder');
     if Enabled=1 then Check((Technician.LocalCapabilities and LETSASSIST_CAPABILITY_HEVC_SOFTWARE)<>0,
       'Assistant lost HEVC software decoder capability');
     Check(Receiver.CodecSelectionNegotiated=(Enabled=1),'Codec feature capability gate');
     Check(Technician.SendVideoCodecMessage(Request)=(Enabled=1),'Codec request channel');
     if Enabled=1 then begin
       Check(RO.LogLines=Request,'Codec request delivered');
       Check(Receiver.SendVideoCodecMessage(EncodeCodecCommand(ccApplied,1,vcpHevcHardware)),'Codec acknowledgement');
       Check(TO_.LogLines='applied:1:3','Codec acknowledgement delivered');
       TO_.FLogLines:='';
       Check(Receiver.SendVideoCodecMessage(EncodeCodecCommand(ccBackend,1,vcpH264Hardware)),'Sender backend status channel');
       Check(TO_.LogLines=EncodeCodecCommand(ccBackend,1,vcpH264Hardware),'Sender backend status delivered');
       Check(not Technician.SendVideoCodecMessage(EncodeCodecCommand(ccBackend,1,vcpH264Hardware)),'Assistant cannot forge backend status');
       Receiver.ConfirmCodecProfile(vcpHevcHardware);Technician.ConfirmCodecProfile(vcpHevcHardware);
       Check((Receiver.NegotiatedVideoCodec=nvcHevc) and (Technician.NegotiatedVideoCodec=nvcHevc),'Explicit HEVC overrides conservative default');
     end;
     Check(not Receiver.SendVideoCodecMessage(Request),'Receiver cannot request codec');
     Check(not Technician.SendVideoCodecMessage('applied:1:3'),'Assistant cannot forge applied codec');
     RO.FLogLines:='';Receiver.TransportDataReceived(EncodeTextMessage(mtVideoCodec,StringOfChar('x',41)));
     Check(RO.LogLines='','Oversized codec request dispatched');
     Receiver.Disconnect('codec fixture');Receiver.TransportDataReceived(EncodeTextMessage(mtVideoCodec,Request));
     Check(RO.LogLines='','Late codec request dispatched');
   finally Technician.Free;Receiver.Free;RO.Free;TO_.Free;RV.Free;TV.Free;R.Free;T.Free;end;
 end;finally Logger.Free;Crypto.Free;end;
 WriteLn('PASS authenticated codec catalog, conservative legacy default, command roles/bounds, manual override and close');
end;

procedure TestVideoQualityCapability;
var Crypto: TOpaqueCryptoLibrary; Logger: TNullLogger;
  R, T: TMockTransport; Receiver, Technician: TSessionController;
  RO, TO_: TMockSessionObserver; Enabled: Integer;
  Injector: IRemoteInputInjector;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName); Logger := TNullLogger.Create;
  try
    for Enabled := 0 to 1 do begin
      R := TMockTransport.Create; T := TMockTransport.Create; R.SetPeer(T); T.SetPeer(R);
      RO := TMockSessionObserver.Create; TO_ := TMockSessionObserver.Create;
      Injector := TMockInputInjector.Create;
      Receiver := TSessionController.Create(R, Logger, 'receiver', Crypto, nil, Injector, R);
      Technician := TSessionController.Create(T, Logger, 'technician', Crypto, nil, nil, T);
      try
        Receiver.OnVideoQualityMessage := @RO.SessionLogLinesReceived;
        if Enabled = 1 then Technician.OnVideoQualityMessage := @TO_.SessionLogLinesReceived;
        Receiver.TransportDataReceived(EncodeTextMessage(mtVideoQuality, 'balanced'));
        Check(RO.LogLines = '', 'VideoQuality request admitted before authentication');
        ConnectPair(Receiver, Technician, R, T, 'a1b2c3d4', 'a1b2c3d4');
        Check(not Technician.SendVideoQualityMessage('balanced'), 'VideoQuality request admitted before consent');
        Receiver.GrantConsent;
        Check(Receiver.VideoQualityNegotiated = (Enabled = 1), 'VideoQuality capability mismatch');

        Check(Technician.SendVideoQualityMessage('balanced') = (Enabled = 1), 'Negotiated video quality request failed');
        if Enabled = 1 then begin
          Check(RO.LogLines = 'balanced', 'VideoQuality request not delivered');
          Check(Receiver.SendVideoQualityMessage('ok:balanced'), 'VideoQuality response failed');
          Check(TO_.LogLines = 'ok:balanced', 'VideoQuality response not delivered');
        end;
        Check(not Receiver.SendVideoQualityMessage('balanced'), 'Receiver sent a video quality request');
        Check(not Technician.SendVideoQualityMessage('ok:balanced'), 'Assistant forged video quality state');
        RO.FLogLines := '';
        Receiver.TransportDataReceived(EncodeTextMessage(mtVideoQuality, StringOfChar('x', 17)));
        Receiver.TransportDataReceived(EncodeTextMessage(mtVideoQuality, 'invalid'));
        Check(RO.LogLines = '', 'Invalid video quality payload admitted');
        Receiver.Disconnect('video quality test');
        Receiver.TransportDataReceived(EncodeTextMessage(mtVideoQuality, 'balanced'));
        Check(RO.LogLines = '', 'Late video quality request dispatched');
      finally Technician.Free; Receiver.Free; RO.Free; TO_.Free; R.Free; T.Free; Injector := nil; end;
    end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS video quality protocol: capability, authentication, consent, roles, bounds and late messages.');
end;
procedure TestScreenResolutionCapability;
var Crypto: TOpaqueCryptoLibrary; Logger: TNullLogger;
  R, T: TMockTransport; Receiver, Technician: TSessionController;
  RO, TO_: TMockSessionObserver; Enabled: Integer;
  Injector: IRemoteInputInjector;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName); Logger := TNullLogger.Create;
  try
    for Enabled := 0 to 1 do begin
      R := TMockTransport.Create; T := TMockTransport.Create; R.SetPeer(T); T.SetPeer(R);
      RO := TMockSessionObserver.Create; TO_ := TMockSessionObserver.Create;
      Injector := TMockInputInjector.Create;
      Receiver := TSessionController.Create(R, Logger, 'receiver', Crypto, nil, Injector, R);
      Technician := TSessionController.Create(T, Logger, 'technician', Crypto, nil, nil, T);
      try
        Receiver.ScreenResolutionReceiveSupported:=True;
        Receiver.OnScreenResolutionMessage := @RO.SessionLogLinesReceived;
        if Enabled = 1 then Technician.OnScreenResolutionMessage := @TO_.SessionLogLinesReceived;
        Receiver.TransportDataReceived(EncodeTextMessage(mtScreenResolution, 'list|1'));
        Check(RO.LogLines = '', 'ScreenResolution request admitted before authentication');
        ConnectPair(Receiver, Technician, R, T, 'a1b2c3d4', 'a1b2c3d4');
        Check(not Technician.SendScreenResolutionMessage('list|1'), 'ScreenResolution request admitted before consent');
        Receiver.GrantConsent;
        Check(Receiver.ScreenResolutionNegotiated = (Enabled = 1), 'ScreenResolution capability mismatch');

        Check(not Technician.SendScreenResolutionMessage('list|1'), 'Resolution request before control grant');
        Technician.RequestControl;Receiver.GrantControl;
        Check(Technician.SendScreenResolutionMessage('list|1') = (Enabled = 1), 'Negotiated screen resolution request failed');
        if Enabled = 1 then begin
          Check(RO.LogLines = 'list|1', 'ScreenResolution request not delivered');
          Check(Receiver.SendScreenResolutionMessage('catalog|1|1|1|1280,720,1280,720'), 'ScreenResolution response failed');
          Check(TO_.LogLines = 'catalog|1|1|1|1280,720,1280,720', 'ScreenResolution response not delivered');
          TO_.FLogLines:='';
          Check(Receiver.SendScreenResolutionMessage('layout|1|800|24'), 'Assisted desktop layout not sent');
          Check(TO_.LogLines='layout|1|800|24','Assisted desktop layout not delivered');
          Check(not Receiver.SendScreenResolutionMessage('layout|1|800|201'), 'Invalid layout bounds admitted');
        end;
        Check(not Technician.SendScreenResolutionMessage('layout|1|800|24'), 'Assistant forged assisted desktop layout');
        Check(not Receiver.SendScreenResolutionMessage('list|1'), 'Receiver sent a screen resolution request');
        Check(not Technician.SendScreenResolutionMessage('catalog|1|1|1|1280,720,1280,720'), 'Assistant forged screen resolution state');
        RO.FLogLines := '';
        Receiver.TransportDataReceived(EncodeTextMessage(mtScreenResolution, StringOfChar('x', 8193)));
        Receiver.TransportDataReceived(EncodeTextMessage(mtScreenResolution, 'invalid'));
        Check(RO.LogLines = '', 'Invalid screen resolution payload admitted');
        Receiver.Disconnect('screen resolution test');
        Receiver.TransportDataReceived(EncodeTextMessage(mtScreenResolution, 'list|1'));
        Check(RO.LogLines = '', 'Late screen resolution request dispatched');
      finally Technician.Free; Receiver.Free; RO.Free; TO_.Free; R.Free; T.Free; Injector := nil; end;
    end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS screen resolution protocol: capability, authentication, consent, roles, bounds and late messages.');
end;
procedure TestCursorImageCompatibility;
var Crypto:TOpaqueCryptoLibrary;Logger:TNullLogger;R,T:TMockTransport;
  Receiver,Technician:TSessionController;RO,TO_:TMockSessionObserver;
  RV,TV:TMockVideoTransport;State:TRemoteCursorState;
  Scenario:Integer;ReceiverMask,TechnicianMask:TSessionCapabilities;
begin
  Crypto:=TOpaqueCryptoLibrary.Create(CryptoLibraryName);Logger:=TNullLogger.Create;
  try
    for Scenario:=0 to 2 do begin
      R:=TMockTransport.Create;T:=TMockTransport.Create;R.SetPeer(T);T.SetPeer(R);
      RO:=TMockSessionObserver.Create;TO_:=TMockSessionObserver.Create;
      RV:=TMockVideoTransport.Create;TV:=TMockVideoTransport.Create;
      ReceiverMask:=High(QWord);TechnicianMask:=High(QWord);
      if Scenario=1 then ReceiverMask:=ReceiverMask and not LETSASSIST_CAPABILITY_CURSOR_IMAGES;
      if Scenario=2 then TechnicianMask:=TechnicianMask and not LETSASSIST_CAPABILITY_CURSOR_IMAGES;
      Receiver:=TSessionController.Create(R,Logger,'receiver',Crypto,RV,nil,nil,False,False,nil,ReceiverMask);
      Technician:=TSessionController.Create(T,Logger,'technician',Crypto,TV,nil,nil,False,False,nil,TechnicianMask);
      try
        Receiver.SetObserver(RO);Technician.SetObserver(TO_);
        ConnectPair(Receiver,Technician,R,T,'a1b2c3d4','a1b2c3d4');Receiver.GrantConsent;
        State:=Default(TRemoteCursorState);State.Visible:=True;State.Shape:=rcsSizeWE;
        State.Width:=32;State.Height:=32;State.ImageWidth:=2;State.ImageHeight:=2;
        SetLength(State.ImagePixels,16);State.ImagePixels[3]:=255;
        State.ImageID:=CursorImageFingerprint(State);
        Receiver.SendRemoteCursorState(State);
        if Scenario=0 then begin
          Check((TO_.CursorState.ImageID=State.ImageID) and (Length(TO_.CursorState.ImagePixels)=16),
            'New peers lost original cursor image');
          Inc(State.NormalizedX);Receiver.SendRemoteCursorState(State);
          Check(Length(R.FSent[High(R.FSent)])=LETSASSIST_FRAME_HEADER_SIZE+REMOTE_CURSOR_IMAGE_HEADER,
            'Position update sent full artwork');
          Receiver.TransportStateChanged(tsIdle,'fixture close');Technician.TransportStateChanged(tsIdle,'fixture close');
          ConnectPair(Receiver,Technician,R,T,'a1b2c3d4','a1b2c3d4');Receiver.GrantConsent;
          Receiver.SendRemoteCursorState(State);
          Check(Length(R.FSent[High(R.FSent)])=LETSASSIST_FRAME_HEADER_SIZE+REMOTE_CURSOR_IMAGE_HEADER+16,
            'Reconnected session referenced stale artwork');
        end else begin
          Check((TO_.CursorState.ImageID=0) and (TO_.CursorState.Shape=rcsSizeWE) and
            (Length(R.FSent[High(R.FSent)])=LETSASSIST_FRAME_HEADER_SIZE+REMOTE_CURSOR_WIRE_SIZE),
            'Legacy peer did not retain version 2 cursor fallback');
          Technician.TransportDataReceived(EncodeFrame(mtRemoteCursorState,EncodeRemoteCursorImageState(State,True)));
          Check(Technician.State=ssFailed,'Unnegotiated cursor artwork was accepted');
        end;
      finally
        Technician.Free;Receiver.Free;TO_.Free;RO.Free;TV.Free;RV.Free;T.Free;R.Free;
      end;
    end;
  finally Logger.Free;Crypto.Free;end;
  WriteLn('PASS cursor images: negotiated artwork, movement references, reconnect reset, both legacy roles and unnegotiated rejection.');
end;

procedure TestDiagnosticLogConsent;
var Crypto: TOpaqueCryptoLibrary; Logger: TNullLogger;
  Receiver, Technician: TSessionController; R, T: TMockTransport;
  RO, TO_: TMockSessionObserver; ReceiverChoice, TechnicianChoice: Integer;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  try
    for ReceiverChoice := 0 to 1 do
      for TechnicianChoice := 0 to 1 do
      begin
        R := TMockTransport.Create; T := TMockTransport.Create;
        R.SetPeer(T); T.SetPeer(R);
        RO := TMockSessionObserver.Create; TO_ := TMockSessionObserver.Create;
        Receiver := TSessionController.Create(R, Logger, 'receiver', Crypto);
        Technician := TSessionController.Create(T, Logger, 'technician', Crypto);
        try
          Check(not Receiver.DiagnosticLogSharingEnabled, 'Diagnostic default is not off');
          Receiver.DiagnosticLogSharingEnabled := ReceiverChoice = 1;
          Technician.DiagnosticLogSharingEnabled := TechnicianChoice = 1;
          Receiver.SetObserver(RO); Technician.SetObserver(TO_);
          ConnectPair(Receiver, Technician, R, T, 'a1b2c3d4', 'a1b2c3d4');
          Receiver.GrantConsent;
          Check((Receiver.State = ssReady) and (Technician.State = ssReady), 'Consent broke session');
          Check(Receiver.DiagnosticLogsNegotiated = (ReceiverChoice = 1), 'Receiver choice not respected');
          Check(Technician.DiagnosticLogsNegotiated = (ReceiverChoice = 1), 'Technician preference affected consent');
          Check(Receiver.SendLogLines('diagnostic line') = (ReceiverChoice = 1), 'Legacy log bypassed consent');
          Check(Technician.SendLogLines('@LA1|H|0123456789ABCDEF0123456789ABCDEF') = (ReceiverChoice = 1), 'Archive bypassed consent');
          if ReceiverChoice = 0 then
          begin
            Technician.TransportDataReceived(EncodeLogLines('unsolicited legacy'));
            Receiver.TransportDataReceived(EncodeLogLines('@LA1|H|0123456789ABCDEF0123456789ABCDEF'));
            Check((RO.LogLines = '') and (TO_.LogLines = ''), 'Disabled receiver dispatched logs');
            Check((Receiver.State = ssReady) and (Technician.State = ssReady), 'Unsolicited logs broke session');
          end;
        finally
          Technician.Free; Receiver.Free; TO_.Free; RO.Free; T.Free; R.Free;
        end;
      end;
  finally Logger.Free; Crypto.Free; end;
  WriteLn('PASS diagnostic log consent: default off, receiver authority, technician preference ignored, raw/archive ingress blocked.');
end;
{ Drop each leg independently. No sleeping: monotonic future ticks exercise the
  deadline while genuine OPAQUE validates state transitions and reentrant sends. }
procedure TestAuthenticationDeadlines;
const
  PASSWORD = 'a1b2c3d4';
  DROPPED: array[1..4] of TMessageType = (mtOpaqueCredentialRequest,
    mtOpaqueCredentialResponse, mtOpaqueCredentialFinalization,
    mtAuthenticationSuccess);
var
  Scenario, BeforeCount: Integer;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerTransport, ClientTransport: TMockTransport;
  ServerSession, ClientSession: TSessionController;
  Tick: QWord;
begin
  for Scenario := 0 to 5 do
  begin
    Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
    Logger := TNullLogger.Create;
    ServerTransport := TMockTransport.Create;
    ClientTransport := TMockTransport.Create;
    ServerTransport.SetPeer(ClientTransport);
    ClientTransport.SetPeer(ServerTransport);
    ServerSession := TSessionController.Create(ServerTransport, Logger, 'receiver', Crypto);
    ClientSession := TSessionController.Create(ClientTransport, Logger, 'assistant', Crypto);
    try
      ServerSession.Listen(45820, PASSWORD);
      ClientSession.Connect('127.0.0.1', 45820);
      ServerTransport.EmitConnected;
      ClientTransport.EmitConnected;
      Tick := GetTickCount64;
      Check(ClientSession.AwaitingTemporaryPassword, 'Missing password prompt');
      Check(not ClientSession.CheckAuthenticationTimeout(Tick + 90000),
        'Assistant applied the short OPAQUE timeout while the human was typing');
      Check(not ServerSession.CheckAuthenticationTimeout(Tick + 90000),
        'Receiver applied the short OPAQUE timeout before receiving a request');
      if Scenario = 0 then
      begin
        Check(ClientSession.CheckAuthenticationTimeout(Tick + SESSION_PASSWORD_WAIT_TIMEOUT_MS),
          'QUIC keepalive allowed an indefinite human password wait');
        Check(ServerSession.CheckAuthenticationTimeout(Tick + SESSION_PASSWORD_WAIT_TIMEOUT_MS),
          'Receiver retained an idle unauthenticated reservation');
      end
      else
      begin
        if Scenario in [1, 3] then
        begin
          ClientTransport.DropAuthentication := True;
          ClientTransport.DropMessageType := DROPPED[Scenario];
        end
        else if Scenario in [2, 4] then
        begin
          ServerTransport.DropAuthentication := True;
          ServerTransport.DropMessageType := DROPPED[Scenario];
        end;
        ClientSession.SupplyTemporaryPassword(PASSWORD);
        Tick := GetTickCount64;
        if Scenario = 5 then
        begin
          Check(not ClientSession.CheckAuthenticationTimeout(Tick + 300000),
            'Completed OPAQUE retained a deadline during consent');
          Check(not ServerSession.CheckAuthenticationTimeout(Tick + 300000),
            'Receiver retained a deadline after authenticated finalization');
          ServerSession.GrantConsent;
          Check((ClientSession.State = ssReady) and (ServerSession.State = ssReady),
            'Successful authentication failed to become ready');
          Check(not ClientSession.CheckAuthenticationTimeout(Tick + 300000),
            'Authentication deadline leaked into a ready session');
        end
        else
        begin
          Check(not ClientSession.CheckAuthenticationTimeout(Tick + 10000),
            'OPAQUE deadline expired prematurely');
          BeforeCount := Length(ClientTransport.Sent);
          Check(ClientSession.CheckAuthenticationTimeout(Tick + SESSION_AUTHENTICATION_TIMEOUT_MS),
            'Assistant failed to bound an incomplete OPAQUE exchange');
          Check(ClientTransport.Disconnected and (Length(ClientTransport.Sent) = BeforeCount),
            'Deadline queued a final message behind the stalled send');
          Check(not ClientSession.CheckAuthenticationTimeout(Tick + 300000),
            'Authentication timeout was triggered twice');
          if Scenario = 1 then
            Check(not ServerSession.CheckAuthenticationTimeout(Tick + 60000),
              'Receiver shortened password entry when the first request was lost')
          else if Scenario = 4 then
            Check(not ServerSession.CheckAuthenticationTimeout(Tick + 300000),
              'Receiver timed out after completing authentication')
          else
            Check(ServerSession.CheckAuthenticationTimeout(Tick + SESSION_AUTHENTICATION_TIMEOUT_MS),
              'Receiver did not bound an OPAQUE exchange that had actually started');
        end;
      end;
      ServerTransport.Stop;
      ClientTransport.Stop;
      Check(not ClientSession.CheckAuthenticationTimeout(GetTickCount64 + 300000),
        'Closed assistant retained the old deadline');
      Check(not ServerSession.CheckAuthenticationTimeout(GetTickCount64 + 300000),
        'Closed receiver retained the old deadline');
    finally
      ClientSession.Free;
      ServerSession.Free;
      ClientTransport.Free;
      ServerTransport.Free;
      Logger.Free;
      Crypto.Free;
    end;
  end;
end;

procedure TestAuthenticatedNegotiationAndHeartbeat;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  ClientVideo: TMockVideoTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  InputEvent: TRemoteInputEvent;
  InputInjector: TMockInputInjector;
  InputInjectorInterface: IRemoteInputInjector;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
  ServerVideo: TMockVideoTransport;
  VideoData: TBytes;
  VideoObserver: TMockVideoObserver;
  VideoSendFailureReported: Boolean;
  VideoWireSink: TSessionVideoWireSink;
  VideoRejectedBeforeConsent: Boolean;
  ClipboardRejectedBeforeConsent: Boolean;
  ClipboardSample: UTF8String;
  LogSample: UTF8String;
  CursorState: TRemoteCursorState;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerVideo := TMockVideoTransport.Create;
  ClientVideo := TMockVideoTransport.Create;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  VideoObserver := TMockVideoObserver.Create;
  InputInjector := TMockInputInjector.Create;
  InputInjectorInterface := InputInjector;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto, ServerVideo, InputInjectorInterface, ServerTransport);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto, ClientVideo, nil, ClientTransport);
  try
    ServerSession.DiagnosticLogSharingEnabled := True;
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, TEMPORARY_PASSWORD, TEMPORARY_PASSWORD);
    Check(ServerObserver.State = ssAwaitingConsent,
      'Receiver did not wait for local consent');
    Check(ClientObserver.State = ssAwaitingConsent,
      'Assistant did not wait for receiver consent');
    Check(ServerSession.CanGrantConsent,
      'Receiver did not expose the authenticated consent request');
    Check(not ClientSession.CanExchangeClipboard and not ServerSession.CanExchangeClipboard,
      'Clipboard access enabled before session readiness');
    ClipboardRejectedBeforeConsent := False;
    try
      ClientSession.SendClipboardText('must not arrive');
    except
      on E: Exception do ClipboardRejectedBeforeConsent := True;
    end;
    Check(ClipboardRejectedBeforeConsent,
      'Clipboard text was sent before consent');
    VideoRejectedBeforeConsent := False;
    try
      ServerSession.StartVideoSend;
    except
      on E: Exception do
        VideoRejectedBeforeConsent := True;
    end;
    Check(VideoRejectedBeforeConsent,
      'Receiver video send was enabled before local consent');
    VideoRejectedBeforeConsent := False;
    try
      ClientSession.SetVideoObserver(VideoObserver);
    except
      on E: Exception do
        VideoRejectedBeforeConsent := True;
    end;
    Check(VideoRejectedBeforeConsent,
      'Assistant video receive was enabled before local consent');
    ServerSession.GrantConsent;
    Check(ServerObserver.State = ssReady,
      'Receiver did not become ready after consent');
    Check(ClientObserver.State = ssReady,
      'Assistant did not receive consent');
    Check(ServerSession.LocalCapabilities =
      (LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
       LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
       LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or
       LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION or
       LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND or LETSASSIST_CAPABILITY_CURSOR_IMAGES or
       LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or
       LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
       LETSASSIST_CAPABILITY_VIDEO_CODEC_H264),
      'Receiver advertised unexpected local capabilities');
    Check(ServerSession.PeerCapabilities =
      (LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_SCREEN_VIEW or
       LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
       LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or
       LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION or
       LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE or LETSASSIST_CAPABILITY_CURSOR_IMAGES or
       LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or
       LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
       LETSASSIST_CAPABILITY_VIDEO_CODEC_H264),
      'Receiver observed unexpected assistant capabilities');
    { Both sides advertise H.264, so the session must agree on it rather than
      assume it. }
    Check(ServerSession.NegotiatedVideoCodec = nvcH264,
      'The receiver did not negotiate H.264 with the assistant');
    Check(ClientSession.NegotiatedVideoCodec = nvcH264,
      'The assistant did not negotiate H.264 with the receiver');
    Check(Length(ServerTransport.Sent) = 7,
      'Receiver sent an unexpected number of negotiation frames');
    Check(Length(ClientTransport.Sent) = 7,
      'Assistant sent an unexpected number of negotiation frames');

    Check(ClientSession.CanExchangeClipboard and ServerSession.CanExchangeClipboard,
      'Authenticated clipboard access not enabled');
    ClipboardSample := 'assistant clipboard'#13#10 +
      UTF8String(AnsiChar($C3)) + UTF8String(AnsiChar($A8));
    ClientSession.SendClipboardText(ClipboardSample);
    Check(ServerObserver.ClipboardText = ClipboardSample,
      'Assistant clipboard text was not delivered to receiver');
    Check(Pos(string(ClipboardSample), ServerObserver.LastMessageDetail) = 0,
      'Clipboard content leaked into the receiver diagnostic message');
    ServerSession.SendClipboardText('receiver clipboard');
    Check(ClientObserver.ClipboardText = 'receiver clipboard',
      'Receiver clipboard text was not delivered to assistant');
    Check(Pos('receiver clipboard', ClientObserver.LastMessageDetail) = 0,
      'Clipboard content leaked into the assistant diagnostic message');

    { The assisted machine's log, carried to the technician so that one file
      can tell the whole story of a session. The lines arrive as they were
      written, with the timestamps of the machine that wrote them - correcting
      those to this machine's clock is the merge's job, and doing it here
      would destroy the only evidence of what the other clock said. }
    LogSample := '2026-09-02 18:42:47.705 [INFO] first line'#10 +
      '2026-09-02 18:42:48.482 [WARN] second line';
    Check(ServerSession.SendLogLines(LogSample),
      'The receiver could not send its log to the assistant');
    Check(ClientObserver.LogLines = LogSample,
      'The receiver log did not arrive unchanged at the assistant');
    Check(Pos('first line', ClientObserver.LastMessageDetail) = 0,
      'Log content leaked into the assistant diagnostic message');
    { And nothing is sent when there is nothing to send, so a quiet session
      does not put an empty message on the wire once a second. }
    Check(not ServerSession.SendLogLines(''),
      'An empty log batch was sent');
    Check(ClientSession.SendLogLines('@LA1|H|0123456789ABCDEF0123456789ABCDEF'),
      'Collector could not send archive handshake on authenticated diagnostic path');
    Check(ServerObserver.LogLines = '@LA1|H|0123456789ABCDEF0123456789ABCDEF',
      'Collector archive handshake was not delivered unchanged');

    CursorState := Default(TRemoteCursorState);
    CursorState.Visible := True;
    CursorState.NormalizedX := 12000;
    CursorState.NormalizedY := 34000;
    CursorState.Shape := rcsHand;
    CursorState.Width := 32;
    CursorState.Height := 32;
    CursorState.HotspotX := 5;
    CursorState.HotspotY := 1;
    ServerSession.SendRemoteCursorState(CursorState);
    Check((ClientObserver.CursorCount = 1) and
      RemoteCursorStatesEqual(ClientObserver.CursorState, CursorState),
      'Receiver cursor state was not delivered to the assistant');
    CursorState.ImageWidth:=2;CursorState.ImageHeight:=2;
    SetLength(CursorState.ImagePixels,16);CursorState.ImagePixels[2]:=255;
    CursorState.ImagePixels[3]:=255;
    CursorState.ImageID:=CursorImageFingerprint(CursorState);
    ServerSession.SendRemoteCursorState(CursorState);
    Check((Length(ClientObserver.CursorState.ImagePixels)=16) and
      (ClientObserver.CursorState.ImageID=CursorState.ImageID),'Negotiated cursor image missing');
    Inc(CursorState.NormalizedX);
    ServerSession.SendRemoteCursorState(CursorState);
    Check((ClientObserver.CursorCount=3) and
      (Length(ClientObserver.CursorState.ImagePixels)=16) and
      RemoteCursorStatesEqual(ClientObserver.CursorState,CursorState),'Cursor reference failed in authenticated session');
    Check(Length(ServerTransport.FSent[High(ServerTransport.FSent)])=LETSASSIST_FRAME_HEADER_SIZE+REMOTE_CURSOR_IMAGE_HEADER,
      'Session resent cursor bitmap during movement');

    VideoRejectedBeforeConsent := False;
    try
      ServerSession.StartVideoSend;
    except
      on E: Exception do
        VideoRejectedBeforeConsent := True;
    end;
    Check(VideoRejectedBeforeConsent,
      'Receiver video send was enabled before assistant readiness');

    VideoRejectedBeforeConsent := False;
    try
      ClientSession.RequestVideoKeyFrame;
    except
      on E: Exception do
        VideoRejectedBeforeConsent := True;
    end;
    Check(VideoRejectedBeforeConsent,
      'Assistant requested a key frame before video readiness');

    ClientSession.SetVideoObserver(VideoObserver);
    Check(not ServerSession.CanSendVideoSenderActivity,
      'Sender activity was enabled before video readiness');
    Check(not ClientSession.CanSendVideoSenderActivity,
      'Assistant was allowed to send sender activity');
    ClientSession.AnnounceVideoReceiveReady;
    Check(ServerObserver.LastMessage = mtVideoReceiveReady,
      'Receiver did not observe assistant video readiness');
    ClientSession.SendVideoReceiverFeedback(Default(TVideoReceiverFeedback));
    Check(ServerObserver.VideoFeedbackCount = 1,
      'Receiver did not receive authenticated video feedback');
    Check(ServerSession.CanSendVideoSenderActivity,
      'Ready receiver did not negotiate sender activity');
    ServerSession.SendVideoSenderActivity(Default(TVideoSenderActivity));
    Check((ClientObserver.SenderActivityCount = 1) and
      not ClientObserver.SenderActivity.Idle,
      'Authenticated sender activity was not delivered');
    ClientSession.RequestVideoKeyFrame;
    Check(ServerObserver.LastMessage = mtVideoKeyFrameRequest,
      'Receiver did not observe the authenticated key-frame request');
    ServerSession.StartVideoSend;
    Check(ServerSession.CanSendVideo,
      'Ready receiver did not expose active video send state');
    VideoData := TBytes.Create(1, 2, 3, 4);
    ServerSession.SendVideo(VideoData);
    Check(ServerSession.PendingVideoBytes = 4,
      'Session did not expose pending video bytes');
    ServerSession.FinishVideoSend;
    Check(ServerVideo.Opened and ServerVideo.Finished and
      (ServerVideo.SentBytes = 4),
      'Ready receiver did not use the video transport');
    Check(Assigned(ClientVideo.Observer),
      'Ready assistant did not enable video receive');

    { A peer disconnect tears the QUIC video stream down on the transport
      callback thread while the session is still ssReady, because the
      DISCONNECT control message has not been read yet. The encoder worker can
      therefore hand one more frame to a stream that has just gone. Asking only
      whether the session can still send answers yes, so that lost race used to
      surface as a video failure during every normal teardown. }
    VideoWireSink := TSessionVideoWireSink.Create(ServerSession);
    try
      ServerVideo.SendFailure := 'QUIC video stream is not open';
      ServerVideo.SendClosed := True;
      VideoSendFailureReported := False;
      try
        VideoWireSink.ConsumeVideoWireData(VideoData);
      except
        on E: Exception do
          VideoSendFailureReported := True;
      end;
      Check(ServerSession.CanSendVideo,
        'The session under test no longer reports a sendable video path');
      Check(not VideoSendFailureReported,
        'A video send losing the session-close race was reported as a failure');

      { The same failure with the stream still open is genuine: swallowing it
        would hide a broken encoder or transport for the whole session. }
      ServerVideo.SendClosed := False;
      VideoSendFailureReported := False;
      try
        VideoWireSink.ConsumeVideoWireData(VideoData);
      except
        on E: Exception do
          VideoSendFailureReported := True;
      end;
      Check(VideoSendFailureReported,
        'An in-session video send failure was swallowed');
      ServerVideo.SendFailure := '';
    finally
      VideoWireSink.Free;
    end;

    Check(not ClientSession.CanSendRemoteInput and
      not ServerSession.CanReceiveRemoteInput,
      'Remote input was enabled without a permission request');
    InputEvent := Default(TRemoteInputEvent);
    InputEvent.Kind := riekPointerMove;
    VideoRejectedBeforeConsent := False;
    try
      ClientSession.SendRemoteInput(InputEvent);
    except
      on E: Exception do VideoRejectedBeforeConsent := True;
    end;
    Check(VideoRejectedBeforeConsent,
      'Assistant sent remote input without permission');
    ClientSession.RequestControl;
    Check(ServerSession.CanGrantControl,
      'Receiver did not expose the authenticated control request');
    ServerSession.GrantControl;
    Check(ClientSession.CanSendRemoteInput and
      ServerSession.CanReceiveRemoteInput,
      'Control grant did not enable both session endpoints');
    InputEvent := Default(TRemoteInputEvent);
    InputEvent.Kind := riekPointerMove;
    InputEvent.NormalizedX := 1234;
    InputEvent.NormalizedY := 5678;
    ClientSession.SendRemoteInput(InputEvent);
    Check((InputInjector.InjectedCount = 1) and
      (InputInjector.LastEvent.Sequence = 0) and
      (InputInjector.LastEvent.NormalizedX = 1234) and
      (InputInjector.LastEvent.NormalizedY = 5678),
      'Permission-gated remote input was not delivered');
    ClientSession.RevokeControl('Assistant stopped control');
    Check(not ClientSession.CanSendRemoteInput and
      not ServerSession.CanReceiveRemoteInput,
      'Assistant control revocation did not disable both endpoints');
    Check(not InputInjector.Enabled,
      'Assistant control revocation left the receiver injector enabled');
    ClientSession.RequestControl;
    Check(ServerSession.CanGrantControl,
      'Second control request was not exposed');
    ServerSession.DenyControl('Receiver denied control');
    Check(not ClientSession.CanSendRemoteInput and
      not ServerSession.CanReceiveRemoteInput,
      'Control denial enabled remote input');

    Check(not ServerSession.ToggleRemoteControlSuspension,
      'Banner enabled input without an authenticated grant');
    ClientSession.RequestControl;ServerSession.GrantControl;
    Check(not ClientSession.ToggleRemoteControlSuspension,
      'Assistant can toggle the assisted user input gate');
    Check(ServerSession.ToggleRemoteControlSuspension and ServerSession.IsRemoteControlSuspended,
      'Local banner did not suspend remote input');
    Check((ServerSession.State=ssReady) and (ClientSession.State=ssReady) and
      ServerSession.CanSendVideo,'Suspension closed the authenticated video session');
    Check(ClientSession.CanSendRemoteInput and not ServerSession.CanReceiveRemoteInput and
      not InputInjector.Enabled,'Suspension did not disable the receiver injector');
    ServerSession.SendVideo(VideoData);
    Check(ServerVideo.SentBytes=8,'Suspension blocked video delivery');
    ClientSession.SendRemoteInput(InputEvent);
    Check((InputInjector.InjectedCount=1) and (ServerSession.State=ssReady),
      'Suspended input was injected or closed the view-only session');
    Check(not ServerSession.CanGrantControl and not ClientSession.CanRequestControl,
      'Suspension allows an automatic grant/request to reopen the input gate');
    Check(ServerSession.ToggleRemoteControlSuspension and not ServerSession.IsRemoteControlSuspended,
      'Second banner click did not resume remote control');
    Check(ServerSession.CanReceiveRemoteInput and InputInjector.Enabled,
      'Resume left the receiver injector disabled');
    ClientSession.SendRemoteInput(InputEvent);
    Check((InputInjector.InjectedCount=2) and (InputInjector.LastEvent.Sequence=2),
      'Resume lost sequence continuity or failed to deliver fresh input');
    Check(ServerSession.ToggleRemoteControlSuspension,'Second suspension failed');
    ClientSession.SendRemoteInput(InputEvent);
    Check(InputInjector.InjectedCount=2,'Second suspension injected input');
    Check(ServerSession.ToggleRemoteControlSuspension,'Second resume failed');
    ClientSession.SendRemoteInput(InputEvent);
    Check((InputInjector.InjectedCount=3) and (InputInjector.LastEvent.Sequence=4),
      'Repeated suspend/resume failed');
    Check(ServerSession.ToggleRemoteControlSuspension,'Final suspension failed');
    ClientSession.Ping(84);
    Check(ClientObserver.LastMessage = mtPong, 'PONG was not observed');
    Check(ClientObserver.LastMessageDetail = '84',
      'Observed PONG nonce mismatch');

    ServerTransport.DiagnosticBlocked := True;
    Check(not ServerSession.CanSendLogLines, 'Congested diagnostic path advertised room');
    Check(not ServerSession.SendLogLines('deferred diagnostic'),
      'Congested diagnostic data entered the transport');
    ClientSession.Ping(86);
    Check(ClientObserver.LastMessageDetail = '86',
      'Diagnostic congestion blocked essential PING/PONG');
    ServerTransport.DiagnosticBlocked := False;
    Check(ServerSession.CanSendLogLines and ServerSession.SendLogLines('resumed diagnostic'),
      'Drained transport did not resume diagnostic delivery');

    ServerTransport.DropPong := True;
    ClientSession.Ping(85);
    Check(not ClientSession.CanSendLogLines and
      not ClientSession.SendLogLines('must not queue ahead of heartbeat'),
      'Pending heartbeat admitted a diagnostic batch');
    Check(ClientSession.CheckHeartbeatTimeout(High(QWord)),
      'Missing PONG did not trigger the heartbeat timeout');
    Check(ClientTransport.Disconnected,
      'Heartbeat timeout did not disconnect the transport');
    Check(ClientObserver.State = ssDisconnecting,
      'Heartbeat timeout did not leave the session disconnecting');

    ServerSession.Disconnect('Receiver requested disconnect');
    Check(not ServerSession.CanSendVideo,
      'Disconnecting receiver still exposed active video send state');
    Check(ServerTransport.Disconnected,
      'Receiver disconnect did not close the transport');
    Check(ClientObserver.State = ssDisconnecting,
      'Peer DISCONNECT did not start graceful shutdown');
    ClientSession.TransportDataReceived(EncodeLogLines('late diagnostic packet'));
    Check(ClientObserver.State = ssDisconnecting,
      'Late authenticated diagnostics turned shutdown into failure');
    CheckLateHeartbeats(ClientSession, ClientTransport);
    CheckLateHeartbeats(ServerSession, ServerTransport);
    ServerSession.TransportStateChanged(tsIdle,
      'mock authenticated session closed');
    Check(ServerSession.AuthenticationFailureCount = 0,
      'Completed authentication was counted as a failed attempt');
    ClientSession.TransportStateChanged(tsIdle,'mock assistant closed');
    ConnectPair(ServerSession,ClientSession,ServerTransport,ClientTransport,
      TEMPORARY_PASSWORD,TEMPORARY_PASSWORD);
    ServerSession.GrantConsent;ClientSession.RequestControl;
    Check(ServerSession.CanGrantControl,'Local stop survived a new authenticated session');
    ServerSession.GrantControl;
    Check(ClientSession.CanSendRemoteInput and InputInjector.Enabled,
      'New session cannot enable remote control');
    WriteLn('PASS local banner toggle: suspended input drained and sequence-checked, local-only resume, repeated cycles, video/heartbeat active and new session reset.');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    VideoObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    ClientVideo.Free;
    ServerVideo.Free;
    InputInjectorInterface := nil;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestConsentDenied;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, TEMPORARY_PASSWORD, TEMPORARY_PASSWORD);
    Check(ServerSession.CanGrantConsent,
      'Authenticated consent request was not received');
    ServerSession.DenyConsent('Receiver rejected test');
    Check(ServerObserver.State = ssDisconnecting,
      'Receiver did not start disconnecting after denial');
    Check(ClientObserver.State = ssDisconnecting,
      'Assistant did not observe consent denial');
    Check(ClientObserver.LastMessage = mtConsentDenied,
      'Assistant did not receive CONSENT_DENIED');
    Check(ServerTransport.Disconnected,
      'Consent denial did not close receiver transport');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestWrongTemporaryPassword;
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
  Throttled: Boolean;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, 'a1b2c3d4', 'z9y8x7w6');
    Check(ClientObserver.State = ssFailed,
      'Wrong temporary password was not rejected');
    Check(ClientTransport.Disconnected,
      'Rejected assistant transport was not disconnected');
    Check(ServerObserver.State <> ssReady,
      'Receiver became ready after wrong temporary password');
    ServerSession.TransportStateChanged(tsIdle,
      'mock peer closed before authentication');
    Check(ServerSession.AuthenticationFailureCount = 1,
      'Receiver did not count an incomplete authentication attempt');
    Check(ServerSession.AuthenticationRetryDelayMs > 0,
      'Receiver did not apply an authentication retry delay');
    Throttled := False;
    try
      ServerSession.Listen(45820, 'a1b2c3d4');
    except
      on E: EAuthenticationThrottled do
        Throttled := True;
    end;
    Check(Throttled,
      'Receiver accepted an immediate authentication retry');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestMismatchedTlsChannelBinding;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerTransport.ChannelBindingByte := $11;
  ClientTransport.ChannelBindingByte := $22;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, TEMPORARY_PASSWORD, TEMPORARY_PASSWORD);
    Check(ClientObserver.State = ssFailed,
      'Mismatched TLS channel binding was not rejected');
    Check(ClientTransport.Disconnected,
      'TLS channel-binding rejection did not disconnect the assistant');
    Check(ServerObserver.State <> ssReady,
      'Receiver became ready after TLS channel-binding mismatch');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestCapabilityDowngradeRejected;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ClientTransport.CapabilityXorMask :=
    Byte(LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND);
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, TEMPORARY_PASSWORD, TEMPORARY_PASSWORD);
    Check(ClientObserver.State = ssFailed,
      'Tampered SESSION_CAPABILITIES was not rejected');
    Check(ClientTransport.Disconnected,
      'Capability downgrade rejection did not disconnect the assistant');
    Check(ServerObserver.State <> ssReady,
      'Receiver became ready after a capability downgrade');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestUnavailableCapabilityGates;
const
  TEMPORARY_PASSWORD = 'a1b2c3d4';
var
  ClientObserver: TMockSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMockTransport;
  Crypto: TOpaqueCryptoLibrary;
  FailedAsExpected: Boolean;
  Logger: TNullLogger;
  ServerObserver: TMockSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMockTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  ServerTransport := TMockTransport.Create;
  ClientTransport := TMockTransport.Create;
  ServerTransport.SetPeer(ClientTransport);
  ClientTransport.SetPeer(ServerTransport);
  ServerObserver := TMockSessionObserver.Create;
  ClientObserver := TMockSessionObserver.Create;
  ServerSession := TSessionController.Create(ServerTransport, Logger,
    'receiver', Crypto);
  ClientSession := TSessionController.Create(ClientTransport, Logger,
    'assistant', Crypto);
  try
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);
    ConnectPair(ServerSession, ClientSession, ServerTransport,
      ClientTransport, TEMPORARY_PASSWORD, TEMPORARY_PASSWORD);
    ServerSession.GrantConsent;
    Check((ServerSession.LocalCapabilities and
      LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE) = 0,
      'Receiver without an injector advertised remote-input receive');
    Check((ClientSession.LocalCapabilities and
      LETSASSIST_CAPABILITY_SCREEN_VIEW) = 0,
      'Assistant without video transport advertised screen view');
    Check(not ClientSession.CanRequestControl,
      'Remote control was enabled without receiver support');
    Check(not ServerSession.CanSendVideoSenderActivity,
      'Sender activity was enabled without negotiated video support');
    FailedAsExpected := False;
    try
      ServerSession.SendVideoSenderActivity(Default(TVideoSenderActivity));
    except
      on EProtocolError do FailedAsExpected := True;
    end;
    Check(FailedAsExpected, 'Sender activity bypassed its capability gate');
    FailedAsExpected := False;
    try
      ClientSession.AnnounceVideoReceiveReady;
    except
      on E: Exception do FailedAsExpected := True;
    end;
    Check(FailedAsExpected,
      'Video readiness was accepted without negotiated support');
    ClientSession.SendClipboardText('capability test');
    Check(ServerObserver.ClipboardText = 'capability test',
      'Negotiated clipboard capability did not remain available');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientTransport.Free;
    ServerTransport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

procedure TestReceiverStopListening;
var
  Crypto: TOpaqueCryptoLibrary;
  Logger: TNullLogger;
  Observer: TMockSessionObserver;
  Session: TSessionController;
  Transport: TMockTransport;
begin
  Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
  Logger := TNullLogger.Create;
  Observer := TMockSessionObserver.Create;
  Transport := TMockTransport.Create;
  Session := TSessionController.Create(Transport, Logger, 'receiver', Crypto);
  try
    Session.SetObserver(Observer);
    Session.Listen(45820, 'a1b2c3d4');
    Check(Observer.State = ssListening, 'Receiver did not start listening');
    Session.StopListening;
    Check(Transport.Stopped, 'Stop listening did not stop the transport');
    Check(Observer.State = ssIdle, 'Stop listening did not return to idle');
  finally
    Session.Free;
    Observer.Free;
    Transport.Free;
    Logger.Free;
    Crypto.Free;
  end;
end;

{$IFDEF MSWINDOWS}
procedure TCountingWindowsInputSender.SendCommand(const Command:TWindowsInputCommand);
begin
  if Fail then raise Exception.Create('Synthetic native input failure');
  Inc(Count);
end;

procedure TestWindowsInputPauseDuringResolution;
var Crypto:TOpaqueCryptoLibrary;Logger:TNullLogger;
  R,T:TMockTransport;Receiver,Technician:TSessionController;
  Sender:TCountingWindowsInputSender;SenderRef:IWindowsInputSender;
  Input:IRemoteInputInjector;Event:TRemoteInputEvent;I,Before:Integer;
begin
  Crypto:=TOpaqueCryptoLibrary.Create(CryptoLibraryName);Logger:=TNullLogger.Create;
  R:=TMockTransport.Create;T:=TMockTransport.Create;R.SetPeer(T);T.SetPeer(R);
  Sender:=TCountingWindowsInputSender.Create;SenderRef:=Sender;
  Input:=TWindowsRemoteInputInjector.Create(SenderRef);
  Receiver:=TSessionController.Create(R,Logger,'receiver',Crypto,nil,Input);
  Technician:=TSessionController.Create(T,Logger,'technician',Crypto);
  try
    ConnectPair(Receiver,Technician,R,T,'a1b2c3d4','a1b2c3d4');
    Receiver.GrantConsent;Technician.RequestControl;Receiver.GrantControl;
    for I:=1 to 3 do begin
      Before:=Sender.Count;Input.SetEnabled(False);
      Event:=Default(TRemoteInputEvent);Event.Kind:=riekPointerMove;
      Technician.SendRemoteInput(Event);
      Event.Kind:=riekKey;Event.HidUsagePage:=7;Event.HidUsageId:=4;Event.Action:=riaPress;
      Technician.SendRemoteInput(Event);
      Check((Receiver.State=ssReady) and (Technician.State=ssReady) and
        Receiver.CanReceiveRemoteInput and (Sender.Count=Before),
        'Input arriving during display transition closed the session or was injected');
      Input.SetEnabled(True);
      Event:=Default(TRemoteInputEvent);Event.Kind:=riekPointerMove;
      Technician.SendRemoteInput(Event);
      Check((Receiver.State=ssReady) and (Sender.Count=Before+1),
        'Input failed to resume with the next valid sequence after resolution change');
    end;
    Sender.Fail:=True;Technician.SendRemoteInput(Event);
    Check(R.Disconnected and not Input.IsEnabled,
      'Genuine native injection failure was ignored or left control enabled');
  finally
    Technician.Free;Receiver.Free;Input:=nil;SenderRef:=nil;
    T.Free;R.Free;Logger.Free;Crypto.Free;
  end;
  WriteLn('PASS Windows resolution input pause: repeated in-flight mouse/key events, sequence validation, resumed input and genuine failure.');
end;
{$ENDIF}

begin
  try
    {$IFDEF MSWINDOWS}TestWindowsInputPauseDuringResolution;{$ENDIF}
    TestAuthenticationThrottle;
    WriteLn('LetsAssist authentication throttle tests: OK');
    TestDiagnosticLogConsent;
    TestCursorImageCompatibility;
    TestClipboardCapability;
    TestFileCapability;
    TestWallpaperCapability;
    TestCodecSelectionCapability;
    TestVideoQualityCapability;
    TestScreenResolutionCapability;
    TestAuthenticationDeadlines;
    TestAuthenticatedNegotiationAndHeartbeat;
    TestHevcRoleNegotiation;
    TestPrematureHeartbeatsRejected;
    TestConsentDenied;
    TestWrongTemporaryPassword;
    TestMismatchedTlsChannelBinding;
    TestCapabilityDowngradeRejected;
    TestUnavailableCapabilityGates;
    TestReceiverStopListening;
    TestAbandonedListenerDoesNotWipeNegotiation;
    TestStaleIdleEventIsRecognised;
    TestListeningResumesWhenIdle;
    WriteLn('LetsAssist authenticated session tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
