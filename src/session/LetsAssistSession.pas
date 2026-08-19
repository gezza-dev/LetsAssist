unit LetsAssistSession;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  LetsAssistAuthContext,
  LetsAssistCrypto,
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistTransportIntf,
  SysUtils;

type
  TSessionState = (
    ssIdle,
    ssListening,
    ssConnecting,
    ssNegotiating,
    ssAuthenticating,
    ssReady,
    ssDisconnecting,
    ssFailed
  );

  ILetsAssistSessionObserver = interface
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
  end;

  TSessionController = class(TObject, ILetsAssistTransportObserver)
  private
    FDecoder: TProtocolDecoder;
    FAuthenticationContext: TBytes;
    FClientLogin: TOpaqueClientLogin;
    FCrypto: TOpaqueCryptoLibrary;
    FLogger: ILogger;
    FLocalNonce: TBytes;
    FLocalName: UTF8String;
    FObserver: ILetsAssistSessionObserver;
    FPeerHelloReceived: Boolean;
    FPeerName: UTF8String;
    FPeerNonce: TBytes;
    FPeerNonceReceived: Boolean;
    FPeerVersionReceived: Boolean;
    FRole: TAuthenticationRole;
    FServer: TOpaqueServer;
    FServerLogin: TOpaqueServerLogin;
    FSessionKey: TBytes;
    FState: TSessionState;
    FSupportCode: TBytes;
    FTransport: ILetsAssistTransport;
    procedure AuthenticationFailed(const ADetail: string);
    function CodeBytes(const ACode: string): TBytes;
    procedure HandleFrame(const AFrame: TProtocolFrame);
    procedure NotifyMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure ResetAuthentication;
    procedure SetReady;
    procedure SetState(AState: TSessionState; const ADetail: string);
    procedure StartNegotiation;
    procedure TryStartAuthentication;
  public
    constructor Create(ATransport: ILetsAssistTransport; ALogger: ILogger;
      const ALocalName: UTF8String; ACrypto: TOpaqueCryptoLibrary);
    destructor Destroy; override;
    procedure SetObserver(AObserver: ILetsAssistSessionObserver);
    procedure Listen(APort: Word; const ACertificateSha1,
      ASupportCode: string);
    procedure StopListening;
    procedure Connect(const AHost: string; APort: Word;
      const AExpectedCertificateSha256, ASupportCode: string);
    procedure Ping(ANonce: QWord);
    procedure Disconnect(const AReason: UTF8String);
    function State: TSessionState;
    procedure TransportStateChanged(AState: TTransportState;
      const ADetail: string);
    procedure TransportDataReceived(const AData: TBytes);
  end;

function SessionStateName(AState: TSessionState): string;

implementation

constructor TSessionController.Create(ATransport: ILetsAssistTransport;
  ALogger: ILogger; const ALocalName: UTF8String;
  ACrypto: TOpaqueCryptoLibrary);
begin
  inherited Create;
  if not Assigned(ATransport) then
    raise EArgumentNilException.Create('Transport is required');
  FTransport := ATransport;
  if not Assigned(ACrypto) then
    raise EArgumentNilException.Create('OPAQUE crypto provider is required');
  FCrypto := ACrypto;
  FLogger := ALogger;
  FLocalName := ALocalName;
  FDecoder := TProtocolDecoder.Create;
  FState := ssIdle;
  FTransport.SetObserver(Self);
end;

destructor TSessionController.Destroy;
begin
  FTransport.SetObserver(nil);
  FTransport.Stop;
  ResetAuthentication;
  FDecoder.Free;
  inherited Destroy;
end;

function TSessionController.CodeBytes(const ACode: string): TBytes;
var
  Normalized: UTF8String;
begin
  Result := nil;
  Normalized := UTF8String(NormalizeSupportCode(ACode));
  SetLength(Result, Length(Normalized));
  if Length(Normalized) > 0 then
    Move(Normalized[1], Result[0], Length(Normalized));
end;

procedure TSessionController.ResetAuthentication;
begin
  FClientLogin.Free;
  FClientLogin := nil;
  FServerLogin.Free;
  FServerLogin := nil;
  FServer.Free;
  FServer := nil;
  SecureClearBytes(FSupportCode);
  SecureClearBytes(FSessionKey);
  SecureClearBytes(FAuthenticationContext);
  SecureClearBytes(FLocalNonce);
  SecureClearBytes(FPeerNonce);
  FPeerHelloReceived := False;
  FPeerVersionReceived := False;
  FPeerNonceReceived := False;
  FPeerName := '';
end;

procedure TSessionController.AuthenticationFailed(const ADetail: string);
begin
  SecureClearBytes(FSupportCode);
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
  const ACertificateSha1, ASupportCode: string);
var
  Identity: TBytes;
begin
  ResetAuthentication;
  FDecoder.Clear;
  FRole := arReceiver;
  FSupportCode := CodeBytes(ASupportCode);
  FLocalNonce := FCrypto.RandomBytes(LETSASSIST_AUTH_NONCE_SIZE);
  Identity := OpaqueServerIdentityBytes;
  try
    FServer := FCrypto.CreateServer(FSupportCode, Identity);
  finally
    SecureClearBytes(Identity);
    SecureClearBytes(FSupportCode);
  end;
  SetState(ssListening, Format('UDP port %d', [APort]));
  FTransport.StartListener(APort, ACertificateSha1);
