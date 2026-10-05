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
    FCodec: TVideoCodec;
    FAllowedCodecs: set of TVideoCodec;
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
      const AFrameSink: IDecodedVideoFrameSink; ACodec: TVideoCodec = vcH264; AllowCodecChanges: Boolean = False; AllowH264: Boolean = True; AllowHevc: Boolean = True);
    destructor Destroy; override;
    procedure VideoTransportDataReceived(const AData: TBytes);
    procedure VideoTransportClosed;
    function CurrentCodec: TVideoCodec;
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
  if not FSession.CanSendVideo then
    Exit;
  try
    FSession.SendVideo(AData);
  except
    { The transport saying so outright. This is the end of a session reaching
      the send before the session's own state has caught up with it, and no
      amount of asking the state can be quicker than the answer the send just
      returned. }
    on ETransportStreamGone do
      ;
    { And the same question asked of the state, for anything that arrives
      without that answer attached.

      Teardown reaches the two halves of the send path on different threads
      and in either order, so both have to be consulted. When the peer
      disconnects, the QUIC stream is torn down by the transport callback
      while the session is still ssReady, because the DISCONNECT control
      message has not been read yet; asking only whether the session can still
      send therefore reports a healthy session and turns a lost race into a
      fatal error - which is exactly what it did, until the transport was
      given a way to say it plainly. A failure with the stream still open is
      genuine and stays fatal. }
    on E: Exception do
      if FSession.CanSendVideo and not FSession.VideoSendClosed then
        raise;
  end;
end;

constructor TSessionVideoReceivePipeline.Create(const ADecoder: IVideoDecoder;
  const AFrameSink: IDecodedVideoFrameSink; ACodec: TVideoCodec; AllowCodecChanges, AllowH264, AllowHevc: Boolean);
begin
  inherited Create;
  if not Assigned(ADecoder) then
    raise EArgumentNilException.Create('Video decoder is required');
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  FDecoder := ADecoder;
  FFrameSink := AFrameSink;
  FCodec:=ACodec;
  InitCriticalSection(FLock);
  FParser := TVideoStreamParser.Create;
  FValidator := TVideoStreamStateValidator.Create;
  FValidator.AllowCodecChanges:=AllowCodecChanges;
  FAllowedCodecs:=[ACodec];
  if AllowCodecChanges then begin
    if AllowH264 then Include(FAllowedCodecs,vcH264);
    if AllowHevc then Include(FAllowedCodecs,vcHevc);
  end;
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
  if not (AMessage.Codec in FAllowedCodecs) then
    raise EVideoWireProtocol.Create('Video codec differs from the negotiated catalog');
  FValidator.Accept(AMessage);
  case AMessage.MessageType of
    vwmtConfiguration:
      begin
        Configuration := DecodeVideoConfiguration(AMessage);
        FDecoder.Configure(Configuration);
        FCodec:=AMessage.Codec;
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

function TSessionVideoReceivePipeline.CurrentCodec: TVideoCodec;
begin EnterCriticalSection(FLock);try Result:=FCodec;finally LeaveCriticalSection(FLock);end;end;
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
