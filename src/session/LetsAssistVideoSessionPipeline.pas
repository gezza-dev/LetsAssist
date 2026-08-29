unit LetsAssistVideoSessionPipeline;

{$mode objfpc}{$H+}
{$interfaces corba}

interface

uses
  LetsAssistSession,
  LetsAssistTransportIntf,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  LetsAssistVideoProtocol,
  SysUtils;

type
  TSessionVideoWireSink = class(TInterfacedObject, IVideoWireSink)
  private
    FSession: TSessionController;
  public
    constructor Create(ASession: TSessionController);
    procedure ConsumeVideoWireData(const AData: TBytes);
  end;

  TSessionVideoReceivePipeline = class(TObject,
    ILetsAssistVideoTransportObserver)
  private
    FDecoder: IVideoDecoder;
    FErrorDetail: string;
    FFrameSink: IDecodedVideoFrameSink;
    FLock: TRTLCriticalSection;
    FParser: TVideoStreamParser;
    FTransportClosed: Boolean;
    FValidator: TVideoStreamStateValidator;
    procedure Fail(const ADetail: string);
    procedure ProcessMessage(var AMessage: TVideoWireMessage);
  public
    constructor Create(const ADecoder: IVideoDecoder;
      const AFrameSink: IDecodedVideoFrameSink);
    destructor Destroy; override;
    procedure VideoTransportDataReceived(const AData: TBytes);
    procedure VideoTransportClosed;
    function ErrorDetail: string;
    function Failed: Boolean;
    function Finished: Boolean;
  end;

implementation

constructor TSessionVideoWireSink.Create(ASession: TSessionController);
begin
  inherited Create;
  if not Assigned(ASession) then
    raise EArgumentNilException.Create('Video session is required');
  FSession := ASession;
end;

procedure TSessionVideoWireSink.ConsumeVideoWireData(const AData: TBytes);
begin
  if FSession.CanSendVideo then
    try
      FSession.SendVideo(AData);
    except
      { Session state and the QUIC stream close asynchronously. A send which
        loses that race is a normal teardown condition; genuine failures while
        the session is still video-capable remain fatal. }
      if FSession.CanSendVideo then
        raise;
    end;
end;

constructor TSessionVideoReceivePipeline.Create(const ADecoder: IVideoDecoder;
  const AFrameSink: IDecodedVideoFrameSink);
begin
  inherited Create;
  if not Assigned(ADecoder) then
    raise EArgumentNilException.Create('Video decoder is required');
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  FDecoder := ADecoder;
  FFrameSink := AFrameSink;
  InitCriticalSection(FLock);
  FParser := TVideoStreamParser.Create;
  FValidator := TVideoStreamStateValidator.Create;
end;

destructor TSessionVideoReceivePipeline.Destroy;
begin
  FDecoder.Reset;
  FValidator.Free;
  FParser.Free;
  DoneCriticalSection(FLock);
  FFrameSink := nil;
  FDecoder := nil;
  inherited Destroy;
end;

procedure TSessionVideoReceivePipeline.Fail(const ADetail: string);
begin
  if FErrorDetail = '' then
    FErrorDetail := ADetail;
end;

procedure TSessionVideoReceivePipeline.ProcessMessage(
  var AMessage: TVideoWireMessage);
var
  Configuration: TVideoEncoderConfiguration;
  Packet: TEncodedVideoPacket;
begin
  FValidator.Accept(AMessage);
  case AMessage.MessageType of
    vwmtConfiguration:
      begin
        Configuration := DecodeVideoConfiguration(AMessage);
        FDecoder.Configure(Configuration);
      end;
    vwmtFrame:
      begin
        Packet := Default(TEncodedVideoPacket);
        try
          Packet.Codec := AMessage.Codec;
          Packet.TimestampMilliseconds := AMessage.TimestampMilliseconds;
          Packet.DurationMilliseconds := AMessage.DurationMilliseconds;
          if vwfKeyFrame in AMessage.Flags then
            Include(Packet.Flags, vpfKeyFrame);
          Packet.Data := Copy(AMessage.Payload);
          FDecoder.DecodePacket(Packet, FFrameSink);
        finally
          ClearEncodedVideoPacket(Packet);
        end;
      end;
    vwmtEndOfStream:
      FDecoder.Drain(FFrameSink);
  end;
end;

procedure TSessionVideoReceivePipeline.VideoTransportDataReceived(
  const AData: TBytes);
var
  Message: TVideoWireMessage;
begin
  EnterCriticalSection(FLock);
  try
    if FErrorDetail <> '' then
      Exit;
    try
      FParser.Append(AData);
      while FParser.TryRead(Message) do
        try
          ProcessMessage(Message);
        finally
          ClearVideoWireMessage(Message);
        end;
    except
      on E: Exception do
      begin
        Fail(E.ClassName + ': ' + E.Message);
        try
          FDecoder.Reset;
        except
          { Preserve the first receive failure. }
        end;
      end;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TSessionVideoReceivePipeline.VideoTransportClosed;
begin
  EnterCriticalSection(FLock);
  try
    try
      if FErrorDetail = '' then
      begin
        if FParser.BufferedByteCount <> 0 then
          Fail('Video transport closed with an incomplete wire message')
        else if not FValidator.IsFinished then
          Fail('Video transport closed before end of stream')
        else
          FTransportClosed := True;
      end;
    finally
      FDecoder.Reset;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSessionVideoReceivePipeline.ErrorDetail: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FErrorDetail;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSessionVideoReceivePipeline.Failed: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FErrorDetail <> '';
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TSessionVideoReceivePipeline.Finished: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := (FErrorDetail = '') and FTransportClosed and
      FValidator.IsFinished and (FParser.BufferedByteCount = 0);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
