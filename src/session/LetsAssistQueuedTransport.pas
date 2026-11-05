unit LetsAssistQueuedTransport;
{$mode objfpc}{$H+}
{$interfaces corba}
interface
uses LetsAssistEventTiming, SysUtils, Classes, LetsAssistTransportIntf, LetsAssistLog,
  MsQuicTransport, MsQuicCredentialIntf;
type
  TQueuedTransportEvent = record
    IsData, IsFile: Boolean;
    Generation, EnqueuedTick: QWord;
    FilePacket: UTF8String;
    State: TTransportState;
    Detail: string;
    Data: TBytes;
  end;
  TQueuedTransportEvents = array of TQueuedTransportEvent;
  TTransportQueueStatistics = record
    Enqueued, Dispatched, Batches, MaxBatch, WaitTotalMs, WaitMaxMs: QWord;
    WaitHistogram: array[0..63] of QWord; { Last bucket includes >= 63 ms. }
  end;
  { All controller calls and Pump belong to one owner thread. MsQuic workers
    only append events; they never call the session controller or LCL. }
  TQueuedSessionTransport = class(TObject, ILetsAssistTransport, ILetsAssistTransportObserver,
    ILetsAssistVideoTransport, ILetsAssistFileTransport, ILetsAssistDiagnosticTransport)
  private
    FTransport: TMsQuicTransport;
    FObserver: ILetsAssistTransportObserver;
    FLock: TRTLCriticalSection;
    FEvents: TQueuedTransportEvents;
    FBytes: SizeInt;
    FOverflow: Boolean;
    FFileHandler: TFilePacketHandler;
    FFileBytes, FFileCount: SizeInt;
    FGeneration: QWord;
    FPumping: Boolean; { Owner thread only; nested event loops must not reorder. }
    FOnQueueReady: TNotifyEvent;
    FStatistics: TTransportQueueStatistics;
    FDispatchTiming: TEventTimingAccumulator;
    procedure FilePacketReceived(const Packet: UTF8String);
    procedure Enqueue(const Event: TQueuedTransportEvent);
    procedure ClearQueue;
  public
    constructor Create(Logger: ILogger; const LibraryPath: string;
      Credential: IMsQuicCredentialSource; LoopbackOnly: Boolean = False);
    destructor Destroy; override;
    { Video callbacks feed the existing parser/async decoder directly. The
      observer owns no GUI; SetVideoObserver(nil) joins outstanding callbacks. }
    procedure SetVideoObserver(Observer: ILetsAssistVideoTransportObserver);
    procedure OpenVideoSend;
    procedure SendVideo(const Data: TBytes);
    procedure FinishVideoSend;
    procedure ResetVideo;
    function VideoSendClosed: Boolean;
    function PendingVideoBytes: QWord;
    function VideoSendStatistics: TVideoTransportSendStatistics;
    function ControlSendStatistics:TControlTransportStatistics;
    function CanSendDiagnostic:Boolean;
    function TrySendDiagnostic(const Data:TBytes):Boolean;
    function TrySendFile(const Data: TBytes): Boolean;
    procedure SetFileHandler(Handler: TFilePacketHandler);
    procedure SetFileForeground(Foreground: Boolean);
    { Notification runs under FLock on the native producer. It must only
      schedule the owner thread; it must not Pump, block, or reenter transport.
      Setting nil joins an in-flight notification before the owner is freed. }
    procedure SetQueueNotification(Notify: TNotifyEvent);
    function TakeQueueStatistics: TTransportQueueStatistics;
    function TakeControlReceiveTiming:TEventTimingWindow;
    function TakeControlCompletionTiming:TEventTimingWindow;
    function TakeControlDispatchTiming:TEventTimingWindow;
    procedure Pump;
    procedure SetObserver(Observer: ILetsAssistTransportObserver);
    procedure StartListener(Port: Word);
    procedure Connect(const Host: string; Port: Word);
    procedure Send(const Data: TBytes);
    procedure SendFinal(const Data: TBytes);
    procedure Disconnect;
    procedure Stop;
    function State: TTransportState;
    function AuthenticationChannelBinding: TBytes;
    procedure TransportStateChanged(AState: TTransportState; const Detail: string);
    procedure TransportDataReceived(const Data: TBytes);
  end;
