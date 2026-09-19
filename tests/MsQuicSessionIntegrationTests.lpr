program MsQuicSessionIntegrationTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistAuthenticationThrottle,
  LetsAssistCrypto,
  LetsAssistCursorProtocol,
  LetsAssistRemoteInputIntf,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistSession,
  LetsAssistTransportIntf,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoProtocol,
  LetsAssistVideoSessionPipeline,
  MsQuicCredentialIntf,
  MsQuicTransportWindows,
  SysUtils,
  Windows,
  WindowsCertificate,
  WindowsDeviceCredential;

const
  TEST_TIMEOUT_MS = 15000;
  TEST_NONCE = QWord(20260819);

type
  TTestSessionObserver = class(TObject, ILetsAssistSessionObserver)
  private
    FClipboardEvent: THandle;
    FClipboardText: UTF8String;
    FLogLines: UTF8String;
    FConsentRequestEvent: THandle;
    FControlGrantedEvent: THandle;
    FControlRequestEvent: THandle;
    FDisconnectedEvent: THandle;
    FFailed: LongBool;
    FFailureDetail: string;
    FIdleEvent: THandle;
    FKeyFrameRequestEvent: THandle;
    FPongEvent: THandle;
    FAwaitingPasswordEvent: THandle;
    FReadyEvent: THandle;
    FVideoReadyEvent: THandle;
    FActivityEvent: THandle;
    FActivity: TVideoSenderActivity;
  public
    FileCount:LongInt;
    procedure FileReceived(const Packet:UTF8String);
    constructor Create;
    destructor Destroy; override;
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
    procedure ResetIdle;
    procedure WaitConsentRequest;
    procedure WaitControlGranted;
    procedure WaitControlRequest;
    procedure WaitClipboardText(const AExpectedText: UTF8String);
    procedure WaitAwaitingPassword(const AName: string);
    procedure WaitReady(const AName: string);
    procedure WaitVideoReady;
    procedure WaitSenderActivity;
    procedure WaitPong;
    procedure WaitDisconnected;
    procedure WaitFailed(const AName: string);
    procedure WaitIdle(const AName: string);
    procedure WaitKeyFrameRequest;
  end;

  TTestInputInjector = class(TInterfacedObject, IRemoteInputInjector)
  private
    FEnabled: Boolean;
    FEvent: THandle;
  public
    LastEvent: TRemoteInputEvent;
    constructor Create;
    destructor Destroy; override;
    procedure SetEnabled(AEnabled: Boolean);
    function IsEnabled: Boolean;
    procedure Inject(const AEvent: TRemoteInputEvent);
    procedure WaitInput;
  end;

  TTestFrameSink = class(TInterfacedObject, IDecodedVideoFrameSink)
  public
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

  TTestVideoDecoder = class(TInterfacedObject, IVideoDecoder)
  private
    FConfiguration: TVideoEncoderConfiguration;
    FConfigured: Boolean;
    FDrained: Boolean;
    FPacket: TEncodedVideoPacket;
    FPacketCount: Cardinal;
  public
    destructor Destroy; override;
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
    procedure Verify(const AExpectedData: TBytes);
  end;

procedure TTestSessionObserver.FileReceived(const Packet:UTF8String);
begin
  if Packet<>StringOfChar('f',45000) then begin FFailed:=True; FFailureDetail:='File payload differs'; end;
  InterlockedIncrement(FileCount);
end;
constructor TTestSessionObserver.Create;
begin
  inherited Create;
  FClipboardEvent := CreateEvent(nil, True, False, nil);
  FConsentRequestEvent := CreateEvent(nil, True, False, nil);
  FControlRequestEvent := CreateEvent(nil, True, False, nil);
  FControlGrantedEvent := CreateEvent(nil, True, False, nil);
  FReadyEvent := CreateEvent(nil, True, False, nil);
  FAwaitingPasswordEvent := CreateEvent(nil, True, False, nil);
  FVideoReadyEvent := CreateEvent(nil, True, False, nil);
  FActivityEvent := CreateEvent(nil, True, False, nil);
  FPongEvent := CreateEvent(nil, True, False, nil);
  FDisconnectedEvent := CreateEvent(nil, True, False, nil);
  FIdleEvent := CreateEvent(nil, True, False, nil);
  FKeyFrameRequestEvent := CreateEvent(nil, True, False, nil);
end;

destructor TTestSessionObserver.Destroy;
begin
  CloseHandle(FActivityEvent);
  CloseHandle(FClipboardEvent);
  CloseHandle(FConsentRequestEvent);
  CloseHandle(FControlGrantedEvent);
  CloseHandle(FControlRequestEvent);
  CloseHandle(FIdleEvent);
  CloseHandle(FKeyFrameRequestEvent);
  CloseHandle(FDisconnectedEvent);
  CloseHandle(FPongEvent);
  CloseHandle(FReadyEvent);
  CloseHandle(FVideoReadyEvent);
  inherited Destroy;
