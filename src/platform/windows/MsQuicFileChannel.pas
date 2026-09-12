unit MsQuicFileChannel;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, MsQuicTypes, MsQuicApi, LetsAssistProtocol, LetsAssistLog, LetsAssistTransportIntf;
type
  TMsQuicFileChannel = class
  private
    FApi: PMsQuicApiTable;
    FSend, FReceive: HQUIC;
    FStarted, FClosing: Boolean;
    FLock, FApiLock: TRTLCriticalSection;
    FPending: QWord;
    FContexts: TList;
    FDecoder: TProtocolDecoder;
    FHandler: TFilePacketHandler;
    FPriority: Word;
    FLogger: ILogger;
  public
    constructor Create(Api:PMsQuicApiTable; Logger:ILogger);
    destructor Destroy; override;
    procedure Close;
    procedure Accept(Stream:HQUIC);
    function Send(Connection:HQUIC; const Data:TBytes):Boolean;
    procedure SetPriority(Foreground:Boolean);
    function Handle(Stream:HQUIC; Event:PQuicStreamEvent):TQuicStatus;
    property OnPacket:TFilePacketHandler read FHandler write FHandler;
  end;
implementation
uses Math;
type
  PFileSend=^TFileSend;
  TFileSend=record Buffer:TQuicBuffer; Data:TBytes; end;
function FileCallback(Stream:HQUIC; Context:Pointer; Event:PQuicStreamEvent):TQuicStatus; cdecl;
begin
  try Result:=TMsQuicFileChannel(Context).Handle(Stream,Event);
  except Result:=QUIC_STATUS_INTERNAL_ERROR; end;
end;
constructor TMsQuicFileChannel.Create(Api:PMsQuicApiTable; Logger:ILogger);
begin
  inherited Create; FApi:=Api; FLogger:=Logger; InitCriticalSection(FLock); InitCriticalSection(FApiLock);
  FContexts:=TList.Create; FDecoder:=TProtocolDecoder.Create;
end;
destructor TMsQuicFileChannel.Destroy;
begin Close; FDecoder.Free; FContexts.Free; DoneCriticalSection(FLock); DoneCriticalSection(FApiLock); inherited Destroy; end;
procedure TMsQuicFileChannel.Close;
var S,R:HQUIC; I:Integer;
begin
  EnterCriticalSection(FApiLock);
  try
  EnterCriticalSection(FLock);
  try FClosing:=True; S:=FSend; R:=FReceive; finally LeaveCriticalSection(FLock); end;
  { StreamClose synchronizes outstanding callbacks; never hold FLock here. }
  if Assigned(S) then FApi^.StreamClose(S);
  if Assigned(R) then FApi^.StreamClose(R);
  EnterCriticalSection(FLock);
  try
    FSend:=nil; FReceive:=nil; FStarted:=False;
    for I:=0 to FContexts.Count-1 do Dispose(PFileSend(FContexts[I]));
    FContexts.Clear; FPending:=0; FDecoder.Clear; FClosing:=False;
  finally LeaveCriticalSection(FLock); end;
  finally LeaveCriticalSection(FApiLock); end;
end;
procedure TMsQuicFileChannel.Accept(Stream:HQUIC);
var Allowed:Boolean;
begin
  EnterCriticalSection(FLock);
  try Allowed:=not FClosing and not Assigned(FReceive);
    if Allowed then FReceive:=Stream;
  finally LeaveCriticalSection(FLock); end;
  FApi^.SetCallbackHandler(Stream,Pointer(@FileCallback),Self);
  if not Allowed then FApi^.StreamShutdown(Stream,QUIC_STREAM_SHUTDOWN_FLAG_ABORT_SEND or QUIC_STREAM_SHUTDOWN_FLAG_ABORT_RECEIVE,1);
end;
procedure TMsQuicFileChannel.SetPriority(Foreground:Boolean);
var S:HQUIC; Status:TQuicStatus;
begin
  EnterCriticalSection(FApiLock);
  try
    if Foreground then FPriority:=60000 else FPriority:=0;
    S:=FSend;
    if Assigned(S) and not FClosing then begin
      Status:=FApi^.SetParam(S,QUIC_PARAM_STREAM_PRIORITY,SizeOf(FPriority),@FPriority);
      if Assigned(FLogger) then FLogger.Log(llInfo,Format('File stream priority=%d applied=%s',[FPriority,BoolToStr(not QuicFailed(Status),True)]));
    end;
  finally LeaveCriticalSection(FApiLock); end;