implementation
function TQueuedSessionTransport.TakeControlCompletionTiming:TEventTimingWindow;
begin Result:=FTransport.TakeControlCompletionTiming;end;
function TQueuedSessionTransport.TakeControlReceiveTiming:TEventTimingWindow;
begin Result:=FTransport.TakeControlReceiveTiming;end;
function TQueuedSessionTransport.TakeControlDispatchTiming:TEventTimingWindow;
begin Result:=FDispatchTiming.Take;end;
function TQueuedSessionTransport.ControlSendStatistics:TControlTransportStatistics;
begin Result:=FTransport.ControlSendStatistics;end;
function TQueuedSessionTransport.CanSendDiagnostic:Boolean;
begin Result:=FTransport.CanSendDiagnostic;end;
function TQueuedSessionTransport.TrySendDiagnostic(const Data:TBytes):Boolean;
begin Result:=FTransport.TrySendDiagnostic(Data);end;
function TQueuedSessionTransport.TrySendFile(const Data: TBytes): Boolean;
begin Result := FTransport.TrySendFile(Data); end;
procedure TQueuedSessionTransport.SetFileHandler(Handler: TFilePacketHandler);
begin FFileHandler := Handler; end;
procedure TQueuedSessionTransport.SetFileForeground(Foreground: Boolean);
begin FTransport.SetFileForeground(Foreground); end;
procedure TQueuedSessionTransport.FilePacketReceived(const Packet: UTF8String);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent);
  Event.IsFile := True; Event.FilePacket := Packet; Enqueue(Event);
end;
procedure TQueuedSessionTransport.SetVideoObserver(Observer: ILetsAssistVideoTransportObserver);
begin FTransport.SetVideoObserver(Observer); end;
procedure TQueuedSessionTransport.OpenVideoSend;
begin FTransport.OpenVideoSend; end;
procedure TQueuedSessionTransport.SendVideo(const Data: TBytes);
begin FTransport.SendVideo(Data); end;
procedure TQueuedSessionTransport.FinishVideoSend;
begin FTransport.FinishVideoSend; end;
procedure TQueuedSessionTransport.ResetVideo;
begin FTransport.ResetVideo; end;
function TQueuedSessionTransport.VideoSendClosed: Boolean;
begin Result := FTransport.VideoSendClosed; end;
function TQueuedSessionTransport.PendingVideoBytes: QWord;
begin Result := FTransport.PendingVideoBytes; end;
function TQueuedSessionTransport.VideoSendStatistics: TVideoTransportSendStatistics;
begin Result := FTransport.VideoSendStatistics; end;
constructor TQueuedSessionTransport.Create(Logger: ILogger; const LibraryPath: string;
  Credential: IMsQuicCredentialSource; LoopbackOnly: Boolean);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FTransport := TMsQuicTransport.Create(Logger, LibraryPath, Credential, LoopbackOnly);
  FTransport.SetObserver(Self);
  FTransport.SetFileHandler(@FilePacketReceived);
end;
destructor TQueuedSessionTransport.Destroy;
begin
  SetQueueNotification(nil);
  FObserver := nil;
  { Stop/close joins native callbacks before the queue and lock are destroyed. }
  FTransport.Free;
  ClearQueue;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;
procedure TQueuedSessionTransport.ClearQueue;
begin
  EnterCriticalSection(FLock);
  try
    Inc(FGeneration); FEvents := nil; FBytes := 0; FFileBytes := 0;
    FFileCount := 0; FOverflow := False;
    FDispatchTiming.Reset;
  finally LeaveCriticalSection(FLock); end;
end;
procedure TQueuedSessionTransport.Enqueue(const Event: TQueuedTransportEvent);
var N: SizeInt;
begin
  EnterCriticalSection(FLock);
  try
    if FOverflow then Exit;
    N := Length(FEvents);
    { Separate bounded file backlog: one 8 MiB flow-control window expands
      to about 11 MiB in the existing base64 protocol. Never drop a chunk. }
    if (N >= 4096) or (FBytes + Length(Event.Data) > 4 * 1024 * 1024) or
      (Event.IsFile and ((Length(Event.FilePacket)>60000) or
       (FFileCount>=512) or (FFileBytes+Length(Event.FilePacket)>32*1024*1024))) then
    begin
      FOverflow := True;
      if Assigned(FOnQueueReady) then FOnQueueReady(Self);
      Exit;
    end;
    SetLength(FEvents, N + 1);
    FEvents[N] := Event; FEvents[N].Generation := FGeneration;
    FEvents[N].EnqueuedTick := GetTickCount64;
    Inc(FStatistics.Enqueued);
    if Event.IsFile then begin Inc(FFileCount); Inc(FFileBytes, Length(Event.FilePacket)); end;
    Inc(FBytes, Length(Event.Data));
    if Assigned(FOnQueueReady) then FOnQueueReady(Self);
  finally LeaveCriticalSection(FLock); end;
end;
procedure TQueuedSessionTransport.SetQueueNotification(Notify: TNotifyEvent);
begin
  EnterCriticalSection(FLock);
  try
    FOnQueueReady := Notify;
    if Assigned(FOnQueueReady) and ((Length(FEvents) <> 0) or FOverflow) then
      FOnQueueReady(Self);
  finally LeaveCriticalSection(FLock); end;
