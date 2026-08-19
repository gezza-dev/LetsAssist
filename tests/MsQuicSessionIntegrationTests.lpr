program MsQuicSessionIntegrationTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistCrypto,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistSession,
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
    procedure WaitPong;
    procedure WaitDisconnected;
    procedure WaitFailed(const AName: string);
    procedure WaitIdle(const AName: string);
  end;

constructor TTestSessionObserver.Create;
begin
  inherited Create;
  FConsentRequestEvent := CreateEvent(nil, True, False, nil);
  FReadyEvent := CreateEvent(nil, True, False, nil);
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
  else if AMessageType in [mtDisconnect, mtConsentDenied] then
    SetEvent(FDisconnectedEvent);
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
  Crypto: TOpaqueCryptoLibrary;
  CryptoLibraryName: string;
  ServerLogger: TConsoleLogger;
  ServerObserver: TTestSessionObserver;
  ServerSession: TSessionController;
  ServerTransport: TMsQuicTransportWindows;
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
  try
    CryptoLibraryName := IncludeTrailingPathDelimiter(
      ExtractFilePath(ALibraryName)) + 'letsassist_crypto.dll';
    Crypto := TOpaqueCryptoLibrary.Create(CryptoLibraryName);
    ServerTransport := TMsQuicTransportWindows.Create(ServerLogger,
      ALibraryName);
    ClientTransport := TMsQuicTransportWindows.Create(ClientLogger,
      ALibraryName);
    ServerSession := TSessionController.Create(ServerTransport,
      ServerLogger, 'integration-server', Crypto);
    ClientSession := TSessionController.Create(ClientTransport,
      ClientLogger, 'integration-client', Crypto);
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
