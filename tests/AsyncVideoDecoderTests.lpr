program AsyncVideoDecoderTests;

{$mode objfpc}{$H+}
{$interfaces com}

uses
  {$ifdef unix}cthreads,{$endif}
  LetsAssistAsyncVideoDecoder,
  LetsAssistVideoDecoderIntf,
  LetsAssistVideoEncoderIntf,
  SysUtils;

type
  { Records the order in which packets reach the inner decoder and can be told
    to block, so the queue behaviour under a slow decoder is observable. }
  TRecordingDecoder = class(TInterfacedObject, IVideoDecoder, IVideoDecoderBackendState)
  private
    FConfigured: Boolean;
    FLock: TRTLCriticalSection;
  public
    BackendKind:TVideoDecoderBackendKind;
    BackendCodec:TVideoCodec;
    BlockMilliseconds: Cardinal;
    DecodeEntered, DecodeRelease: PRTLEvent;
    RecoveryTimestamp: QWord;
    ConfigureCount: Cardinal;
    DecodedTimestamps: array of QWord;
    DrainCount: Cardinal;
    ResetCount: Cardinal;
    constructor Create;
    destructor Destroy; override;
    function DecoderBackendInfo:TVideoDecoderBackendInfo;
    function DecoderName: string;
    procedure Configure(const AConfiguration: TVideoEncoderConfiguration);
    procedure DecodePacket(const APacket: TEncodedVideoPacket;
      const AFrameSink: IDecodedVideoFrameSink);
    procedure Drain(const AFrameSink: IDecodedVideoFrameSink);
    procedure Reset;
    function IsConfigured: Boolean;
    function DecodedCount: Integer;
    function DecodedTimestampAt(AIndex: Integer): QWord;
  end;

  TCountingFrameSink = class(TInterfacedObject, IDecodedVideoFrameSink)
  public
    Count: Cardinal;
    procedure ConsumeDecodedFrame(const AFrame: TDecodedVideoFrame);
  end;

constructor TRecordingDecoder.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
end;

destructor TRecordingDecoder.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TRecordingDecoder.DecoderBackendInfo:TVideoDecoderBackendInfo;
begin
  Result:=Default(TVideoDecoderBackendInfo);Result.Configured:=FConfigured;
  Result.Codec:=BackendCodec;Result.Kind:=BackendKind;
end;

function TRecordingDecoder.DecoderName: string;
begin
  Result := 'Recording test decoder';
end;

procedure TRecordingDecoder.Configure(
  const AConfiguration: TVideoEncoderConfiguration);
begin
  EnterCriticalSection(FLock);
  try
    BackendCodec:=AConfiguration.Codec;
    Inc(ConfigureCount);
    FConfigured := True;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRecordingDecoder.DecodePacket(const APacket: TEncodedVideoPacket;
  const AFrameSink: IDecodedVideoFrameSink);
var
  Delay: Cardinal;
begin
  EnterCriticalSection(FLock);
  try
    Delay := BlockMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
  if (RecoveryTimestamp<>0) and (APacket.TimestampMilliseconds=RecoveryTimestamp) then
    raise EVideoDecoderRecoveryNeeded.Create('Injected backend replacement');
  if Assigned(DecodeRelease) and (APacket.TimestampMilliseconds=80) then begin
    RTLEventSetEvent(DecodeEntered);RTLEventWaitFor(DecodeRelease);
  end;
  if Delay > 0 then
    Sleep(Delay);
  EnterCriticalSection(FLock);
  try
    SetLength(DecodedTimestamps, Length(DecodedTimestamps) + 1);
    DecodedTimestamps[High(DecodedTimestamps)] :=
      APacket.TimestampMilliseconds;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRecordingDecoder.Drain(const AFrameSink: IDecodedVideoFrameSink);
begin
  EnterCriticalSection(FLock);
  try
    Inc(DrainCount);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRecordingDecoder.Reset;
