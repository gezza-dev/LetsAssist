unit LetsAssistAsyncVideoDecoder;

{$mode objfpc}{$H+}
{$interfaces com}

interface

uses
  Classes,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  TAsyncVideoDecoderStatistics = record
    BytesReceived: QWord; { Encoded video payload, including locally dropped packets. }
    CommandsQueued: QWord;
    PacketsDecoded: QWord;
    PacketsDroppedOnOverflow: QWord;
    PacketsSkippedAwaitingKeyFrame: QWord;
    KeyFrameRequests: QWord;
    BackendRecoveryRequests: QWord;
    PacketsDroppedOnBackendRecovery: QWord;
    MaximumQueuedCommands: Cardinal;
    MaximumQueuedBytes: QWord;
    LastQueueAgeMilliseconds: QWord;
    MaximumQueueAgeMilliseconds: QWord;
    LastDecodeCallMilliseconds: QWord;
    MaximumDecodeCallMilliseconds: QWord;
    SmoothedDecodeCallMilliseconds: QWord;
    AdmissibleQueuedCommands: Cardinal;
    LastError: string;
    DecoderBackend: TVideoDecoderBackendInfo;
  end;

  TAsyncVideoDecoder = class;

  TAsyncVideoDecoderWorker = class(TThread)
  private
    FOwner: TAsyncVideoDecoder;
  protected
    procedure Execute; override;
  public
    constructor Create(AOwner: TAsyncVideoDecoder);
  end;

  TAsyncVideoDecoderCommandKind = (
    avdcConfigure,
    avdcPacket,
    avdcDrain
  );

  TAsyncVideoDecoderCommand = record
    Kind: TAsyncVideoDecoderCommandKind;
    Configuration: TVideoEncoderConfiguration;
    Packet: TEncodedVideoPacket;
    EnqueuedTick: QWord;
  end;
  PAsyncVideoDecoderCommand = ^TAsyncVideoDecoderCommand;

  { Keeps the MsQuic receive callback short. MsQuic delivers stream data on a
    per-connection worker thread and releases the peer's flow-control window
    only once the callback returns; decoding H.264 inline therefore delays
    acknowledgements for the whole connection and makes the sender read its
    own decode latency as network congestion. This decorator copies the work
    onto a dedicated thread so the callback returns immediately.

    Ordering is preserved with a single FIFO worker because an H.264 stream
    cannot be decoded out of order. When the decoder cannot keep up the queue
    is emptied instead of growing without bound; the reference chain is then
    known to be broken, so every following frame is skipped until a key frame
    arrives and the owner is asked to request one. }
  TAsyncVideoDecoder = class(TInterfacedObject, IVideoDecoder)
  private
    FAwaitingKeyFrame: Boolean;
    FDiscardGeneration: QWord;
    FCommands: TFPList;
    FConfigured: Boolean;
    FDecoder: IVideoDecoder;
    FFrameSink: IDecodedVideoFrameSink;
    FIdleEvent: PRTLEvent;
    FLock: TRTLCriticalSection;
    FMaximumQueuedBytes: QWord;
    FMaximumQueuedCommands: Cardinal;
    FLostPacketsSinceLastReport: QWord;
    FPendingQueueAgeHighWaterMilliseconds: QWord;
    FQueuedBytes: QWord;
    FSmoothedDecodeCallMilliseconds: QWord;
    FStatistics: TAsyncVideoDecoderStatistics;
    FStopRequested: Boolean;
    FWakeEvent: PRTLEvent;
    FWorker: TAsyncVideoDecoderWorker;
    FWorkerBusy: Boolean;
    procedure CheckWorkerError;
    procedure ClearQueue;
    { Caller must hold FLock. }
    procedure DiscardBacklog(AForBackendRecovery: Boolean = False);
    { Caller must hold FLock. }
    procedure DiscardBacklogAndAwaitKeyFrame(AForBackendRecovery: Boolean = False);
    function DequeueCommand(out ACommand: TAsyncVideoDecoderCommand): Boolean;
    procedure EnqueueCommand(const ACommand: TAsyncVideoDecoderCommand;
      ACommandBytes: QWord);
    procedure ExecuteCommand(var ACommand: TAsyncVideoDecoderCommand);
    { Caller must hold FLock. }
    function AdmissibleQueuedCommands: Cardinal;
    { Caller must hold FLock. }
    procedure RecordQueueAge(AAgeMilliseconds: QWord);
    procedure StartWorker;
    procedure StopWorker;
    procedure WaitUntilIdle;
    procedure WorkerExecute;
    procedure PublishDecoderBackend;
  public
    { The ceiling on queued packets, and the byte budget beside it. The first
      bounds how far the picture may fall behind, the second bounds memory,
      and neither is the working limit - that is the time budget in
      AdmissibleQueuedCommands. Twenty-four is about a second of frames and
      about 2.7 MB of the four allowed at the resolutions this carries; it
      was four, which made the time budget unreachable and cost a broken
      reference chain on every arrival burst. }
    constructor Create(const ADecoder: IVideoDecoder;
      AMaximumQueuedCommands: Cardinal = 24;
      AMaximumQueuedBytes: QWord = 4 * 1024 * 1024);
    destructor Destroy; override;
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
    { True while the reference chain is known to be broken. The owner polls
      this from its telemetry timer and asks the peer for a key frame; the
      flag clears on its own as soon as a key frame is decoded. }
    function AwaitingKeyFrame: Boolean;
    { Age of the oldest packet still waiting to be decoded. This is the part
      of the receiver's backlog that the sender cannot see any other way once
      the decode no longer holds the QUIC receive callback, so it is reported
      back through the receiver feedback and throttles capture pacing. }
    function PendingQueueAgeMilliseconds: QWord;
    { Highest backlog observed since the previous call, then reset. An
      instantaneous sample almost always misses the burst that matters: the
      queue fills and drains inside a couple of hundred milliseconds, while
      the receiver reports to the sender far less often. }
    function ConsumeQueueAgeHighWaterMilliseconds: QWord;
    { Packets discarded and skipped since the previous call, then reset. The
      queue is capped, so its age saturates and cannot express how far the
      sender is outrunning this machine; the discard count can. }
    function ConsumeLostPacketCount: QWord;
    function Statistics: TAsyncVideoDecoderStatistics;
  end;

