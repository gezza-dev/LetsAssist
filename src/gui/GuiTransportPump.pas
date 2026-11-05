unit GuiTransportPump;
{$mode objfpc}{$H+}
interface
uses LetsAssistEventTiming, LetsAssistTransportIntf, Classes, SysUtils, Forms, LetsAssistQueuedTransport, LetsAssistLog;
type
  TGuiTransportPumpError = procedure(const Detail: string) of object;
  { LCL scheduling adapter only. Session/authentication/input logic stays in
    the existing owner-thread controller. One pending async call per burst. }
  TGuiTransportPump = class
  private
    FTransport: TQueuedSessionTransport;
    FLock: TRTLCriticalSection;
    FPending, FClosing: Boolean;
    FPosted, FDelivered: QWord;
    FOnError: TGuiTransportPumpError;
    procedure Notify(Sender: TObject);
    procedure Run(Data: PtrInt);
  public
    constructor Create(Transport: TQueuedSessionTransport;
      OnError: TGuiTransportPumpError = nil);
    destructor Destroy; override;
    function PostedCalls: QWord;
    procedure LogStatistics(Logger: ILogger);
  end;
implementation
constructor TGuiTransportPump.Create(Transport: TQueuedSessionTransport;
  OnError: TGuiTransportPumpError);
begin
  inherited Create;
  InitCriticalSection(FLock);
  FTransport := Transport; FOnError := OnError;
  FTransport.SetQueueNotification(@Notify);
end;
destructor TGuiTransportPump.Destroy;
begin
  { Detach while the transport is alive: the producer lock joins Notify.
    Remove queued LCL calls only after no worker can schedule another one. }
  FTransport.SetQueueNotification(nil);
  EnterCriticalSection(FLock);
  try FClosing := True; finally LeaveCriticalSection(FLock); end;
  Application.RemoveAsyncCalls(Self);
  DoneCriticalSection(FLock);
  inherited Destroy;
end;
procedure TGuiTransportPump.Notify(Sender: TObject);
begin
  EnterCriticalSection(FLock);
  try
    if FClosing or FPending then Exit;
    FPending := True;
    try
      Application.QueueAsyncCall(@Run, 0);
      Inc(FPosted);
    except
      { The timer remains a fallback when the application is shutting down.
        No exception may escape into a native MsQuic callback. }
      FPending := False;
    end;
  finally LeaveCriticalSection(FLock); end;
end;
procedure TGuiTransportPump.Run(Data: PtrInt);
begin
  EnterCriticalSection(FLock);
  try
    FPending := False;
    if FClosing then Exit;
    Inc(FDelivered);
  finally LeaveCriticalSection(FLock); end;
  try
    FTransport.Pump;
  except
    on E: Exception do
      if Assigned(FOnError) then FOnError(E.Message) else raise;
  end;
end;
function TGuiTransportPump.PostedCalls: QWord;
begin
  EnterCriticalSection(FLock);
  try Result := FPosted; finally LeaveCriticalSection(FLock); end;
end;
procedure TGuiTransportPump.LogStatistics(Logger: ILogger);
var
  S: TTransportQueueStatistics;
  Posted, Delivered, Cumulative, Threshold: QWord;
  P95, I: Integer;
  Mean: Double;
  ReceiveTiming,DispatchTiming,CompletionTiming:TEventTimingWindow;
  Control:TControlTransportStatistics;
  Tick,BusyMs,CompletionAgoMs:QWord;
begin
  S := FTransport.TakeQueueStatistics;
  ReceiveTiming:=FTransport.TakeControlReceiveTiming;
  CompletionTiming:=FTransport.TakeControlCompletionTiming;
  DispatchTiming:=FTransport.TakeControlDispatchTiming;
  Control:=FTransport.ControlSendStatistics;
  Tick:=GetTickCount64;BusyMs:=0;CompletionAgoMs:=0;
  if (Control.BusySinceTick<>0) and (Tick>=Control.BusySinceTick) then BusyMs:=Tick-Control.BusySinceTick;
  if (Control.LastCompletionTick<>0) and (Tick>=Control.LastCompletionTick) then CompletionAgoMs:=Tick-Control.LastCompletionTick;

  EnterCriticalSection(FLock);
  try
    Posted := FPosted; Delivered := FDelivered;
    FPosted := 0; FDelivered := 0;
  finally LeaveCriticalSection(FLock); end;
  if not Assigned(Logger) then Exit;
  try
    if CompletionTiming.Events<>0 then Logger.Log(llInfo,EventTimingText('Control QUIC send completion',CompletionTiming));
    if ReceiveTiming.Events<>0 then Logger.Log(llInfo,EventTimingText('Control QUIC receive',ReceiveTiming));
    if DispatchTiming.Events<>0 then Logger.Log(llInfo,EventTimingText('Control GUI dispatch',DispatchTiming));
    if (S.Dispatched<>0) or (Control.PendingSends<>0) then Logger.Log(llInfo,Format(
      'Control send cumulative: submitted/completed=%d/%d bytes pending=%d bytes/%d sends peak-bytes=%d max-send-age-ms=%d busy-ms=%d last-completion-ago-ms=%d canceled/failed=%d/%d priority=%s',
      [Control.SubmittedBytes,Control.CompletedBytes,Control.PendingBytes,Control.PendingSends,
       Control.MaximumPendingBytes,Control.MaximumSendAgeMilliseconds,BusyMs,CompletionAgoMs,
       Control.CanceledSends,Control.FailedSends,BoolToStr(Control.PriorityApplied,True)]));
  except { Diagnostic failures must not interrupt owner-thread dispatch. } end;
  if S.Dispatched=0 then Exit;
  Cumulative := 0; Threshold := (S.Dispatched * 95 + 99) div 100; P95 := 63;
  for I := 0 to High(S.WaitHistogram) do
  begin
    Inc(Cumulative, S.WaitHistogram[I]);
    if Cumulative >= Threshold then begin P95 := I; Break; end;
  end;
  Mean := S.WaitTotalMs / S.Dispatched;
  try Logger.Log(llInfo, Format(
    'Transport queue: mode=%s enqueued=%d dispatched=%d batches=%d max-batch=%d wait-mean-ms=%.3f wait-p95-bucket-ms=%d wait-max-ms=%d wake-posted=%d wake-delivered=%d',
    ['notify', S.Enqueued, S.Dispatched, S.Batches, S.MaxBatch, Mean, P95,
     S.WaitMaxMs, Posted, Delivered]));
  except { Diagnostics must not interrupt the session timer. } end;
end;
end.