begin
  EnterCriticalSection(FLock);
  try
    Inc(ResetCount);
    FConfigured := False;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRecordingDecoder.IsConfigured: Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := FConfigured;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRecordingDecoder.DecodedCount: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Result := Length(DecodedTimestamps);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRecordingDecoder.DecodedTimestampAt(AIndex: Integer): QWord;
begin
  EnterCriticalSection(FLock);
  try
    Result := DecodedTimestamps[AIndex];
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TCountingFrameSink.ConsumeDecodedFrame(
  const AFrame: TDecodedVideoFrame);
begin
  Inc(Count);
end;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

function MakePacket(ATimestamp: QWord; AKeyFrame: Boolean;
  AByteCount: Integer = 64): TEncodedVideoPacket;
begin
  Result := Default(TEncodedVideoPacket);
  Result.Codec := vcH264;
  Result.TimestampMilliseconds := ATimestamp;
  Result.DurationMilliseconds := 40;
  if AKeyFrame then
    Include(Result.Flags, vpfKeyFrame);
  SetLength(Result.Data, AByteCount);
  FillChar(Result.Data[0], AByteCount, Byte(ATimestamp and $FF));
end;

function DefaultConfiguration: TVideoEncoderConfiguration;
begin
  Result := DefaultH264EncoderConfiguration(640, 480, 24, 2000000);
end;

procedure WaitForDecodedCount(const ADecoder: TRecordingDecoder;
  AExpected: Integer; const AMessage: string);
var
  Deadline: QWord;
begin
  Deadline := GetTickCount64 + 5000;
  while (ADecoder.DecodedCount < AExpected) and
    (GetTickCount64 < Deadline) do
    Sleep(5);
  Check(ADecoder.DecodedCount >= AExpected, AMessage);
end;

{ Recovery is declared after the key frame has been decoded, not before - the
  worker clears the flag once DecodePacket has returned, which is deliberate
  and commented as such in the decoder. So waiting for the inner decoder's
  count and then reading the flag samples the gap between the two, and loses
  it whenever the machine is busy. Wait for the flag itself. }
procedure WaitForKeyFrameRecovery(ADecoder: TAsyncVideoDecoder;
  const AMessage: string);
var
  Deadline: QWord;
begin
  Deadline := GetTickCount64 + 5000;
  while ADecoder.AwaitingKeyFrame and (GetTickCount64 < Deadline) do
    Sleep(5);
  Check(not ADecoder.AwaitingKeyFrame, AMessage);
end;

{ The receive callback must not carry the decode cost: MsQuic releases the
  peer's flow-control window only when the callback returns. }
procedure TestDecodeDoesNotBlockCaller;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Elapsed: QWord;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
  StartTick: QWord;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 300;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface);
  AsyncInterface := Async;
  Packet := MakePacket(100, True);
  try
    AsyncInterface.Configure(DefaultConfiguration);
    StartTick := GetTickCount64;
    AsyncInterface.DecodePacket(Packet, SinkInterface);
    Elapsed := GetTickCount64 - StartTick;
    Check(Elapsed < 150,
      'Asynchronous decode blocked the calling thread for ' +
      IntToStr(Elapsed) + ' ms');
    WaitForDecodedCount(Inner, 1,
      'Asynchronous decode never reached the inner decoder');
  finally
    ClearEncodedVideoPacket(Packet);
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ An H.264 stream cannot be decoded out of order. }
procedure TestPacketOrderIsPreserved;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Ordered: Boolean;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  { A deep queue keeps every packet admissible so ordering alone is tested. }
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 8 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    WaitForDecodedCount(Inner, 8, 'Not every queued packet was decoded');
    Ordered := True;
    for Index := 0 to 7 do
      if Inner.DecodedTimestampAt(Index) <> QWord((Index + 1) * 40) then
        Ordered := False;
    Check(Ordered, 'Asynchronous decode reordered the H.264 stream');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ On overflow the backlog is dropped rather than grown without bound. The
  reference chain is then broken, so following frames must be skipped until a
  key frame arrives and the owner is told to request one. }
{ A completed in-flight picture predates any packets dropped while it was
  decoding. It cannot restore their reference chain, even if it was an IDR. }