implementation

const
  { How much decode work the queue may hold. Sized in time rather than in
    packets: what matters is how long a burst can be absorbed before the
    reference chain has to be broken, and that depends on the decode cost of
    the current resolution. }
  DECODE_QUEUE_BUDGET_MS = 250;
  DECODE_QUEUE_MINIMUM_COMMANDS = 3;

constructor TAsyncVideoDecoderWorker.Create(AOwner: TAsyncVideoDecoder);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FOwner := AOwner;
end;

procedure TAsyncVideoDecoderWorker.Execute;
begin
  FOwner.WorkerExecute;
end;

constructor TAsyncVideoDecoder.Create(const ADecoder: IVideoDecoder;
  AMaximumQueuedCommands: Cardinal; AMaximumQueuedBytes: QWord);
begin
  inherited Create;
  if not Assigned(ADecoder) then
    raise EArgumentNilException.Create('Inner video decoder is required');
  if AMaximumQueuedCommands = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Asynchronous decode queue depth must be non-zero');
  if AMaximumQueuedBytes = 0 then
    raise EArgumentOutOfRangeException.Create(
      'Asynchronous decode queue byte budget must be non-zero');
  InitCriticalSection(FLock);
  FDecoder := ADecoder;
  FMaximumQueuedCommands := AMaximumQueuedCommands;
  FMaximumQueuedBytes := AMaximumQueuedBytes;
  FCommands := TFPList.Create;
  FWakeEvent := RTLEventCreate;
  FIdleEvent := RTLEventCreate;
  RTLEventSetEvent(FIdleEvent);
