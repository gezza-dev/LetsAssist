program MsQuicSessionIntegrationTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistCrypto,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistSession,
  LetsAssistTransportIntf,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoProtocol,
  LetsAssistVideoSessionPipeline,
  MsQuicTransportWindows,
  SysUtils,
  Windows;

const
  TEST_TIMEOUT_MS = 15000;
  TEST_NONCE = QWord(20260819);

type
  TTestSessionObserver = class(TObject, ILetsAssistSessionObserver)
  private
    FConsentRequestEvent: THandle;
    FDisconnectedEvent: THandle;
    FFailed: LongBool;
    FFailureDetail: string;
    FIdleEvent: THandle;
    FPongEvent: THandle;
    FReadyEvent: THandle;
    FVideoReadyEvent: THandle;
  public
    constructor Create;
    destructor Destroy; override;
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure ResetIdle;
    procedure WaitConsentRequest;
    procedure WaitReady(const AName: string);
    procedure WaitVideoReady;
    procedure WaitPong;
    procedure WaitDisconnected;
    procedure WaitFailed(const AName: string);
    procedure WaitIdle(const AName: string);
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

constructor TTestSessionObserver.Create;
begin
  inherited Create;
  FConsentRequestEvent := CreateEvent(nil, True, False, nil);
  FReadyEvent := CreateEvent(nil, True, False, nil);
  FVideoReadyEvent := CreateEvent(nil, True, False, nil);
  FPongEvent := CreateEvent(nil, True, False, nil);
  FDisconnectedEvent := CreateEvent(nil, True, False, nil);
  FIdleEvent := CreateEvent(nil, True, False, nil);
end;

destructor TTestSessionObserver.Destroy;
begin
  CloseHandle(FConsentRequestEvent);
  CloseHandle(FIdleEvent);
  CloseHandle(FDisconnectedEvent);
  CloseHandle(FPongEvent);
  CloseHandle(FReadyEvent);
  CloseHandle(FVideoReadyEvent);
  inherited Destroy;
end;

procedure TTestSessionObserver.SessionStateChanged(AState: TSessionState;
  const ADetail: string);
begin
  if AState = ssReady then
    SetEvent(FReadyEvent)
  else if AState = ssIdle then
    SetEvent(FIdleEvent)
  else if AState = ssFailed then
  begin
    FFailureDetail := ADetail;
    InterlockedExchange(LongInt(FFailed), 1);
    SetEvent(FReadyEvent);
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
  else if AMessageType = mtVideoReceiveReady then
    SetEvent(FVideoReadyEvent)
  else if AMessageType in [mtDisconnect, mtConsentDenied] then
    SetEvent(FDisconnectedEvent);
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
  if not (vpfKeyFrame in FPacket.Flags) or
    (FPacket.TimestampMilliseconds <> 33) or
    (FPacket.DurationMilliseconds <> 33) then
    raise Exception.Create('Framed QUIC video metadata mismatch');
  if (Length(FPacket.Data) <> Length(AExpectedData)) or
    not CompareMem(@FPacket.Data[0], @AExpectedData[0], Length(AExpectedData)) then
    raise Exception.Create('Framed QUIC video payload mismatch');
end;

procedure Run(const ALibraryName, ACertificateSha1,
  ACertificateSha256: string; APort: Word; AExpectCertificateRejection,
  AExpectAuthenticationRejection, AExpectConsentRejection: Boolean);