procedure TestOverflowDuringDecodeKeepsRecovery(AInFlightKeyFrame:Boolean);
var Inner:TRecordingDecoder;InnerRef,D:IVideoDecoder;Async:TAsyncVideoDecoder;
  Sink:IDecodedVideoFrameSink;Packet:TEncodedVideoPacket;Index:Integer;Deadline:QWord;
begin
  Inner:=TRecordingDecoder.Create;InnerRef:=Inner;
  Sink:=TCountingFrameSink.Create;Async:=TAsyncVideoDecoder.Create(InnerRef,2);D:=Async;
  try
    D.Configure(DefaultConfiguration);
    Packet:=MakePacket(40,True);D.DecodePacket(Packet,Sink);ClearEncodedVideoPacket(Packet);
    WaitForDecodedCount(Inner,1,'Initial key frame was not decoded');
    Inner.DecodeEntered:=RTLEventCreate;Inner.DecodeRelease:=RTLEventCreate;
    Packet:=MakePacket(80,AInFlightKeyFrame);D.DecodePacket(Packet,Sink);ClearEncodedVideoPacket(Packet);
    RTLEventWaitFor(Inner.DecodeEntered,5000);
    for Index:=1 to 10 do begin
      Packet:=MakePacket(100+Index*40,False);D.DecodePacket(Packet,Sink);ClearEncodedVideoPacket(Packet);
    end;
    Check(Async.Statistics.PacketsDroppedOnOverflow>0,'Fixture did not overflow');
    RTLEventSetEvent(Inner.DecodeRelease);
    WaitForDecodedCount(Inner,2,'In-flight packet never completed');
    Deadline:=GetTickCount64+5000;
    while (Async.Statistics.PacketsSkippedAwaitingKeyFrame=0) and
      (Async.Statistics.PacketsDecoded<3) and (GetTickCount64<Deadline) do Sleep(5);
    Check(Async.AwaitingKeyFrame,'In-flight decode cleared recovery after packets were dropped');
    Check(Inner.DecodedCount=2,'A delta after the reference gap reached the decoder');
    Packet:=MakePacket(2000,True);D.DecodePacket(Packet,Sink);ClearEncodedVideoPacket(Packet);
    WaitForDecodedCount(Inner,3,'Fresh IDR did not decode');
    WaitForKeyFrameRecovery(Async,'Fresh IDR did not restore recovery');
    Packet:=MakePacket(2040,False);D.DecodePacket(Packet,Sink);ClearEncodedVideoPacket(Packet);
    WaitForDecodedCount(Inner,4,'Delta after fresh IDR did not decode');
  finally
    if Assigned(Inner.DecodeRelease) then RTLEventSetEvent(Inner.DecodeRelease);
    D:=nil;
    if Assigned(Inner.DecodeEntered) then RTLEventDestroy(Inner.DecodeEntered);
    if Assigned(Inner.DecodeRelease) then RTLEventDestroy(Inner.DecodeRelease);
    InnerRef:=nil;
  end;
end;

procedure TestOverflowDropsBacklogAndAwaitsKeyFrame;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  DecodedAfterOverflow: Integer;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
  Statistics: TAsyncVideoDecoderStatistics;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 120;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 2);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 12 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    Statistics := Async.Statistics;
    Check(Statistics.PacketsDroppedOnOverflow > 0,
      'Decode queue grew instead of dropping its backlog');
    Check(Statistics.KeyFrameRequests > 0,
      'Decode overflow did not ask for a key frame');
    Check(Async.AwaitingKeyFrame,
      'Decoder did not hold off after breaking the reference chain');
    DecodedAfterOverflow := Inner.DecodedCount;
    { Delta frames must not be fed to a decoder whose chain is broken. }
    Packet := MakePacket(2000, False);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    Sleep(300);
    Check(Inner.DecodedCount = DecodedAfterOverflow,
      'A delta frame was decoded while awaiting a key frame');
    { A key frame restarts the chain. }
    Packet := MakePacket(3000, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    WaitForDecodedCount(Inner, DecodedAfterOverflow + 1,
      'A key frame did not resume decoding after an overflow');
    WaitForKeyFrameRecovery(Async,
      'Decoder kept skipping frames after a key frame arrived');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ A decoder that is drowning must not answer every overflow with a fresh key
  frame request. The 0.3.88 session recorded 15 requests in 9.4 seconds, each
  an IDR at 2304x1440 delivered to a decoder that was already 641 ms behind on
  a single call, because recovery was declared the moment the key frame
  reached the worker rather than when it had been decoded. }