end;

destructor TAsyncVideoDecoder.Destroy;
begin
  try
    StopWorker;
  except
    { Teardown must not raise; the worker error is already recorded. }
  end;
  ClearQueue;
  FCommands.Free;
  RTLEventDestroy(FWakeEvent);
  RTLEventDestroy(FIdleEvent);
  FFrameSink := nil;
  FDecoder := nil;
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TAsyncVideoDecoder.DecoderName: string;
begin
  Result := FDecoder.DecoderName;
end;

procedure TAsyncVideoDecoder.CheckWorkerError;
var
  ErrorText: string;
begin
  EnterCriticalSection(FLock);
  try
    ErrorText := FStatistics.LastError;
  finally
    LeaveCriticalSection(FLock);
  end;
  if ErrorText <> '' then
    raise EVideoDecoder.Create(ErrorText);
end;

procedure TAsyncVideoDecoder.ClearQueue;
var
  Command: PAsyncVideoDecoderCommand;
  Index: Integer;
begin
  EnterCriticalSection(FLock);
  try
    for Index := 0 to FCommands.Count - 1 do
    begin
      Command := PAsyncVideoDecoderCommand(FCommands[Index]);
      ClearEncodedVideoPacket(Command^.Packet);
      Dispose(Command);
    end;
    FCommands.Clear;
    FQueuedBytes := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ How many packets may wait, from how long they will take to decode.

  The ceiling is what decides whenever the decoder is fast, and that is worth
  saying plainly because it was four and it made this whole calculation
  ornamental. A hardware decoder reports nought or one millisecond a frame, so
  the budget divides up to more packets than anyone would queue and the
  ceiling answers instead: the queue absorbed about twelve milliseconds of
  arrival burst rather than the two hundred and fifty it is sized for, and a
  burst of five packets broke the reference chain. The 0.3.178 session did
  that four times in forty seconds, and each recovery cost an IDR at
  2304x1440 on a link the sender was already halving.

  A cost of zero is now treated as one millisecond instead of short-circuiting
  to the ceiling. That changes no answer - 250 divided by 1 exceeds any
  sensible ceiling and clamps to it anyway - and is written this way because
  the special case invited the reading that it was the fault. It was not: the
  fault was the ceiling, on both paths alike.

  Caller must hold FLock. }
function TAsyncVideoDecoder.AdmissibleQueuedCommands: Cardinal;
var
  Cost: Cardinal;
begin
  Cost := FSmoothedDecodeCallMilliseconds;
  if Cost = 0 then
    Cost := 1;
  Result := DECODE_QUEUE_BUDGET_MS div Cost;
  if Result < DECODE_QUEUE_MINIMUM_COMMANDS then
    Result := DECODE_QUEUE_MINIMUM_COMMANDS;
  if Result > FMaximumQueuedCommands then
    Result := FMaximumQueuedCommands;
end;

{ Caller must hold FLock. }
procedure TAsyncVideoDecoder.RecordQueueAge(AAgeMilliseconds: QWord);
begin
  FStatistics.LastQueueAgeMilliseconds := AAgeMilliseconds;
  if AAgeMilliseconds > FStatistics.MaximumQueueAgeMilliseconds then
    FStatistics.MaximumQueueAgeMilliseconds := AAgeMilliseconds;
  if AAgeMilliseconds > FPendingQueueAgeHighWaterMilliseconds then
    FPendingQueueAgeHighWaterMilliseconds := AAgeMilliseconds;
end;

{ Caller must hold FLock. }
{ Throws the queued packets away and counts them as lost. Says nothing about
  what should happen next, which is the caller's business: a backlog dropped
  to make room for a key frame needs no recovery, and one dropped for any
  other reason needs exactly that.

  Caller must hold FLock. }