end;

procedure TSessionController.StopListening;
begin
  if FState <> ssListening then
    raise Exception.Create('The session is not listening');
  FTransport.Stop;
end;

procedure TSessionController.Connect(const AHost: string; APort: Word;
  const AExpectedCertificateSha256, ASupportCode: string);
begin
  ResetAuthentication;
  FDecoder.Clear;
  FRole := arAssistant;
  FSupportCode := CodeBytes(ASupportCode);
  FLocalNonce := FCrypto.RandomBytes(LETSASSIST_AUTH_NONCE_SIZE);
  SetState(ssConnecting, Format('%s:%d', [AHost, APort]));
  FTransport.Connect(AHost, APort, AExpectedCertificateSha256);
end;

procedure TSessionController.StartNegotiation;
begin
  SetState(ssNegotiating, 'Exchanging protocol identity and authentication nonce');
  FTransport.Send(EncodeTextMessage(mtHello, FLocalName));
  FTransport.Send(EncodeProtocolVersion);
  FTransport.Send(EncodeAuthenticationMessage(mtAuthNonce, FLocalNonce));
  TryStartAuthentication;
end;

procedure TSessionController.TryStartAuthentication;
var
  Request: TBytes;
  ServerIdentity: TBytes;
begin
  if not (FPeerHelloReceived and FPeerVersionReceived and
    FPeerNonceReceived) then
    Exit;
  if Length(FAuthenticationContext) > 0 then
    Exit;
  FAuthenticationContext := BuildAuthenticationContext(FRole, FLocalName,
    FPeerName, FLocalNonce, FPeerNonce, LETSASSIST_PROTOCOL_MAJOR,
    LETSASSIST_PROTOCOL_MINOR);
  SetState(ssAuthenticating, 'Authenticating the temporary support code');
  if FRole = arAssistant then
  begin
    ServerIdentity := OpaqueServerIdentityBytes;
    try
      FClientLogin := FCrypto.StartClientLogin(FSupportCode, ServerIdentity,
        FAuthenticationContext, Request);
      SecureClearBytes(FSupportCode);
      FTransport.Send(EncodeAuthenticationMessage(
        mtOpaqueCredentialRequest, Request));
      SecureClearBytes(Request);
    finally
      SecureClearBytes(ServerIdentity);
    end;
  end;
end;

procedure TSessionController.SetReady;
begin
  if Length(FSessionKey) <> LETSASSIST_SESSION_KEY_SIZE then
    raise ELetsAssistCrypto.Create('Authenticated session key is unavailable');
  SetState(ssReady, 'Protocol negotiation and OPAQUE authentication complete');
end;

procedure TSessionController.Ping(ANonce: QWord);
begin
  if FState <> ssReady then
    raise Exception.Create('The session is not ready');
  NotifyMessage(mtPing, UIntToStr(ANonce));
  FTransport.Send(EncodeNonceMessage(mtPing, ANonce));
end;

procedure TSessionController.Disconnect(const AReason: UTF8String);
begin
  if FState in [ssNegotiating, ssAuthenticating, ssReady] then
  begin
    SetState(ssDisconnecting, string(AReason));
    FTransport.SendFinal(EncodeTextMessage(mtDisconnect, AReason));
  end
  else
    FTransport.Disconnect;
end;

procedure TSessionController.HandleFrame(const AFrame: TProtocolFrame);
var
  AuthPayload: TBytes;
  CredentialFinalization: TBytes;
  Nonce: QWord;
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
        if (PeerVersion.Major <> LETSASSIST_PROTOCOL_MAJOR) or
          (PeerVersion.Minor <> LETSASSIST_PROTOCOL_MINOR) then
          raise EProtocolError.CreateFmt('Unsupported peer version %d.%d',
            [PeerVersion.Major, PeerVersion.Minor]);
        FPeerVersionReceived := True;
        NotifyMessage(mtProtocolVersion, Format('%d.%d',
          [PeerVersion.Major, PeerVersion.Minor]));
      end;
    mtPing:
      begin
        if FState <> ssReady then
          raise EProtocolError.Create('PING received before authentication');
        Nonce := DecodeNonce(AFrame);
        NotifyMessage(mtPing, UIntToStr(Nonce));
        FTransport.Send(EncodeNonceMessage(mtPong, Nonce));
      end;
    mtPong:
      begin
        if FState <> ssReady then
          raise EProtocolError.Create('PONG received before authentication');
        Nonce := DecodeNonce(AFrame);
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
          NotifyMessage(mtOpaqueCredentialFinalization,
            Format('%d-byte authentication message', [Length(AuthPayload)]));
          FServerLogin.Free;
          FServerLogin := nil;
          FTransport.Send(EncodeAuthenticationMessage(
            mtAuthenticationSuccess, nil));
          SetReady;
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
        SetReady;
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
begin
  try
    FDecoder.Append(AData);
    while FDecoder.TryReadFrame(Frame) do
      HandleFrame(Frame);
  except
    on E: EOpaqueAuthenticationFailed do
      AuthenticationFailed('Temporary support code was rejected');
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

function TSessionController.State: TSessionState;
begin
  Result := FState;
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
    ssAuthenticating:
      Result := 'Authenticating';
    ssReady:
      Result := 'Ready';
    ssDisconnecting:
      Result := 'Disconnecting';
    ssFailed:
      Result := 'Failed';
  end;
end;

end.
