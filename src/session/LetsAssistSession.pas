unit LetsAssistSession;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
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
    FLogger: ILogger;
    FLocalName: UTF8String;
    FObserver: ILetsAssistSessionObserver;
    FPeerHelloReceived: Boolean;
    FPeerVersionReceived: Boolean;
    FState: TSessionState;
    FTransport: ILetsAssistTransport;
    procedure HandleFrame(const AFrame: TProtocolFrame);
    procedure NotifyMessage(AMessageType: TMessageType;
      const ADetail: string);
    procedure SetState(AState: TSessionState; const ADetail: string);
    procedure StartNegotiation;
  public
    constructor Create(ATransport: ILetsAssistTransport; ALogger: ILogger;
      const ALocalName: UTF8String);
    destructor Destroy; override;
    procedure SetObserver(AObserver: ILetsAssistSessionObserver);
    procedure Listen(APort: Word; const ACertificateSha1: string);
    procedure StopListening;
    procedure Connect(const AHost: string; APort: Word;
      const AExpectedCertificateSha256: string);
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
  ALogger: ILogger; const ALocalName: UTF8String);
begin
  inherited Create;
  if not Assigned(ATransport) then
    raise EArgumentNilException.Create('Transport is required');
  FTransport := ATransport;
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
  FDecoder.Free;
  inherited Destroy;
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
  const ACertificateSha1: string);
begin
  FPeerHelloReceived := False;
  FPeerVersionReceived := False;
  FDecoder.Clear;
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
  const AExpectedCertificateSha256: string);
begin
  FPeerHelloReceived := False;
  FPeerVersionReceived := False;
  FDecoder.Clear;
  SetState(ssConnecting, Format('%s:%d', [AHost, APort]));
  FTransport.Connect(AHost, APort, AExpectedCertificateSha256);
end;

procedure TSessionController.StartNegotiation;
begin
  SetState(ssNegotiating, 'Exchanging protocol identity');
  FTransport.Send(EncodeTextMessage(mtHello, FLocalName));
  FTransport.Send(EncodeProtocolVersion);
end;

procedure TSessionController.Ping(ANonce: QWord);
begin
  if FState <> ssReady then
    raise Exception.Create('The session is not ready');
  FTransport.Send(EncodeNonceMessage(mtPing, ANonce));
  NotifyMessage(mtPing, UIntToStr(ANonce));
end;

procedure TSessionController.Disconnect(const AReason: UTF8String);
begin
  if FState in [ssNegotiating, ssReady] then
  begin
    SetState(ssDisconnecting, string(AReason));
    FTransport.SendFinal(EncodeTextMessage(mtDisconnect, AReason));
  end
  else
    FTransport.Disconnect;
end;

procedure TSessionController.HandleFrame(const AFrame: TProtocolFrame);
var
  Nonce: QWord;
  PeerVersion: TProtocolVersion;
begin
  if (AFrame.Version.Major <> LETSASSIST_PROTOCOL_MAJOR) or
    (AFrame.Version.Minor <> LETSASSIST_PROTOCOL_MINOR) then
    raise EProtocolError.CreateFmt('Unsupported frame version %d.%d',
      [AFrame.Version.Major, AFrame.Version.Minor]);

  case AFrame.MessageType of
    mtHello:
      begin
        FPeerHelloReceived := True;
        NotifyMessage(mtHello, string(DecodeTextPayload(AFrame)));
      end;
    mtProtocolVersion:
      begin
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
        Nonce := DecodeNonce(AFrame);
        NotifyMessage(mtPing, UIntToStr(Nonce));
        FTransport.Send(EncodeNonceMessage(mtPong, Nonce));
      end;
    mtPong:
      begin
        Nonce := DecodeNonce(AFrame);
        NotifyMessage(mtPong, UIntToStr(Nonce));
      end;
    mtDisconnect:
      begin
        NotifyMessage(mtDisconnect, string(DecodeTextPayload(AFrame)));
        SetState(ssDisconnecting, 'Peer requested disconnect');
      end;
  end;

  if (FState = ssNegotiating) and FPeerHelloReceived and
    FPeerVersionReceived then
    SetState(ssReady, 'Protocol negotiation complete');
end;

procedure TSessionController.TransportStateChanged(AState: TTransportState;
  const ADetail: string);
begin
  case AState of
    tsIdle:
      SetState(ssIdle, ADetail);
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
    on E: EProtocolError do
    begin
      SetState(ssFailed, E.Message);
      FTransport.Disconnect;
    end;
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
    ssReady:
      Result := 'Ready';
    ssDisconnecting:
      Result := 'Disconnecting';
    ssFailed:
      Result := 'Failed';
  end;
end;

end.