procedure TestKeyFrameRequestWaitsForTheKeyFrameToDecode;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  RequestsWhileDecoding: QWord;
  RequestsAfterFirstOverflow: QWord;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 60;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 2);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 12 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    RequestsAfterFirstOverflow := Async.Statistics.KeyFrameRequests;
    Check(RequestsAfterFirstOverflow > 0,
      'Decode overflow did not ask for a key frame');
    { Let the queue drain, then make the next decode long enough that the
      key frame is demonstrably still inside DecodePacket further down. }
    Sleep(300);
    Inner.BlockMilliseconds := 500;
    Packet := MakePacket(5000, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    Sleep(150);
    { More traffic arrives and overflows again while that key frame is still
      being decoded. The chain is broken either way, so the backlog still goes
      and the decoder still holds off; what must not happen is a second
      request for a key frame that is already on its way through. }
    for Index := 1 to 12 do
    begin
      Packet := MakePacket(6000 + Index * 40, False);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    RequestsWhileDecoding := Async.Statistics.KeyFrameRequests;
    Check(RequestsWhileDecoding = RequestsAfterFirstOverflow,
      'A second key frame was requested while the first was still decoding');
    Check(Async.Statistics.PacketsDroppedOnOverflow > 0,
      'The second overflow did not discard its backlog');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ Reconfiguration must stay ordered with respect to the packets around it,
  which is the sequence exercised by a bitrate change on the sender. }
procedure TestReconfigurationIsOrderedAndResumes;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    Packet := MakePacket(40, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    WaitForDecodedCount(Inner, 1, 'The first packet was not decoded');
    { A bitrate change reaches the receiver as a new configuration followed by
      a fresh key frame. }
    AsyncInterface.Configure(
      DefaultH264EncoderConfiguration(640, 480, 24, 1000000));
    Packet := MakePacket(80, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    WaitForDecodedCount(Inner, 2,
      'Decoding did not resume after a bitrate reconfiguration');
    Check(Inner.ConfigureCount = 2,
      'The reconfiguration did not reach the inner decoder');
    Check(Inner.DecodedTimestampAt(0) < Inner.DecodedTimestampAt(1),
      'Reconfiguration reordered the stream');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ Teardown must stop the worker and reach the inner decoder. }
procedure TestResetStopsWorker;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    Packet := MakePacket(40, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    WaitForDecodedCount(Inner, 1, 'The packet was not decoded before reset');
    AsyncInterface.Reset;
    Check(Inner.ResetCount >= 1, 'Reset did not reach the inner decoder');
    Check(not AsyncInterface.IsConfigured,
      'Reset left the asynchronous decoder configured');
    { The decoder must be reusable after a reset. }
    AsyncInterface.Configure(DefaultConfiguration);
    Packet := MakePacket(80, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    WaitForDecodedCount(Inner, 2, 'The decoder did not restart after a reset');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ Drain is a teardown boundary and must not return before the queue is empty. }
procedure TestDrainFlushesQueue;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 20;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 5 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    AsyncInterface.Drain(SinkInterface);
    Check(Inner.DecodedCount = 5,
      'Drain returned with ' + IntToStr(Inner.DecodedCount) +
      ' of 5 packets decoded');
    Check(Inner.DrainCount = 1, 'Drain did not reach the inner decoder');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ The sender can only learn that it is outrunning this machine if the reported
  backlog survives between reports. An instantaneous sample almost always reads
  zero, because the queue fills and drains inside a couple of hundred ms. }
procedure TestQueueAgeHighWaterSurvivesBetweenSamples;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  HighWater: QWord;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 60;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 5 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    WaitForDecodedCount(Inner, 5, 'The queued packets were not decoded');
    { By now the queue has drained, so an instantaneous reading is zero while
      the burst that actually happened must still be reported. }
    Check(Async.PendingQueueAgeMilliseconds = 0,
      'The queue did not drain before the high-water check');
    HighWater := Async.ConsumeQueueAgeHighWaterMilliseconds;
    Check(HighWater > 0,
      'The backlog high-water mark was lost after the queue drained');
    Check(Async.ConsumeQueueAgeHighWaterMilliseconds < HighWater,
      'The high-water mark was not reset when consumed');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ Queue depth follows the measured decode cost, so a slow decoder does not sit
  on a long backlog and a fast one still absorbs bursts. }