procedure TAsyncVideoDecoder.DiscardBacklog(AForBackendRecovery: Boolean);
var
  Command: PAsyncVideoDecoderCommand;
  Index: Integer;
begin
  Inc(FDiscardGeneration);
  for Index := FCommands.Count - 1 downto 0 do
  begin
    Command := PAsyncVideoDecoderCommand(FCommands[Index]);
    if Command^.Kind <> avdcPacket then
      Continue;
    if FQueuedBytes >= QWord(Length(Command^.Packet.Data)) then
      Dec(FQueuedBytes, Length(Command^.Packet.Data))
    else
      FQueuedBytes := 0;
    if AForBackendRecovery then Inc(FStatistics.PacketsDroppedOnBackendRecovery)
    else Inc(FStatistics.PacketsDroppedOnOverflow);
    Inc(FLostPacketsSinceLastReport);
    ClearEncodedVideoPacket(Command^.Packet);
    Dispose(Command);
    FCommands.Delete(Index);
  end;
end;

{ Caller must hold FLock. }
procedure TAsyncVideoDecoder.DiscardBacklogAndAwaitKeyFrame(AForBackendRecovery: Boolean);
begin
  DiscardBacklog(AForBackendRecovery);
  if not FAwaitingKeyFrame then
  begin
    FAwaitingKeyFrame := True;
    Inc(FStatistics.KeyFrameRequests);
    if AForBackendRecovery then Inc(FStatistics.BackendRecoveryRequests);
  end;
end;

procedure TAsyncVideoDecoder.EnqueueCommand(
  const ACommand: TAsyncVideoDecoderCommand; ACommandBytes: QWord);
var
  Command: PAsyncVideoDecoderCommand;
begin
  New(Command);
  Command^ := ACommand;
  EnterCriticalSection(FLock);
  try
    FCommands.Add(Command);
    Inc(FQueuedBytes, ACommandBytes);
    Inc(FStatistics.CommandsQueued);
    if Cardinal(FCommands.Count) > FStatistics.MaximumQueuedCommands then
      FStatistics.MaximumQueuedCommands := FCommands.Count;
    if FQueuedBytes > FStatistics.MaximumQueuedBytes then
      FStatistics.MaximumQueuedBytes := FQueuedBytes;
    RTLEventResetEvent(FIdleEvent);
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FWakeEvent);
end;

function TAsyncVideoDecoder.DequeueCommand(
  out ACommand: TAsyncVideoDecoderCommand): Boolean;
var
  Command: PAsyncVideoDecoderCommand;
  NowTick: QWord;
begin
  ACommand := Default(TAsyncVideoDecoderCommand);
  Result := False;
  EnterCriticalSection(FLock);
  try
    if FCommands.Count = 0 then
    begin
      FWorkerBusy := False;
      RTLEventSetEvent(FIdleEvent);
      Exit;
    end;
    Command := PAsyncVideoDecoderCommand(FCommands[0]);
    FCommands.Delete(0);
    ACommand := Command^;
    Dispose(Command);
    if ACommand.Kind = avdcPacket then
    begin
      if FQueuedBytes >= QWord(Length(ACommand.Packet.Data)) then
        Dec(FQueuedBytes, Length(ACommand.Packet.Data))
      else
        FQueuedBytes := 0;
    end;
    NowTick := GetTickCount64;
    if NowTick >= ACommand.EnqueuedTick then
      RecordQueueAge(NowTick - ACommand.EnqueuedTick)
    else
      RecordQueueAge(0);
    FWorkerBusy := True;
    Result := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAsyncVideoDecoder.ExecuteCommand(
  var ACommand: TAsyncVideoDecoderCommand);
var
  DiscardGeneration, ElapsedMilliseconds: QWord;
  FrameSink: IDecodedVideoFrameSink;
  Skip: Boolean;
  StartTick: QWord;