const
  CORRECT_SUPPORT_CODE = 'J7KM-4P2Q-X9TR-6VWN';
  WRONG_SUPPORT_CODE = '2345-6789-ABCD-EFGH';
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
  ServerLogger: TConsoleLogger;
  ServerObserver: TTestSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMsQuicTransportWindows;
  VideoData: TBytes;
  VideoEndPacket: TEncodedVideoPacket;
  VideoFramePacket: TEncodedVideoPacket;
  VideoFramer: IEncodedVideoPacketSink;
  VideoFramerObject: TVideoPacketFramer;
  VideoIndex: Integer;
  VideoWireSink: IVideoWireSink;
  WaitStarted: QWord;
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
  try
    CryptoLibraryName := IncludeTrailingPathDelimiter(
      ExtractFilePath(ALibraryName)) + 'letsassist_crypto.dll';
    Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
    ServerTransport := TMsQuicTransportWindows.Create(ServerLogger,
      ALibraryName);
    ClientTransport := TMsQuicTransportWindows.Create(ClientLogger,
      ALibraryName);
    ServerSession := TSessionController.Create(ServerTransport,
      ServerLogger, 'integration-server', Crypto, ServerTransport);
    ClientSession := TSessionController.Create(ClientTransport,
      ClientLogger, 'integration-client', Crypto, ClientTransport);
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);

    ServerSession.Listen(APort, ACertificateSha1, CORRECT_SUPPORT_CODE);
    ServerSession.StopListening;
    ServerObserver.WaitIdle('server');
    WriteLn('Stop listening: OK');
    ServerObserver.ResetIdle;
    ServerSession.Listen(APort, ACertificateSha1, CORRECT_SUPPORT_CODE);
    if AExpectAuthenticationRejection then
      ClientSession.Connect('localhost', APort, ACertificateSha256,
        WRONG_SUPPORT_CODE)
    else
      ClientSession.Connect('localhost', APort, ACertificateSha256,
        CORRECT_SUPPORT_CODE);
    if AExpectCertificateRejection then
    begin
      ClientObserver.WaitFailed('client');
      WriteLn('Mismatched certificate fingerprint rejected: OK');
      Exit;
    end;
    if AExpectAuthenticationRejection then
    begin
      ClientObserver.WaitFailed('client');
      WriteLn('Wrong OPAQUE support code rejected: OK');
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

    SetLength(VideoData, 256 * 1024);
    for VideoIndex := 0 to High(VideoData) do
      VideoData[VideoIndex] := Byte((VideoIndex * 31 + 7) and $FF);
    ClientSession.SetVideoObserver(ClientVideoPipeline);
    ClientSession.AnnounceVideoReceiveReady;
    ServerObserver.WaitVideoReady;
    ServerSession.StartVideoSend;
    VideoWireSink := TSessionVideoWireSink.Create(ServerSession);
    VideoFramerObject := TVideoPacketFramer.Create(VideoWireSink);
    VideoFramer := VideoFramerObject;
    VideoFramerObject.SendConfiguration(
      DefaultH264EncoderConfiguration(640, 360, 30, 1000000));
    VideoFramePacket := Default(TEncodedVideoPacket);
    VideoFramePacket.Codec := vcH264;
    VideoFramePacket.Flags := [vpfKeyFrame];
    VideoFramePacket.TimestampMilliseconds := 33;
    VideoFramePacket.DurationMilliseconds := 33;
    VideoFramePacket.Data := Copy(VideoData);
    VideoFramer.ConsumePacket(VideoFramePacket);
    VideoEndPacket := Default(TEncodedVideoPacket);
    VideoEndPacket.Codec := vcH264;
    VideoEndPacket.Flags := [vpfEndOfStream];
    VideoFramer.ConsumePacket(VideoEndPacket);
    WaitStarted := GetTickCount64;
    while (ServerSession.PendingVideoBytes <> 0) and
      (GetTickCount64 - WaitStarted < TEST_TIMEOUT_MS) do
      Sleep(1);
    if ServerSession.PendingVideoBytes <> 0 then
      raise Exception.Create('QUIC video pending bytes did not drain');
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

    ServerSession.Disconnect('receiver integration test complete');
    ClientObserver.WaitDisconnected;
    ServerObserver.WaitIdle('server');
    ClientObserver.WaitIdle('client');
    WriteLn('Receiver-initiated DISCONNECT: OK');
  finally
    ClientSession.Free;
    ServerSession.Free;
    ClientObserver.Free;
    ServerObserver.Free;
    ClientVideoPipeline.Free;
    ClientVideoFrameSink := nil;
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
  ExpectConsentRejection: Boolean;
  ExpectRejection: Boolean;
  ExpectAuthenticationRejection: Boolean;
  Port: Integer;
begin
  if (ParamCount <> 4) and (ParamCount <> 5) then
  begin
    WriteLn(StdErr, 'Usage: MsQuicSessionIntegrationTests <library> ' +
      '<certificate-sha1> <certificate-sha256> <port> ' +
      '[--expect-certificate-rejection|--expect-auth-rejection|' +
      '--expect-consent-rejection]');
    Halt(2);
  end;
  try
    Port := StrToInt(ParamStr(4));
    if (Port < 1) or (Port > 65535) then
      raise EConvertError.Create('Port must be between 1 and 65535');
    ExpectRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-certificate-rejection');
    ExpectAuthenticationRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-auth-rejection');
    ExpectConsentRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-consent-rejection');
    if (ParamCount = 5) and not (ExpectRejection or
      ExpectAuthenticationRejection or ExpectConsentRejection) then
      raise EConvertError.Create('Unknown test option: ' + ParamStr(5));
    Run(ParamStr(1), ParamStr(2), ParamStr(3), Port, ExpectRejection,
      ExpectAuthenticationRejection, ExpectConsentRejection);
    WriteLn('LetsAssist MsQuic session integration tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
