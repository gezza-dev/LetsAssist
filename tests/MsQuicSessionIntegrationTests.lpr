program MsQuicSessionIntegrationTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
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
    procedure WaitReady(const AName: string);
    procedure WaitPong;
    procedure WaitDisconnected;
    procedure WaitFailed(const AName: string);
    procedure WaitIdle(const AName: string);
  end;

constructor TTestSessionObserver.Create;
begin
  inherited Create;
  FReadyEvent := CreateEvent(nil, True, False, nil);
  FPongEvent := CreateEvent(nil, True, False, nil);
  FDisconnectedEvent := CreateEvent(nil, True, False, nil);
  FIdleEvent := CreateEvent(nil, True, False, nil);
end;

destructor TTestSessionObserver.Destroy;
begin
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
  else if AMessageType = mtDisconnect then
    SetEvent(FDisconnectedEvent);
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
  ACertificateSha256: string; APort: Word; AExpectRejection: Boolean);
var
  ClientLogger: TConsoleLogger;
  ClientObserver: TTestSessionObserver;
  ClientSession: TSessionController;
  ClientTransport: TMsQuicTransportWindows;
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
  ServerObserver := TTestSessionObserver.Create;
  ClientObserver := TTestSessionObserver.Create;
  try
    ServerTransport := TMsQuicTransportWindows.Create(ServerLogger,
      ALibraryName);
    ClientTransport := TMsQuicTransportWindows.Create(ClientLogger,
      ALibraryName);
    ServerSession := TSessionController.Create(ServerTransport,
      ServerLogger, 'integration-server');
    ClientSession := TSessionController.Create(ClientTransport,
      ClientLogger, 'integration-client');
    ServerSession.SetObserver(ServerObserver);
    ClientSession.SetObserver(ClientObserver);

    ServerSession.Listen(APort, ACertificateSha1);
    ServerSession.StopListening;
    ServerObserver.WaitIdle('server');
    WriteLn('Stop listening: OK');
    ServerObserver.ResetIdle;
    ServerSession.Listen(APort, ACertificateSha1);
    ClientSession.Connect('localhost', APort, ACertificateSha256);
    if AExpectRejection then
    begin
      ClientObserver.WaitFailed('client');
      WriteLn('Mismatched certificate fingerprint rejected: OK');
      Exit;
    end;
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
  end;
end;

var
  ExpectRejection: Boolean;
  Port: Integer;
begin
  if (ParamCount <> 4) and (ParamCount <> 5) then
  begin
    WriteLn(StdErr, 'Usage: MsQuicSessionIntegrationTests <library> ' +
      '<certificate-sha1> <certificate-sha256> <port> [--expect-rejection]');
    Halt(2);
  end;
  try
    Port := StrToInt(ParamStr(4));
    if (Port < 1) or (Port > 65535) then
      raise EConvertError.Create('Port must be between 1 and 65535');
    ExpectRejection := (ParamCount = 5) and
      SameText(ParamStr(5), '--expect-rejection');
    Run(ParamStr(1), ParamStr(2), ParamStr(3), Port, ExpectRejection);
    WriteLn('LetsAssist MsQuic session integration tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