begin
  EnterCriticalSection(FLock);
  try
    FrameSink := FFrameSink;
    DiscardGeneration := FDiscardGeneration;
    Skip := (ACommand.Kind = avdcPacket) and FAwaitingKeyFrame and
      not (vpfKeyFrame in ACommand.Packet.Flags) and
      not (vpfCodecConfiguration in ACommand.Packet.Flags);
    { Deliberately not cleared here. Recovery is declared once the key frame
      has actually been decoded, below: clearing it the moment the packet
      reaches the worker declares recovery while the frame is still undecoded,
      so the next overflow — which at 21 FPS arrives within a couple of
      hundred milliseconds — counts as a fresh episode and asks for another
      key frame. That is the loop the 0.3.88 session recorded: 15 requests in
      9.4 seconds, each one an IDR at 2304x1440, the most expensive frame to
      decode, delivered to a decoder already drowning. Holding the flag until
      the frame is decoded damps the loop without suppressing any request, so
      no blackout can result from it. }
    if Skip then
    begin
      Inc(FStatistics.PacketsSkippedAwaitingKeyFrame);
      Inc(FLostPacketsSinceLastReport);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  if Skip then
    Exit;
  StartTick := GetTickCount64;
  case ACommand.Kind of
    avdcConfigure:
      FDecoder.Configure(ACommand.Configuration);
    avdcPacket:
      if Assigned(FrameSink) then
        FDecoder.DecodePacket(ACommand.Packet, FrameSink);
    avdcDrain:
      if Assigned(FrameSink) then
        FDecoder.Drain(FrameSink);
  end;
  PublishDecoderBackend;
  ElapsedMilliseconds := GetTickCount64;
  if ElapsedMilliseconds >= StartTick then
    Dec(ElapsedMilliseconds, StartTick)
  else
    ElapsedMilliseconds := 0;
  EnterCriticalSection(FLock);
  try
    if ACommand.Kind = avdcPacket then
    begin
      { A picture already decoding when the queue was discarded predates the
        reference gap. Only a key frame with no newer discard restores it. }
      if (vpfKeyFrame in ACommand.Packet.Flags) and
        (DiscardGeneration = FDiscardGeneration) then
        FAwaitingKeyFrame := False;
      Inc(FStatistics.PacketsDecoded);
      if FSmoothedDecodeCallMilliseconds = 0 then
        FSmoothedDecodeCallMilliseconds := ElapsedMilliseconds
      else
        FSmoothedDecodeCallMilliseconds :=
          (FSmoothedDecodeCallMilliseconds * 3 + ElapsedMilliseconds) div 4;
      FStatistics.SmoothedDecodeCallMilliseconds :=
        FSmoothedDecodeCallMilliseconds;
      FStatistics.AdmissibleQueuedCommands := AdmissibleQueuedCommands;
    end;
    FStatistics.LastDecodeCallMilliseconds := ElapsedMilliseconds;
    if ElapsedMilliseconds > FStatistics.MaximumDecodeCallMilliseconds then
      FStatistics.MaximumDecodeCallMilliseconds := ElapsedMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAsyncVideoDecoder.PublishDecoderBackend;
var State: IVideoDecoderBackendState; Info: TVideoDecoderBackendInfo;
begin
  Info:=Default(TVideoDecoderBackendInfo);
  if Supports(FDecoder,IVideoDecoderBackendState,State) then
    Info:=State.DecoderBackendInfo;
  EnterCriticalSection(FLock);
  try FStatistics.DecoderBackend:=Info;
  finally LeaveCriticalSection(FLock);end;
end;

procedure TAsyncVideoDecoder.WorkerExecute;
var
  Command: TAsyncVideoDecoderCommand;
  Stop: Boolean;
