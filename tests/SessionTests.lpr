program SessionTests;

{$mode objfpc}{$H+}
{$interfaces corba}

uses
  LetsAssistLog,
  LetsAssistProtocol,
  LetsAssistSession,
  LetsAssistTransportIntf,
  SysUtils;

type
  TByteArrayList = array of TBytes;

  TMockTransport = class(TObject, ILetsAssistTransport)
  private
    FDisconnected: Boolean;
    FObserver: ILetsAssistTransportObserver;
    FSent: TByteArrayList;
    FState: TTransportState;
  public
    procedure SetObserver(AObserver: ILetsAssistTransportObserver);
    procedure StartListener(APort: Word; const ACertificateSha1: string);
    procedure Connect(const AHost: string; APort: Word;
      const AExpectedCertificateSha256: string);
    procedure Send(const AData: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    procedure EmitConnected;
    procedure EmitData(const AData: TBytes);
    property Disconnected: Boolean read FDisconnected;
    property Sent: TByteArrayList read FSent;
  end;

  TMockSessionObserver = class(TObject, ILetsAssistSessionObserver)
  private
    FLastMessage: TMessageType;
    FLastMessageDetail: string;
    FState: TSessionState;
  public
    procedure SessionStateChanged(AState: TSessionState;
      const ADetail: string);
    procedure SessionMessage(AMessageType: TMessageType;
      const ADetail: string);
    property LastMessage: TMessageType read FLastMessage;
    property LastMessageDetail: string read FLastMessageDetail;
    property State: TSessionState read FState;
  end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure TMockTransport.SetObserver(AObserver: ILetsAssistTransportObserver);
begin
  FObserver := AObserver;
end;

procedure TMockTransport.StartListener(APort: Word;
  const ACertificateSha1: string);
begin
  FState := tsListening;
end;

procedure TMockTransport.Connect(const AHost: string; APort: Word;
  const AExpectedCertificateSha256: string);
begin
  FState := tsConnecting;
end;

procedure TMockTransport.Send(const AData: TBytes);
var
  Index: SizeInt;
begin
  Index := Length(FSent);
  SetLength(FSent, Index + 1);
  FSent[Index] := Copy(AData);
end;

procedure TMockTransport.Disconnect;
begin
  FDisconnected := True;
  FState := tsDisconnecting;
end;

procedure TMockTransport.Stop;
begin
  FState := tsIdle;
end;

function TMockTransport.State: TTransportState;
begin
  Result := FState;
end;

procedure TMockTransport.EmitConnected;
begin
  FState := tsConnected;
  FObserver.TransportStateChanged(tsConnected, 'mock connected');
end;

procedure TMockTransport.EmitData(const AData: TBytes);
begin
  FObserver.TransportDataReceived(AData);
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

function DecodeSingle(const AData: TBytes): TProtocolFrame;
var
  Decoder: TProtocolDecoder;
begin
  Result := Default(TProtocolFrame);
  Decoder := TProtocolDecoder.Create;
  try
    Decoder.Append(AData);
    Check(Decoder.TryReadFrame(Result), 'Expected one outbound frame');
    Check(Decoder.BufferedByteCount = 0, 'Unexpected trailing bytes');
  finally
    Decoder.Free;
  end;
end;

procedure TestNegotiationAndHeartbeat;
var
  Frame: TProtocolFrame;
  Logger: TNullLogger;
  Observer: TMockSessionObserver;
  Session: TSessionController;
  Transport: TMockTransport;
begin
  Transport := TMockTransport.Create;
  Logger := TNullLogger.Create;
  Observer := TMockSessionObserver.Create;
  Session := TSessionController.Create(Transport, Logger, 'local-peer');
  try
    Session.SetObserver(Observer);
    Session.Connect('127.0.0.1', 45820,
      '0000000000000000000000000000000000000000000000000000000000000000');
    Check(Observer.State = ssConnecting, 'Session did not start connecting');

    Transport.EmitConnected;
    Check(Length(Transport.Sent) = 2, 'Negotiation did not send two frames');
    Frame := DecodeSingle(Transport.Sent[0]);
    Check(Frame.MessageType = mtHello, 'First frame is not HELLO');
    Frame := DecodeSingle(Transport.Sent[1]);
    Check(Frame.MessageType = mtProtocolVersion,
      'Second frame is not PROTOCOL_VERSION');

    Transport.EmitData(EncodeTextMessage(mtHello, 'remote-peer'));
    Transport.EmitData(EncodeProtocolVersion);
    Check(Observer.State = ssReady, 'Session did not become ready');

    Transport.EmitData(EncodeNonceMessage(mtPing, 42));
    Frame := DecodeSingle(Transport.Sent[2]);
    Check(Frame.MessageType = mtPong, 'PING did not produce PONG');
    Check(DecodeNonce(Frame) = 42, 'PONG nonce mismatch');

    Session.Ping(84);
    Frame := DecodeSingle(Transport.Sent[3]);
    Check(Frame.MessageType = mtPing, 'Session ping was not sent');
    Transport.EmitData(EncodeNonceMessage(mtPong, 84));
    Check(Observer.LastMessage = mtPong, 'PONG was not observed');
    Check(Observer.LastMessageDetail = '84', 'Observed PONG nonce mismatch');

    Transport.EmitData(EncodeTextMessage(mtDisconnect, 'test complete'));
    Check(Transport.Disconnected, 'Peer DISCONNECT did not close transport');
  finally
    Session.Free;
    Observer.Free;
    Logger.Free;
    Transport.Free;
  end;
end;

begin
  try
    TestNegotiationAndHeartbeat;
    WriteLn('LetsAssist session tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
