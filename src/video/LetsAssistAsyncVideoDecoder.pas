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
    CommandsQueued: QWord;
    PacketsDecoded: QWord;
    PacketsDroppedOnOverflow: QWord;
    PacketsSkippedAwaitingKeyFrame: QWord;
    KeyFrameRequests: QWord;
    MaximumQueuedCommands: Cardinal;
    MaximumQueuedBytes: QWord;
    LastQueueAgeMilliseconds: QWord;
    MaximumQueueAgeMilliseconds: QWord;
    LastDecodeCallMilliseconds: QWord;
    MaximumDecodeCallMilliseconds: QWord;
    SmoothedDecodeCallMilliseconds: QWord;
    AdmissibleQueuedCommands: Cardinal;
    LastError: string;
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
    procedure DiscardBacklogAndAwaitKeyFrame;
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
  public
    constructor Create(const ADecoder: IVideoDecoder;
      AMaximumQueuedCommands: Cardinal = 4;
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

{ Caller must hold FLock. }
function TAsyncVideoDecoder.AdmissibleQueuedCommands: Cardinal;
begin
  if FSmoothedDecodeCallMilliseconds = 0 then
    Exit(FMaximumQueuedCommands);
  Result := DECODE_QUEUE_BUDGET_MS div FSmoothedDecodeCallMilliseconds;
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
procedure TAsyncVideoDecoder.DiscardBacklogAndAwaitKeyFrame;
var
  Command: PAsyncVideoDecoderCommand;
  Index: Integer;
begin
  for Index := FCommands.Count - 1 downto 0 do
  begin
    Command := PAsyncVideoDecoderCommand(FCommands[Index]);
    if Command^.Kind <> avdcPacket then
      Continue;
    if FQueuedBytes >= QWord(Length(Command^.Packet.Data)) then
      Dec(FQueuedBytes, Length(Command^.Packet.Data))
    else
      FQueuedBytes := 0;
    Inc(FStatistics.PacketsDroppedOnOverflow);
    Inc(FLostPacketsSinceLastReport);
    ClearEncodedVideoPacket(Command^.Packet);
    Dispose(Command);
    FCommands.Delete(Index);
  end;
  if not FAwaitingKeyFrame then
  begin
    FAwaitingKeyFrame := True;
    Inc(FStatistics.KeyFrameRequests);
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
  ElapsedMilliseconds: QWord;
  FrameSink: IDecodedVideoFrameSink;
  Skip: Boolean;
  StartTick: QWord;
begin
  EnterCriticalSection(FLock);
  try
    FrameSink := FFrameSink;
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
  ElapsedMilliseconds := GetTickCount64;
  if ElapsedMilliseconds >= StartTick then
    Dec(ElapsedMilliseconds, StartTick)
  else
    ElapsedMilliseconds := 0;
  EnterCriticalSection(FLock);
  try
    if ACommand.Kind = avdcPacket then
    begin
      { Recovery is real only now: the key frame has been decoded, so the
        reference chain is whole again and a later overflow is a genuinely new
        episode rather than the tail of this one. }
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
    Overflow := (Cardinal(FCommands.Count) >= AdmissibleQueuedCommands) or
      (FQueuedBytes + QWord(Length(APacket.Data)) > FMaximumQueuedBytes);
    if Overflow then
      DiscardBacklogAndAwaitKeyFrame;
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