begin
  repeat
    EnterCriticalSection(FLock);
    try
      Stop := FStopRequested;
    finally
      LeaveCriticalSection(FLock);
    end;
    if Stop then
      Break;
    if DequeueCommand(Command) then
    begin
      try
        try
          ExecuteCommand(Command);
        except
          on E: EVideoDecoderRecoveryNeeded do
          begin
            PublishDecoderBackend;
            EnterCriticalSection(FLock);
            try
              DiscardBacklogAndAwaitKeyFrame(True);
              Inc(FStatistics.PacketsDroppedOnBackendRecovery);
              Inc(FLostPacketsSinceLastReport);
            finally
              LeaveCriticalSection(FLock);
            end;
          end;
          on E: Exception do
          begin
            EnterCriticalSection(FLock);
            try
              if FStatistics.LastError = '' then
                FStatistics.LastError := E.ClassName + ': ' + E.Message;
            finally
              LeaveCriticalSection(FLock);
            end;
          end;
        end;
      finally
        ClearEncodedVideoPacket(Command.Packet);
      end;
    end
    else
      RTLEventWaitFor(FWakeEvent, 50);
  until False;
  EnterCriticalSection(FLock);
  try
    FWorkerBusy := False;
    RTLEventSetEvent(FIdleEvent);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TAsyncVideoDecoder.StartWorker;
begin
  if Assigned(FWorker) then
    Exit;
  EnterCriticalSection(FLock);
  try
    FStopRequested := False;
    FWorkerBusy := False;
  finally
    LeaveCriticalSection(FLock);
  end;
  FWorker := TAsyncVideoDecoderWorker.Create(Self);
  FWorker.Start;
end;

procedure TAsyncVideoDecoder.StopWorker;
var
  Worker: TAsyncVideoDecoderWorker;
begin
  Worker := FWorker;
  if not Assigned(Worker) then
    Exit;
  EnterCriticalSection(FLock);
  try
    FStopRequested := True;
  finally
    LeaveCriticalSection(FLock);
  end;
  RTLEventSetEvent(FWakeEvent);
  Worker.WaitFor;
  Worker.Free;
  FWorker := nil;
end;

procedure TAsyncVideoDecoder.WaitUntilIdle;
var
  Empty: Boolean;
begin
  if not Assigned(FWorker) then
    Exit;
  repeat
    EnterCriticalSection(FLock);
    try
      Empty := (FCommands.Count = 0) and not FWorkerBusy;
    finally
      LeaveCriticalSection(FLock);
    end;
    if Empty then
      Break;
    RTLEventSetEvent(FWakeEvent);
    RTLEventWaitFor(FIdleEvent, 50);
  until False;
end;

procedure TAsyncVideoDecoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
var
  Command: TAsyncVideoDecoderCommand;
begin
  CheckWorkerError;
  StartWorker;
  Command := Default(TAsyncVideoDecoderCommand);
  Command.Kind := avdcConfigure;
  Command.Configuration := AConfiguration;
  Command.EnqueuedTick := GetTickCount64;
  EnterCriticalSection(FLock);
  try
    FConfigured := True;
    { A reconfiguration restarts the stream with a fresh sequence header, so
      a pending key-frame wait no longer applies. }
    FAwaitingKeyFrame := False;
  finally
    LeaveCriticalSection(FLock);
  end;
  EnqueueCommand(Command, 0);
end;

procedure TAsyncVideoDecoder.DecodePacket(const APacket: TEncodedVideoPacket;
  const AFrameSink: IDecodedVideoFrameSink);
var
  Command: TAsyncVideoDecoderCommand;
  Overflow: Boolean;