end;
function TQueuedSessionTransport.TakeQueueStatistics: TTransportQueueStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
    FStatistics := Default(TTransportQueueStatistics);
  finally LeaveCriticalSection(FLock); end;
end;
procedure TQueuedSessionTransport.Pump;
var
  Events: TQueuedTransportEvents;
  Event: TQueuedTransportEvent;
  Overflow: Boolean;
  WaitMs, DispatchTick: QWord;
  Bucket: Integer;
begin
  if FPumping then Exit;
  FPumping := True;
  try
    EnterCriticalSection(FLock);
    try
      Events := FEvents; FEvents := nil; FBytes := 0; FFileCount := 0; FFileBytes := 0;
      Overflow := FOverflow; FOverflow := False;
      if Length(Events) <> 0 then
      begin
        Inc(FStatistics.Batches);
        if QWord(Length(Events)) > FStatistics.MaxBatch then
          FStatistics.MaxBatch := Length(Events);
      end;
    finally LeaveCriticalSection(FLock); end;
    if Overflow then
    begin
      FTransport.Stop;
      ClearQueue;
      if Assigned(FObserver) then
        FObserver.TransportStateChanged(tsFailed, 'Session event queue limit exceeded');
      Exit;
    end;
    for Event in Events do
      if Event.Generation = FGeneration then
      begin
        WaitMs := GetTickCount64 - Event.EnqueuedTick;
        if WaitMs > 63 then Bucket := 63 else Bucket := WaitMs;
        EnterCriticalSection(FLock);
        try
          Inc(FStatistics.Dispatched);
          Inc(FStatistics.WaitTotalMs, WaitMs);
          Inc(FStatistics.WaitHistogram[Bucket]);
          if WaitMs > FStatistics.WaitMaxMs then FStatistics.WaitMaxMs := WaitMs;
        finally LeaveCriticalSection(FLock); end;
        if Event.IsFile then
        begin
          if Assigned(FFileHandler) then FFileHandler(Event.FilePacket);
        end
        else if Assigned(FObserver) then
          if Event.IsData then begin
            DispatchTick:=GetTickCount64;
            FDispatchTiming.Arrival(DispatchTick,Length(Event.Data));
            try FObserver.TransportDataReceived(Event.Data);
            finally
              { A controller may stop/reconnect while consuming a disconnect
                frame. Do not append its old call cost to the new generation. }
              if Event.Generation=FGeneration then
                FDispatchTiming.CallElapsed(DispatchTick,GetTickCount64);
            end;
          end
          else FObserver.TransportStateChanged(Event.State, Event.Detail);
      end;
  finally
    FPumping := False;
    { Enqueues concurrent with this batch, including callbacks dispatched from
      a nested modal loop, get one more owner notification. Never recurse Pump. }
    EnterCriticalSection(FLock);
    try
      if Assigned(FOnQueueReady) and ((Length(FEvents) <> 0) or FOverflow) then
        FOnQueueReady(Self);
    finally LeaveCriticalSection(FLock); end;
  end;
end;
procedure TQueuedSessionTransport.SetObserver(Observer: ILetsAssistTransportObserver);
begin FObserver := Observer; end;
procedure TQueuedSessionTransport.StartListener(Port: Word);
begin FTransport.Stop; ClearQueue; FTransport.StartListener(Port); end;
procedure TQueuedSessionTransport.Connect(const Host: string; Port: Word);
begin FTransport.Stop; ClearQueue; FTransport.Connect(Host, Port); end;
procedure TQueuedSessionTransport.Send(const Data: TBytes);
begin FTransport.Send(Data); end;
procedure TQueuedSessionTransport.SendFinal(const Data: TBytes);
begin FTransport.SendFinal(Data); end;
procedure TQueuedSessionTransport.Disconnect;
begin FTransport.Disconnect; end;
procedure TQueuedSessionTransport.Stop;
begin
  FTransport.Stop;
  ClearQueue;
  { Explicit cancellation discards events from the terminated connection. }
  TransportStateChanged(tsIdle, 'Transport stopped');
end;
function TQueuedSessionTransport.State: TTransportState;
begin Result := FTransport.State; end;
function TQueuedSessionTransport.AuthenticationChannelBinding: TBytes;
begin Result := FTransport.AuthenticationChannelBinding; end;
procedure TQueuedSessionTransport.TransportStateChanged(AState: TTransportState; const Detail: string);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent); Event.State := AState; Event.Detail := Detail;
  Enqueue(Event);
end;
procedure TQueuedSessionTransport.TransportDataReceived(const Data: TBytes);
var Event: TQueuedTransportEvent;
begin
  Event := Default(TQueuedTransportEvent); Event.IsData := True; Event.Data := Copy(Data);
  Enqueue(Event);
end;
end.