end;

procedure TTestSessionObserver.SessionClipboardTextReceived(
  const AText: UTF8String);
begin
  FClipboardText := AText;
  SetEvent(FClipboardEvent);
end;

procedure TTestSessionObserver.SessionLogLinesReceived(
  const ALines: UTF8String);
begin
  FLogLines := FLogLines + ALines;
end;

procedure TTestSessionObserver.SessionRemoteCursorStateReceived(
  const AState: TRemoteCursorState);
begin
  { The focused cursor path is covered by session tests. }
end;

procedure TTestSessionObserver.SessionVideoReceiverFeedbackReceived(
  const AFeedback: TVideoReceiverFeedback);
begin
  { The focused feedback path is covered by session tests. }
end;

procedure TTestSessionObserver.SessionVideoSenderActivityReceived(
  const AActivity: TVideoSenderActivity);
begin
  FActivity := AActivity;
  SetEvent(FActivityEvent);
end;

procedure TTestSessionObserver.WaitSenderActivity;
begin
  if WaitForSingleObject(FActivityEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.Create('Sender activity did not arrive over QUIC');
  if FActivity.Idle or (FActivity.LastFrameTimestampMilliseconds <> 0) then
    raise Exception.Create('Sender activity was corrupted over QUIC');
end;

procedure TTestSessionObserver.WaitClipboardText(
  const AExpectedText: UTF8String);
begin
  if WaitForSingleObject(FClipboardEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for clipboard text');
  if FFailed then
    raise Exception.Create('Session failed while waiting for clipboard text: ' +
      FFailureDetail);
  if FClipboardText <> AExpectedText then
    raise Exception.Create('Authenticated QUIC clipboard text mismatch');
  ResetEvent(FClipboardEvent);
end;

procedure TTestSessionObserver.SessionStateChanged(AState: TSessionState;
  const ADetail: string);
begin
  if AState = ssReady then
    SetEvent(FReadyEvent)
  else if AState = ssAwaitingPassword then
    SetEvent(FAwaitingPasswordEvent)
  else if AState = ssIdle then
    SetEvent(FIdleEvent)
  else if AState = ssFailed then
  begin
    FFailureDetail := ADetail;
    InterlockedExchange(LongInt(FFailed), 1);
    SetEvent(FReadyEvent);
    SetEvent(FAwaitingPasswordEvent);
    SetEvent(FPongEvent);
    SetEvent(FDisconnectedEvent);
    SetEvent(FConsentRequestEvent);
  end;
end;

procedure TTestSessionObserver.WaitIdle(const AName: string);
begin
  if WaitForSingleObject(FIdleEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.CreateFmt('Timeout waiting for %s session idle state',
      [AName]);
  if FFailed then
    raise Exception.CreateFmt('%s session failed: %s',
      [AName, FFailureDetail]);
end;

procedure TTestSessionObserver.SessionMessage(AMessageType: TMessageType;
  const ADetail: string);
begin
  if (AMessageType = mtPong) and (ADetail = UIntToStr(TEST_NONCE)) then
    SetEvent(FPongEvent)
  else if AMessageType = mtConsentRequest then
    SetEvent(FConsentRequestEvent)
  else if AMessageType = mtControlRequest then
    SetEvent(FControlRequestEvent)
  else if AMessageType = mtControlGranted then
    SetEvent(FControlGrantedEvent)
  else if AMessageType = mtVideoReceiveReady then
    SetEvent(FVideoReadyEvent)
  else if AMessageType = mtVideoKeyFrameRequest then
    SetEvent(FKeyFrameRequestEvent)
  else if AMessageType in [mtDisconnect, mtConsentDenied] then
    SetEvent(FDisconnectedEvent);
end;

procedure TTestSessionObserver.WaitControlRequest;
begin
  if WaitForSingleObject(FControlRequestEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for control request');
end;

procedure TTestSessionObserver.WaitControlGranted;
begin
  if WaitForSingleObject(FControlGrantedEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for control grant');
end;

constructor TTestInputInjector.Create;
begin
  inherited Create;
  FEvent := CreateEvent(nil, True, False, nil);
end;

destructor TTestInputInjector.Destroy;
begin
  CloseHandle(FEvent);
  inherited Destroy;
end;

procedure TTestInputInjector.SetEnabled(AEnabled: Boolean);
begin
  FEnabled := AEnabled;
end;

function TTestInputInjector.IsEnabled: Boolean;
begin
  Result := FEnabled;
end;

procedure TTestInputInjector.Inject(const AEvent: TRemoteInputEvent);
begin
  if not FEnabled then
    raise Exception.Create('Test input injector is disabled');
  LastEvent := AEvent;
  SetEvent(FEvent);
end;

procedure TTestInputInjector.WaitInput;
begin
  if WaitForSingleObject(FEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for remote input event');
end;

procedure TTestSessionObserver.WaitVideoReady;
begin
  if WaitForSingleObject(FVideoReadyEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for video receiver readiness');
  if FFailed then
    raise Exception.Create('Session failed while waiting for video readiness: ' +
      FFailureDetail);
end;

procedure TTestSessionObserver.WaitKeyFrameRequest;
begin
  if WaitForSingleObject(FKeyFrameRequestEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for video key-frame request');
  if FFailed then
    raise Exception.Create('Session failed while waiting for key-frame request: ' +
      FFailureDetail);
end;

procedure TTestSessionObserver.WaitConsentRequest;
begin
  if WaitForSingleObject(FConsentRequestEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for authenticated consent request');
  if FFailed then
    raise Exception.Create('Session failed while waiting for consent: ' +
      FFailureDetail);
end;

procedure TTestSessionObserver.ResetIdle;
begin
  ResetEvent(FIdleEvent);
end;

procedure TTestSessionObserver.WaitAwaitingPassword(const AName: string);
begin
  if WaitForSingleObject(FAwaitingPasswordEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.CreateFmt(
      'Timeout waiting for %s to ask for a temporary password', [AName]);
  if FFailed then
    raise Exception.CreateFmt('%s session failed before asking for a ' +
      'password: %s', [AName, FFailureDetail]);
end;

procedure TTestSessionObserver.WaitReady(const AName: string);
begin
  if WaitForSingleObject(FReadyEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.CreateFmt('Timeout waiting for %s session readiness',
      [AName]);
  if FFailed then
    raise Exception.CreateFmt('%s session failed: %s',
      [AName, FFailureDetail]);
end;

procedure TTestSessionObserver.WaitPong;
begin
  if WaitForSingleObject(FPongEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for PONG');
  if FFailed then
    raise Exception.Create('Session failed while waiting for PONG: ' +
      FFailureDetail);
  ResetEvent(FPongEvent);
end;

procedure TTestSessionObserver.WaitDisconnected;
begin
  if WaitForSingleObject(FDisconnectedEvent, TEST_TIMEOUT_MS) <>
    WAIT_OBJECT_0 then
    raise Exception.Create('Timeout waiting for DISCONNECT');
  if FFailed then
    raise Exception.Create('Session failed while waiting for DISCONNECT: ' +
      FFailureDetail);
end;

procedure TTestSessionObserver.WaitFailed(const AName: string);
begin
  if WaitForSingleObject(FReadyEvent, TEST_TIMEOUT_MS) <> WAIT_OBJECT_0 then
    raise Exception.CreateFmt('Timeout waiting for %s rejection', [AName]);
  if not FFailed then
    raise Exception.CreateFmt('%s unexpectedly accepted the certificate',
      [AName]);
end;

procedure TTestFrameSink.ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
begin
end;

destructor TTestVideoDecoder.Destroy;
begin
  ClearEncodedVideoPacket(FPacket);
  inherited Destroy;
end;

function TTestVideoDecoder.DecoderName: string;
begin
  Result := 'integration decoder';
end;

procedure TTestVideoDecoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  FConfiguration := AConfiguration;
  FConfigured := True;
end;

procedure TTestVideoDecoder.DecodePacket(const APacket: TEncodedVideoPacket;
  const AFrameSink: IDecodedVideoFrameSink);
begin
  if not FConfigured then
    raise Exception.Create('Integration decoder was not configured');
  ClearEncodedVideoPacket(FPacket);
  FPacket := APacket;
  FPacket.Data := Copy(APacket.Data);
  Inc(FPacketCount);
end;

procedure TTestVideoDecoder.Drain(const AFrameSink: IDecodedVideoFrameSink);
begin
  FDrained := True;
end;

procedure TTestVideoDecoder.Reset;
begin
  FConfigured := False;
end;

function TTestVideoDecoder.IsConfigured: Boolean;
begin
  Result := FConfigured;
end;

procedure TTestVideoDecoder.Verify(const AExpectedData: TBytes);
begin
  if FConfigured or not FDrained then
    raise Exception.Create('Framed QUIC video was not configured and drained');
  if (FConfiguration.Width <> 640) or (FConfiguration.Height <> 360) then
    raise Exception.Create('Framed QUIC video configuration mismatch');
  if (FPacketCount <> 48) or
    (vpfKeyFrame in FPacket.Flags) or
    (FPacket.TimestampMilliseconds <> 48 * 33) or
    (FPacket.DurationMilliseconds <> 33) then
    raise Exception.CreateFmt(
      'Framed QUIC video metadata mismatch: packets=%d timestamp=%d duration=%d key=%s',
      [FPacketCount, FPacket.TimestampMilliseconds, FPacket.DurationMilliseconds,
       BoolToStr(vpfKeyFrame in FPacket.Flags, True)]);
  if (Length(FPacket.Data) <> Length(AExpectedData)) or
    not CompareMem(@FPacket.Data[0], @AExpectedData[0], Length(AExpectedData)) then
    raise Exception.Create('Framed QUIC video payload mismatch');
end;

procedure Run(const AServerLibraryName, AClientLibraryName: string;
  const ACredential: IMsQuicCredentialSource; const AHost: string;
  APort: Word;
  AExpectAuthenticationRejection, AExpectConsentRejection: Boolean);
const
  CORRECT_TEMPORARY_PASSWORD = 'a1b2c3d4';
  WRONG_TEMPORARY_PASSWORD = 'z9y8x7w6';
var
  ClientLogger: TConsoleLogger;
  ClientObserver: TTestSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMsQuicTransportWindows;
  ClientVideoDecoder: TTestVideoDecoder;
  ClientVideoDecoderIntf: IVideoDecoder;
  ClientVideoFrameSink: IDecodedVideoFrameSink;
  ClientVideoPipeline: TSessionVideoReceivePipeline;
  Crypto: TOpaqueCryptoLibrary;
  CryptoLibraryName: string;
  InputEvent: TRemoteInputEvent;
  InputInjector: TTestInputInjector;
  InputInjectorInterface: IRemoteInputInjector;
  ServerLogger: TConsoleLogger;
  ServerObserver: TTestSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMsQuicTransportWindows;
  VideoData: TBytes;
  VideoEndPacket: TEncodedVideoPacket;
  VideoFramePacket: TEncodedVideoPacket;
  VideoFramer: IEncodedVideoPacketSink;
  VideoFramerObject: TVideoPacketFramer;
  VideoFrameIndex: Integer;
  VideoIndex: Integer;
  VideoWireSink: IVideoWireSink;
  VideoTransportStatistics: TVideoTransportSendStatistics;
  WaitStarted: QWord;
  Throttled: Boolean;
  ProxyPort: Integer;
  ExtraTransport: TMsQuicTransportWindows;
  ReconnectIndex: Integer;

  procedure CheckBusyListener;
  var Started: QWord;
  begin
    ExtraTransport := TMsQuicTransportWindows.Create(ClientLogger,
      AClientLibraryName);
    try
      ExtraTransport.Connect(AHost, APort);
      Started := GetTickCount64;
      while not (ExtraTransport.State in [tsIdle, tsFailed]) and
        (GetTickCount64 - Started < TEST_TIMEOUT_MS) do Sleep(10);
      if not (ExtraTransport.State in [tsIdle, tsFailed]) then
        raise Exception.Create('Busy listener did not reject extra connection');
    finally
      ExtraTransport.Free;
    end;
    WriteLn('Additional connection safely rejected: OK');
  end;
begin
  ServerLogger := TConsoleLogger.Create;
  ClientLogger := TConsoleLogger.Create;
  ServerTransport := nil;
  ClientTransport := nil;
  ServerSession := nil;
  ClientSession := nil;
  Crypto := nil;
  ServerObserver := TTestSessionObserver.Create;
  ClientObserver := TTestSessionObserver.Create;
  ClientVideoDecoder := TTestVideoDecoder.Create;
  ClientVideoDecoderIntf := ClientVideoDecoder;
  ClientVideoFrameSink := TTestFrameSink.Create;
  ClientVideoPipeline := TSessionVideoReceivePipeline.Create(
    ClientVideoDecoderIntf, ClientVideoFrameSink);
  InputInjector := TTestInputInjector.Create;
  InputInjectorInterface := InputInjector;
  try
    CryptoLibraryName := IncludeTrailingPathDelimiter(
      ExtractFilePath(AServerLibraryName)) + 'letsassist_crypto.dll';
    Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
    ServerTransport := TMsQuicTransportWindows.Create(ServerLogger,
      AServerLibraryName, ACredential);
    ClientTransport := TMsQuicTransportWindows.Create(ClientLogger,
      AClientLibraryName);
    ServerSession := TSessionController.Create(ServerTransport,
      ServerLogger, 'integration-server', Crypto, ServerTransport,
      InputInjectorInterface, ServerTransport,False,False,ServerTransport);
    ClientSession := TSessionController.Create(ClientTransport,
      ClientLogger, 'integration-client', Crypto, ClientTransport, nil, ClientTransport,False,False,ClientTransport);
    ServerSession.DiagnosticLogSharingEnabled:=True;
    ServerSession.OnFileMessage:=@ServerObserver.FileReceived;
    ClientSession.OnFileMessage:=@ClientObserver.FileReceived;
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);

    ServerSession.Listen(APort, CORRECT_TEMPORARY_PASSWORD);
    ServerSession.StopListening;
    ServerObserver.WaitIdle('server');
    WriteLn('Stop listening: OK');
    ServerObserver.ResetIdle;
    ServerSession.Listen(APort, CORRECT_TEMPORARY_PASSWORD);
    { Over a real MsQuic connection the assistant now connects with no
      password at all and stops once the receiver has identified itself. Only
      then is the secret handed over, which is what a human would be doing at
      this point. }
    ProxyPort := StrToIntDef(SysUtils.GetEnvironmentVariable('LETSASSIST_TEST_PROXY_PORT'), 0);
    if ProxyPort > 0 then ClientSession.Connect(AHost, ProxyPort)
    else ClientSession.Connect(AHost, APort);
    ClientObserver.WaitAwaitingPassword('client');
    if SysUtils.GetEnvironmentVariable('LETSASSIST_TEST_DELAY_PASSWORD')='1' then begin
      WriteLn('Waiting 35 seconds before password entry (real QUIC idle regression)...');
      Sleep(35000);
      if ClientSession.State<>ssAwaitingPassword then
        raise Exception.Create('Connection expired during password entry');
    end;
    if not ClientSession.AwaitingTemporaryPassword then
      raise Exception.Create('The assistant reached the password state ' +
        'without actually waiting for one');
    if AExpectAuthenticationRejection then
      ClientSession.SupplyTemporaryPassword(WRONG_TEMPORARY_PASSWORD)
    else
      ClientSession.SupplyTemporaryPassword(CORRECT_TEMPORARY_PASSWORD);
    if AExpectAuthenticationRejection then
    begin
      ClientObserver.WaitFailed('client');
      WriteLn('Wrong OPAQUE temporary password rejected: OK');
      ServerObserver.WaitIdle('server');
      if ServerSession.AuthenticationFailureCount <> 1 then
        raise Exception.Create(
          'Receiver did not count the incomplete authentication attempt');
      if ServerSession.AuthenticationRetryDelayMs = 0 then
        raise Exception.Create(
          'Receiver did not delay the authentication retry');
      Throttled := False;
      try
        ServerSession.Listen(APort, CORRECT_TEMPORARY_PASSWORD);
      except
        on E: EAuthenticationThrottled do
          Throttled := True;
      end;
      if not Throttled then
        raise Exception.Create(
          'Receiver accepted an immediate authentication retry');
      WriteLn('Receiver authentication retry throttle: OK');
      Exit;
    end;
    ServerObserver.WaitConsentRequest;
    if AExpectConsentRejection then
    begin
      ServerSession.DenyConsent('Receiver rejected integration test');
      ClientObserver.WaitDisconnected;
      WriteLn('Authenticated local consent rejection: OK');
      Exit;
    end;
    ServerSession.GrantConsent;
    WriteLn('Authenticated local consent grant: OK');
    ServerObserver.WaitReady('server');
    ClientObserver.WaitReady('client');
    WriteLn('HELLO and PROTOCOL_VERSION: OK');
    if ServerSession.LocalCapabilities <>
      (LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_SCREEN_CAPTURE or
      LETSASSIST_CAPABILITY_REMOTE_INPUT_RECEIVE or
      LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or
      LETSASSIST_CAPABILITY_REMOTE_CURSOR_SEND or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_RECEIVE or
      LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
      LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION or LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED) then
      raise Exception.Create('Server capability advertisement mismatch');
    if ClientSession.LocalCapabilities <>
      (LETSASSIST_CAPABILITY_PROXY_STATUS or LETSASSIST_CAPABILITY_SCREEN_VIEW or
      LETSASSIST_CAPABILITY_REMOTE_INPUT_SEND or
      LETSASSIST_CAPABILITY_CLIPBOARD_TEXT or
      LETSASSIST_CAPABILITY_REMOTE_CURSOR_RECEIVE or
      LETSASSIST_CAPABILITY_VIDEO_FEEDBACK_SEND or
      LETSASSIST_CAPABILITY_VIDEO_SENDER_ACTIVITY or
      LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or
      LETSASSIST_CAPABILITY_LOG_ARCHIVE or LETSASSIST_CAPABILITY_LOG_COMPRESSION or LETSASSIST_CAPABILITY_FILE_TRANSFER_SHARED) then
      raise Exception.Create('Client capability advertisement mismatch');
  { Over a real QUIC connection the two sides must reach the same codec, not
    merely advertise compatible bits. }
  if (ServerSession.NegotiatedVideoCodec <> nvcH264) or
    (ClientSession.NegotiatedVideoCodec <> nvcH264) then
    raise Exception.Create('Peers did not negotiate H.264 over QUIC');
  WriteLn('Video codec negotiation: OK (' +
    NegotiatedVideoCodecName(ServerSession.NegotiatedVideoCodec) + ')');
    if (ServerSession.PeerCapabilities <> ClientSession.LocalCapabilities) or
      (ClientSession.PeerCapabilities <> ServerSession.LocalCapabilities) then
      raise Exception.Create('Peer capability negotiation mismatch');
    WriteLn('Authenticated SESSION_CAPABILITIES negotiation: OK');
    WriteLn('Password-authenticated TLS certificate channel binding: OK');

    ClientSession.SendClipboardText('client clipboard'#13#10'line two');
    ServerObserver.WaitClipboardText('client clipboard'#13#10'line two');
    ServerSession.SendClipboardText('server clipboard');
    ClientObserver.WaitClipboardText('server clipboard');
    WriteLn('Bidirectional consent-gated clipboard text: OK');
    ServerTransport.SetFileForeground(True); ClientTransport.SetFileForeground(True);
    for VideoIndex:=1 to 256 do begin
      WaitStarted:=GetTickCount64;
      while not ServerSession.SendFileMessage(StringOfChar('f',45000)) do begin
        if GetTickCount64-WaitStarted>TEST_TIMEOUT_MS then raise Exception.Create('File send stalled'); Sleep(1);
      end;
      while not ClientSession.SendFileMessage(StringOfChar('f',45000)) do begin
        if GetTickCount64-WaitStarted>TEST_TIMEOUT_MS then raise Exception.Create('Reverse file send stalled'); Sleep(1);
      end;
    end;
    WaitStarted:=GetTickCount64;
    while (InterlockedCompareExchange(ServerObserver.FileCount,0,0)<256) or
      (InterlockedCompareExchange(ClientObserver.FileCount,0,0)<256) do begin
      if GetTickCount64-WaitStarted>TEST_TIMEOUT_MS then raise Exception.Create('File receive stalled'); Sleep(1);
    end;
    if ServerObserver.FFailed or ClientObserver.FFailed then raise Exception.Create('File payload differs');
    ServerTransport.SetFileForeground(False); ClientTransport.SetFileForeground(False);
    WriteLn('Dedicated file streams: 11.52 MB in each direction, priority changes and payload integrity OK');

    ClientSession.RequestControl;
    ServerObserver.WaitControlRequest;
    ServerSession.GrantControl;
    ClientObserver.WaitControlGranted;
    InputEvent := Default(TRemoteInputEvent);
    InputEvent.Kind := riekPointerMove;
    InputEvent.NormalizedX := 12345;
    InputEvent.NormalizedY := 54321;
    ClientSession.SendRemoteInput(InputEvent);
    InputInjector.WaitInput;
    if (InputInjector.LastEvent.Sequence <> 0) or
      (InputInjector.LastEvent.NormalizedX <> 12345) or
      (InputInjector.LastEvent.NormalizedY <> 54321) then
      raise Exception.Create('Authenticated QUIC remote input mismatch');
    ServerSession.RevokeControl('Integration input complete');
    if InputInjector.IsEnabled then
      raise Exception.Create('QUIC control revocation left input enabled');
    WriteLn('Permission-gated QUIC remote input: OK');

    SetLength(VideoData, 256 * 1024);
    if ProxyPort > 0 then SetLength(VideoData, 16 * 1024);
    for VideoIndex := 0 to High(VideoData) do
      VideoData[VideoIndex] := Byte((VideoIndex * 31 + 7) and $FF);
    ClientSession.SetVideoObserver(ClientVideoPipeline);
    ClientSession.AnnounceVideoReceiveReady;
    ServerObserver.WaitVideoReady;
    ServerSession.SendVideoSenderActivity(Default(TVideoSenderActivity));
    ClientObserver.WaitSenderActivity;
    WriteLn('Authenticated sender activity over QUIC: OK');
    ClientSession.RequestVideoKeyFrame;
    ServerObserver.WaitKeyFrameRequest;
    WriteLn('Authenticated video key-frame request: OK');
    ServerSession.StartVideoSend;
    VideoWireSink := TSessionVideoWireSink.Create(ServerSession);
    VideoFramerObject := TVideoPacketFramer.Create(VideoWireSink);
    VideoFramer := VideoFramerObject;
    VideoFramerObject.SendConfiguration(
      DefaultH264EncoderConfiguration(640, 360, 30, 1000000));
    VideoFramePacket := Default(TEncodedVideoPacket);
    VideoFramePacket.Codec := vcH264;
    VideoFramePacket.DurationMilliseconds := 33;
    VideoFramePacket.Data := Copy(VideoData);
    for VideoFrameIndex := 0 to 47 do
    begin
      if VideoFrameIndex = 0 then
        VideoFramePacket.Flags := [vpfKeyFrame]
      else
        VideoFramePacket.Flags := [];
      VideoFramePacket.TimestampMilliseconds := QWord(VideoFrameIndex + 1) * 33;
      VideoFramer.ConsumePacket(VideoFramePacket);
    end;
    VideoEndPacket := Default(TEncodedVideoPacket);
    VideoEndPacket.Codec := vcH264;
    VideoEndPacket.Flags := [vpfEndOfStream];
    VideoFramer.ConsumePacket(VideoEndPacket);
    if ProxyPort > 0 then
    begin
      if ServerSession.PendingVideoBytes <= 16384 then
        raise Exception.Create('Constrained-link probe did not establish a video backlog');
      if ServerSession.CanSendLogLines or ServerSession.SendLogLines('must defer during backlog') then
        raise Exception.Create('Video backlog admitted diagnostic traffic');
      WaitStarted := GetTickCount64;
      ClientSession.Ping(TEST_NONCE);
      ServerSession.Ping(TEST_NONCE);
      ClientObserver.WaitPong;
      ServerObserver.WaitPong;
      WriteLn('Bidirectional heartbeat under video backlog: ',
        GetTickCount64 - WaitStarted, ' ms; pending video ',
        ServerSession.PendingVideoBytes, ' bytes');
    end;
    WaitStarted := GetTickCount64;
    while (ServerSession.PendingVideoBytes <> 0) and
      (GetTickCount64 - WaitStarted < TEST_TIMEOUT_MS) do
      Sleep(1);
    if ServerSession.PendingVideoBytes <> 0 then
      raise Exception.Create('QUIC video pending bytes did not drain');
    VideoTransportStatistics := ServerSession.VideoTransportSendStatistics;
    if (VideoTransportStatistics.SubmittedBytes = 0) or
      (VideoTransportStatistics.CompletedBytes <
      VideoTransportStatistics.SubmittedBytes) or
      (VideoTransportStatistics.MaximumPendingBytes = 0) or
      (VideoTransportStatistics.IdealSendBufferBytes = 0) then
      raise Exception.Create('QUIC video cumulative send statistics are invalid');
    ServerSession.FinishVideoSend;
    WaitStarted := GetTickCount64;
    while not ClientVideoPipeline.Finished and
      not ClientVideoPipeline.Failed and
      (GetTickCount64 - WaitStarted < TEST_TIMEOUT_MS) do
      Sleep(1);
    if ClientVideoPipeline.Failed then
      raise Exception.Create('Video receive pipeline failed: ' +
        ClientVideoPipeline.ErrorDetail);
    if not ClientVideoPipeline.Finished then
      raise Exception.Create('Timeout waiting for framed QUIC video FIN');
    ClientVideoDecoder.Verify(VideoData);
    WriteLn('Consent-gated framed QUIC video stream: OK');

    ClientSession.Ping(TEST_NONCE);
    ClientObserver.WaitPong;
    WriteLn('PING and PONG: OK');

    if not ServerTransport.ControlSendStatistics.PriorityApplied or
      not ClientTransport.ControlSendStatistics.PriorityApplied then
      raise Exception.Create('Essential control priority was not applied on both peers');
    if ServerSession.SendLogLines(UTF8String(StringOfChar('x', 2048))) then
      raise Exception.Create('Oversized diagnostic frame was admitted');
    WaitStarted := GetTickCount64;
    while not ServerSession.SendLogLines('bounded diagnostic integration probe') do
    begin
      if GetTickCount64 - WaitStarted > TEST_TIMEOUT_MS then
        raise Exception.Create('Diagnostics never resumed after draining');
      Sleep(1);
    end;
    WaitStarted := GetTickCount64;
    while ServerTransport.ControlSendStatistics.PendingSends <> 0 do
    begin
      if GetTickCount64 - WaitStarted > TEST_TIMEOUT_MS then
        raise Exception.Create('Control sends failed to complete');
      Sleep(1);
    end;
    if (ServerTransport.ControlSendStatistics.PendingBytes <> 0) or
      (ServerTransport.ControlSendStatistics.CompletedBytes = 0) or
      (ServerTransport.ControlSendStatistics.FailedSends <> 0) then
      raise Exception.Create('Control completion accounting is invalid');
    WriteLn('Control priority, bounded diagnostics and completion accounting: OK');

    CheckBusyListener;
    if (ServerSession.State <> ssReady) or (ClientSession.State <> ssReady) then
      raise Exception.Create('Extra connection disturbed the active session');

    ServerSession.Disconnect('receiver integration test complete');
    ClientObserver.WaitDisconnected;
    ServerObserver.WaitIdle('server');
    ClientObserver.WaitIdle('client');
    WriteLn('Receiver-initiated DISCONNECT: OK');
    for ReconnectIndex := 1 to 3 do
    begin
      { Simulate a diagnostic timer that observed Ready before shutdown, but
        requests its disconnect only after the worker has reported Idle. }
      ServerSession.Disconnect('late diagnostic drain');
      ServerTransport.Disconnect;
      ServerTransport.SendFinal(nil);
      if (ServerTransport.State <> tsIdle) or (ServerSession.State <> ssIdle) then
        raise Exception.Create('Late disconnect resurrected a closed session');
      CheckBusyListener;
      ResetEvent(ServerObserver.FReadyEvent);
      ResetEvent(ClientObserver.FReadyEvent);
      ResetEvent(ClientObserver.FAwaitingPasswordEvent);
      ResetEvent(ServerObserver.FConsentRequestEvent);
      ServerSession.Listen(APort, CORRECT_TEMPORARY_PASSWORD);
      ServerObserver.ResetIdle;
      ClientSession.Connect(AHost, APort);
      ClientObserver.ResetIdle;
      ClientObserver.WaitAwaitingPassword('reconnected client');
      ClientSession.SupplyTemporaryPassword(CORRECT_TEMPORARY_PASSWORD);
      ServerObserver.WaitConsentRequest;
      ServerSession.GrantConsent;
      ServerObserver.WaitReady('reconnected server');
      ClientObserver.WaitReady('reconnected client');
      ServerObserver.FileCount:=0; ClientObserver.FileCount:=0;
      if not ServerSession.SendFileMessage(StringOfChar('f',45000)) or
        not ClientSession.SendFileMessage(StringOfChar('f',45000)) then raise Exception.Create('Reconnected file stream not ready');
      WaitStarted:=GetTickCount64;
      while (InterlockedCompareExchange(ServerObserver.FileCount,0,0)=0) or
        (InterlockedCompareExchange(ClientObserver.FileCount,0,0)=0) do begin
        if GetTickCount64-WaitStarted>TEST_TIMEOUT_MS then raise Exception.Create('File channel did not reconnect'); Sleep(1);
      end;
      ClientSession.Disconnect('reconnect regression');
      ServerObserver.WaitIdle('reconnected server');
      ClientObserver.WaitIdle('reconnected client');
    end;
    WriteLn('Late disconnect and three authenticated reconnects: OK');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientVideoPipeline.Free;
    ClientVideoFrameSink := nil;
    InputInjectorInterface := nil;
    ClientVideoDecoderIntf := nil;
    ClearEncodedVideoPacket(VideoEndPacket);
    ClearEncodedVideoPacket(VideoFramePacket);
    VideoFramer := nil;
    VideoFramerObject := nil;
    VideoWireSink := nil;
    ClientTransport.Free;
    ServerTransport.Free;
    ClientLogger.Free;
    ServerLogger.Free;
    Crypto.Free;
  end;
end;

var
  Credential: IMsQuicCredentialSource;
  ClientLibraryName: string;
  ExpectConsentRejection: Boolean;
  ExpectAuthenticationRejection: Boolean;
  Port: Integer;
begin
  if (ParamCount <> 4) and (ParamCount <> 5) and (ParamCount <> 6) then
  begin
    WriteLn(StdErr, 'Usage: MsQuicSessionIntegrationTests <library> ' +
      '<certificate-sha1> <port> <host> ' +
      '[--expect-auth-rejection|--expect-consent-rejection|' +
      '--client-library <library>]');
    Halt(2);
  end;
  try
    Port := StrToInt(ParamStr(3));
    if (Port < 1) or (Port > 65535) then
      raise EConvertError.Create('Port must be between 1 and 65535');
    ExpectAuthenticationRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-auth-rejection');
    ExpectConsentRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-consent-rejection');
    if (ParamCount = 5) and not (ExpectAuthenticationRejection or
      ExpectConsentRejection) then
      raise EConvertError.Create('Unknown test option: ' + ParamStr(5));
    if (ParamCount = 6) and not SameText(ParamStr(5),
      '--client-library') then
      raise EConvertError.Create('Unknown test option: ' + ParamStr(5));
    { The OpenSSL backend needs an exportable credential, so it is built from
      the installation's key identity; the Schannel run is given the hash of a
      certificate the harness already selected. }
    if Pos('openssl', LowerCase(ParamStr(1))) > 0 then
      Credential := EnsureWindowsDeviceCredential(ParamStr(2), True)
    else
      Credential := CreateWindowsDeviceCredentialFromHash(ParamStr(2), False);
    if ParamCount = 6 then
      ClientLibraryName := ParamStr(6)
    else
      ClientLibraryName := ParamStr(1);
    Run(ParamStr(1), ClientLibraryName, Credential, ParamStr(4), Port,
      ExpectAuthenticationRejection,
      ExpectConsentRejection);
    WriteLn('LetsAssist MsQuic session integration tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