procedure TestQueueDepthFollowsDecodeCost;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
  Statistics: TAsyncVideoDecoderStatistics;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 100;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 64);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 6 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
      Sleep(120);
    end;
    Statistics := Async.Statistics;
    Check(Statistics.SmoothedDecodeCallMilliseconds > 0,
      'The decode cost estimate was never established');
    { At roughly 100 ms per packet a 250 ms budget allows very few packets, but
      never fewer than the floor that keeps a burst decodable. }
    Check((Statistics.AdmissibleQueuedCommands >= 3) and
      (Statistics.AdmissibleQueuedCommands <= 4),
      'Admissible queue depth does not match the measured decode cost');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ The other half of the queue-depth rule, and the half that ships.

  TestQueueDepthFollowsDecodeCost above gives the decoder a hundred
  milliseconds a frame, so the time budget divides down to the floor and
  decides. That is the slow branch. On a machine with a hardware decoder the
  cost rounds to zero or one millisecond, the budget divides up to more
  packets than anybody would queue, and the ceiling decides instead - and the
  ceiling was four, which the 0.3.178 session met four times in forty
  seconds. No test looked at that branch, and every test in this file passed
  an explicit depth, so the number that shipped was never exercised.

  So this one builds the decoder the way the application does - no explicit
  depth, the default - because the default is what was wrong and an explicit
  one would hide it again. }
procedure TestTheShippedQueueDepthAbsorbsABurst;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
  Statistics: TAsyncVideoDecoderStatistics;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  { As fast as a decoder can be: the cost estimate settles at zero, which is
    the case the old shortcut answered with the ceiling without ever
    consulting the budget. }
  Inner.BlockMilliseconds := 0;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  { No depth argument. This is the constructor the application calls. }
  Async := TAsyncVideoDecoder.Create(InnerInterface);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    for Index := 1 to 8 do
    begin
      Packet := MakePacket(Index * 40, Index = 1);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
      Sleep(20);
    end;
    Statistics := Async.Statistics;
    Check(Statistics.SmoothedDecodeCallMilliseconds <= 1,
      'The decoder was not fast enough for this test to mean anything');
    { A floor rather than the exact number, because the number belongs to the
      link and the frame rate rather than to this file. Sixteen is the
      smallest depth that absorbs the bursts the 0.3.178 session recorded;
      four, which is what shipped, did not. }
    Check(Statistics.AdmissibleQueuedCommands >= 16,
      Format('A decoder costing %d ms a frame is allowed only %d queued ' +
        'packets, which is too few to absorb an arrival burst',
        [Statistics.SmoothedDecodeCallMilliseconds,
        Statistics.AdmissibleQueuedCommands]));
    { And nothing was thrown away, which is the point of the whole change:
      eight packets through the shipped queue is not an overflow. }
    Check(Statistics.PacketsDroppedOnOverflow = 0,
      'A queue with room to spare discarded its backlog');
    Check(Statistics.KeyFrameRequests = 0,
      'A queue with room to spare asked for a key frame');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