end;
function TMsQuicFileChannel.Send(Connection:HQUIC; const Data:TBytes):Boolean;
var C:PFileSend; Status:TQuicStatus; Flags:Cardinal;
begin
  Result:=False;
  if not Assigned(Connection) or (Length(Data)=0) or (Length(Data)>65536) then Exit;
  { Serialize API callers with Close, without holding the callback-state lock
    across synchronous MsQuic API calls (OpenSSL may wait for its worker). }
  EnterCriticalSection(FApiLock);
  try
    EnterCriticalSection(FLock);
    try if FClosing or (FPending+QWord(Length(Data))>8*1024*1024) then Exit;
    finally LeaveCriticalSection(FLock); end;
    if not Assigned(FSend) then begin
      Status:=FApi^.StreamOpen(Connection,1,Pointer(@FileCallback),Self,FSend);
      if QuicFailed(Status) then begin FSend:=nil; Exit; end;
      FApi^.SetParam(FSend,QUIC_PARAM_STREAM_PRIORITY,SizeOf(FPriority),@FPriority);
      if Assigned(FLogger) then FLogger.Log(llInfo,Format('Dedicated QUIC file send stream opened, priority=%d',[FPriority]));
    end;
    New(C); C^.Data:=Copy(Data); C^.Buffer.Length:=Length(Data); C^.Buffer.Buffer:=@C^.Data[0];
    if FStarted then Flags:=QUIC_SEND_FLAG_NONE else Flags:=QUIC_SEND_FLAG_START;
    EnterCriticalSection(FLock);
    try FContexts.Add(C); Inc(FPending,Length(Data));
    finally LeaveCriticalSection(FLock); end;
    Status:=FApi^.StreamSend(FSend,@C^.Buffer,1,Flags,C);
    if QuicFailed(Status) then begin
      EnterCriticalSection(FLock);
      try FContexts.Remove(C); Dec(FPending,Length(C^.Data)); Dispose(C);
      finally LeaveCriticalSection(FLock); end;
      Exit;
    end;
    FStarted:=True; Result:=True;
  finally LeaveCriticalSection(FApiLock); end;
end;
function TMsQuicFileChannel.Handle(Stream:HQUIC; Event:PQuicStreamEvent):TQuicStatus;
var B:PQuicBuffer; I,Offset,Count:Integer; Bytes:TBytes; Frame:TProtocolFrame; Text:UTF8String; C:PFileSend;
begin
  Result:=QUIC_STATUS_SUCCESS;
  case Event^.EventType of
    QUIC_STREAM_EVENT_RECEIVE:
      begin
        if (Stream<>FReceive) or FClosing then Exit;
        B:=Event^.ReceiveData.Buffers;
        for I:=1 to Event^.ReceiveData.BufferCount do begin
          if (B^.Length>4*1024*1024) or ((B^.Length>0) and (B^.Buffer=nil)) then Exit(QUIC_STATUS_INTERNAL_ERROR);
          Offset:=0;
          while Offset<Integer(B^.Length) do begin
            Count:=Min(Integer(B^.Length)-Offset,LETSASSIST_FRAME_HEADER_SIZE+LETSASSIST_MAX_PAYLOAD_SIZE-FDecoder.BufferedByteCount);
            if Count<=0 then Exit(QUIC_STATUS_INTERNAL_ERROR);
            SetLength(Bytes,Count); Move((B^.Buffer+Offset)^,Bytes[0],Count); Inc(Offset,Count);
            FDecoder.Append(Bytes);
            while FDecoder.TryReadFrame(Frame) do begin
              if (Frame.MessageType<>mtFileTransfer) or (Length(Frame.Payload)>60000) then Exit(QUIC_STATUS_INTERNAL_ERROR);
              Text:=DecodeTextPayload(Frame);
              if Assigned(FHandler) then FHandler(Text);
            end;
          end;
          Inc(B);
        end;
      end;
    QUIC_STREAM_EVENT_SEND_COMPLETE:
      begin
        C:=PFileSend(Event^.SendComplete.ClientContext);
        if Assigned(C) then begin
          EnterCriticalSection(FLock);
          try if FContexts.Remove(C)>=0 then begin Dec(FPending,Length(C^.Data)); Dispose(C); end;
          finally LeaveCriticalSection(FLock); end;
        end;
      end;
    QUIC_STREAM_EVENT_SHUTDOWN_COMPLETE:
      if (Stream<>FSend) and (Stream<>FReceive) then FApi^.StreamClose(Stream);
  end;
end;
end.