begin
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  CheckWorkerError;
  StartWorker;
  EnterCriticalSection(FLock);
  try
    FFrameSink := AFrameSink;
    Inc(FStatistics.BytesReceived, Length(APacket.Data));
    Overflow := (Cardinal(FCommands.Count) >= AdmissibleQueuedCommands) or
      (FQueuedBytes + QWord(Length(APacket.Data)) > FMaximumQueuedBytes);
    if Overflow then
    begin
      { A key frame is never refused, and never asks for another one.

        It used to meet the same test as any other packet, so one arriving
        into a full queue discarded the backlog and requested a key frame -
        while holding the key frame that answers the request. Nothing broke,
        because the frame in hand cleared the flag on the next line; what it
        cost was a request to the other machine, which answers by encoding
        another IDR at full resolution and sending it into the link that is
        already the reason the queue filled.

        The backlog still goes, and the packets in it are still counted as
        lost, because they are. What does not follow is the request: the
        frame about to be decoded depends on none of them, so there is
        nothing left to recover. }
      if vpfKeyFrame in APacket.Flags then
        DiscardBacklog
      else
        DiscardBacklogAndAwaitKeyFrame;
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
  Command := Default(TAsyncVideoDecoderCommand);
  Command.Kind := avdcPacket;
  Command.Packet.Codec := APacket.Codec;
  Command.Packet.Flags := APacket.Flags;
  Command.Packet.TimestampMilliseconds := APacket.TimestampMilliseconds;
  Command.Packet.DurationMilliseconds := APacket.DurationMilliseconds;
  Command.Packet.Data := Copy(APacket.Data);
  Command.EnqueuedTick := GetTickCount64;
  EnqueueCommand(Command, Length(Command.Packet.Data));
end;

procedure TAsyncVideoDecoder.Drain(const AFrameSink: IDecodedVideoFrameSink);
var
  Command: TAsyncVideoDecoderCommand;
begin
  if not Assigned(AFrameSink) then
    raise EArgumentNilException.Create('Decoded frame sink is required');
  StartWorker;
  EnterCriticalSection(FLock);
  try
    FFrameSink := AFrameSink;
  finally
    LeaveCriticalSection(FLock);
  end;
  Command := Default(TAsyncVideoDecoderCommand);
  Command.Kind := avdcDrain;
  Command.EnqueuedTick := GetTickCount64;
  EnqueueCommand(Command, 0);
  WaitUntilIdle;
  CheckWorkerError;
end;

procedure TAsyncVideoDecoder.Reset;
begin
  StopWorker;
  ClearQueue;
  EnterCriticalSection(FLock);
  try
    FConfigured := False;
    FAwaitingKeyFrame := False;
    FFrameSink := nil;
    FLostPacketsSinceLastReport := 0;
    FPendingQueueAgeHighWaterMilliseconds := 0;
    FSmoothedDecodeCallMilliseconds := 0;
    FStatistics.LastError := '';
    FStatistics.DecoderBackend:=Default(TVideoDecoderBackendInfo);
  finally
    LeaveCriticalSection(FLock);
  end;
  FDecoder.Reset;
end;

function TAsyncVideoDecoder.IsConfigured: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FConfigured;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAsyncVideoDecoder.AwaitingKeyFrame: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FAwaitingKeyFrame;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAsyncVideoDecoder.PendingQueueAgeMilliseconds: QWord;
var
  Command: PAsyncVideoDecoderCommand;
  NowTick: QWord;
begin
  Result := 0;
  NowTick := GetTickCount64;
  EnterCriticalSection(FLock);
  try
    if FCommands.Count = 0 then
      Exit;
    Command := PAsyncVideoDecoderCommand(FCommands[0]);
    if NowTick > Command^.EnqueuedTick then
      Result := NowTick - Command^.EnqueuedTick;
    if Result > FPendingQueueAgeHighWaterMilliseconds then
      FPendingQueueAgeHighWaterMilliseconds := Result;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAsyncVideoDecoder.ConsumeQueueAgeHighWaterMilliseconds: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := FPendingQueueAgeHighWaterMilliseconds;
    FPendingQueueAgeHighWaterMilliseconds := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAsyncVideoDecoder.ConsumeLostPacketCount: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := FLostPacketsSinceLastReport;
    FLostPacketsSinceLastReport := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TAsyncVideoDecoder.Statistics: TAsyncVideoDecoderStatistics;
begin
  EnterCriticalSection(FLock);
  try
    Result := FStatistics;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