{ A key frame arriving into a full queue is admitted and asks for nothing.

  It used to meet the same test as any other packet: the backlog went, the
  reference chain was declared broken, and a key frame was requested - while
  the key frame that answers it was in hand. The flag cleared on the next
  line so nothing broke, and the cost was invisible here and expensive on the
  other machine, which encodes another full-resolution IDR and sends it into
  the link that is the reason the queue filled. }
procedure TestKeyFrameIsAdmittedIntoAFullQueue;
var
  Async: TAsyncVideoDecoder;
  AsyncInterface: IVideoDecoder;
  Index: Integer;
  Inner: TRecordingDecoder;
  InnerInterface: IVideoDecoder;
  Packet: TEncodedVideoPacket;
  Sink: TCountingFrameSink;
  SinkInterface: IDecodedVideoFrameSink;
  Statistics: TAsyncVideoDecoderStatistics;
begin
  Inner := TRecordingDecoder.Create;
  InnerInterface := Inner;
  Inner.BlockMilliseconds := 120;
  Sink := TCountingFrameSink.Create;
  SinkInterface := Sink;
  Async := TAsyncVideoDecoder.Create(InnerInterface, 2);
  AsyncInterface := Async;
  try
    AsyncInterface.Configure(DefaultConfiguration);
    { One key frame, given long enough to be taken off the queue and hold the
      worker. The chain is whole from here on, which is what makes the rest
      of this test mean anything: an overflow while already awaiting a key
      frame asks for nothing in either version, so it would prove nothing. }
    Packet := MakePacket(40, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    Sleep(40);
    Check(not Async.AwaitingKeyFrame,
      'The reference chain was broken before the test began');

    { Two delta frames fill the queue to its depth without overflowing it. }
    for Index := 1 to 2 do
    begin
      Packet := MakePacket(100 + Index * 40, False);
      try
        AsyncInterface.DecodePacket(Packet, SinkInterface);
      finally
        ClearEncodedVideoPacket(Packet);
      end;
    end;
    Statistics := Async.Statistics;
    Check(Statistics.KeyFrameRequests = 0,
      'Filling the queue without exceeding it asked for a key frame');

    { And now a key frame arrives with no room for it. The backlog goes -
      those two frames are lost and counted - but nothing is requested,
      because what would answer the request is the packet in hand. }
    Packet := MakePacket(2000, True);
    try
      AsyncInterface.DecodePacket(Packet, SinkInterface);
    finally
      ClearEncodedVideoPacket(Packet);
    end;
    Statistics := Async.Statistics;
    Check(Statistics.KeyFrameRequests = 0,
      Format('A key frame arriving into a full queue asked for another one ' +
        '(%d requests)', [Statistics.KeyFrameRequests]));
    Check(Statistics.PacketsDroppedOnOverflow = 2,
      Format('The displaced backlog was counted as %d lost packets rather ' +
        'than 2', [Statistics.PacketsDroppedOnOverflow]));
    Check(Statistics.BytesReceived = 4 * 64,
      'Received video bytes excluded packets discarded locally');
    Check(not Async.AwaitingKeyFrame,
      'A key frame that was in hand left the chain marked broken');

    { It was taken, not refused. }
    WaitForDecodedCount(Inner, 2,
      'The key frame admitted into the full queue was never decoded');
  finally
    AsyncInterface := nil;
    Async := nil;
    SinkInterface := nil;
    InnerInterface := nil;
  end;
end;

procedure TestBackendReplacementRequestsKeyFrame;
var Inner: TRecordingDecoder; InnerRef,D: IVideoDecoder; A: TAsyncVideoDecoder;
    Sink: IDecodedVideoFrameSink; P: TEncodedVideoPacket; Deadline: QWord;
begin
  Inner:=TRecordingDecoder.Create;InnerRef:=Inner;Inner.RecoveryTimestamp:=80;
  Sink:=TCountingFrameSink.Create;A:=TAsyncVideoDecoder.Create(InnerRef);D:=A;
  D.Configure(DefaultConfiguration);
  P:=MakePacket(40,True);D.DecodePacket(P,Sink);WaitForDecodedCount(Inner,1,'Initial decode');
  P:=MakePacket(80,False);D.DecodePacket(P,Sink);
  Deadline:=GetTickCount64+5000;
  while not A.AwaitingKeyFrame and (GetTickCount64<Deadline) do Sleep(5);
  Check(A.AwaitingKeyFrame,'Backend replacement did not request recovery');
  Check(A.Statistics.LastError='','Recoverable replacement poisoned worker');
  Check(A.Statistics.KeyFrameRequests=1,'Expected one keyframe request');
  Check(A.Statistics.BackendRecoveryRequests=1,'Recovery was mislabeled as queue overflow');
  Check(A.Statistics.PacketsDroppedOnOverflow=0,'Backend failure counted as overflow');
  P:=MakePacket(120,False);D.DecodePacket(P,Sink);
  P:=MakePacket(160,True);D.DecodePacket(P,Sink);
  WaitForDecodedCount(Inner,2,'Replacement did not resume on IDR');
  WaitForKeyFrameRecovery(A,'Replacement recovery remained pending');
  Check(Inner.DecodedTimestampAt(1)=160,'Delta was decoded into a broken chain');
  D.Drain(Sink);D.Reset;D:=nil;Sink:=nil;InnerRef:=nil;
end;
procedure TestBackendMonitorSnapshot;
var Inner:TRecordingDecoder;InnerRef,D:IVideoDecoder;A:TAsyncVideoDecoder;
  Sink:IDecodedVideoFrameSink;Configuration:TVideoEncoderConfiguration;
begin
  Inner:=TRecordingDecoder.Create;Inner.BackendKind:=vdbHardware;
  InnerRef:=Inner;A:=TAsyncVideoDecoder.Create(InnerRef);D:=A;
  Sink:=TCountingFrameSink.Create;
  try
    Check(DecoderMonitorName(A.Statistics.DecoderBackend)='--','No stale backend before configure');
    D.Configure(DefaultConfiguration);D.Drain(Sink);
    Check(DecoderMonitorName(A.Statistics.DecoderBackend)='H.264 hw','Hardware snapshot');
    Inner.BackendKind:=vdbSoftware;
    D.DecodePacket(MakePacket(40,True),Sink);D.Drain(Sink);
    Check(DecoderMonitorName(A.Statistics.DecoderBackend)='H.264 sw','Software backend snapshot');
    Configuration:=DefaultConfiguration;Configuration.Codec:=vcHevc;
    D.Configure(Configuration);D.Drain(Sink);
    Check(DecoderMonitorName(A.Statistics.DecoderBackend)='H.265 sw','Codec change snapshot');
    D.Reset;
    Check(DecoderMonitorName(A.Statistics.DecoderBackend)='--','Reset clears snapshot');
  finally D:=nil;Sink:=nil;InnerRef:=nil;end;
end;
begin
  try
    TestBackendMonitorSnapshot;
    TestBackendReplacementRequestsKeyFrame;
    TestDecodeDoesNotBlockCaller;
    TestPacketOrderIsPreserved;
    TestOverflowDuringDecodeKeepsRecovery(False);
    TestOverflowDuringDecodeKeepsRecovery(True);
    TestOverflowDropsBacklogAndAwaitsKeyFrame;
    TestKeyFrameRequestWaitsForTheKeyFrameToDecode;
    TestReconfigurationIsOrderedAndResumes;
    TestResetStopsWorker;
    TestDrainFlushesQueue;
    TestQueueAgeHighWaterSurvivesBetweenSamples;
    TestQueueDepthFollowsDecodeCost;
    TestTheShippedQueueDepthAbsorbsABurst;
    TestKeyFrameIsAdmittedIntoAFullQueue;
    WriteLn('LetsAssist asynchronous video decoder tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
