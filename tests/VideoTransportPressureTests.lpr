program VideoTransportPressureTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, LetsAssistTransportPressure, LetsAssistVideoEncodingPipeline,
  LetsAssistVideoStartupAdmission,
  LetsAssistCaptureWorker, LetsAssistCaptureIntf, LetsAssistTransportIntf,
  LetsAssistTransportQueueEstimate;
type
  TFixture = class(TInterfacedObject, ICaptureFrameSink)
    Transport: TVideoTransportSendStatistics;
    Forwarded: Cardinal;
    function ReadTransport: TVideoTransportSendStatistics;
    function ReadPending: QWord;
    procedure CaptureStarted;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure CaptureStopped;
    procedure CaptureFailed(const AMessage: string);
  end;
var Passed: Integer;
function TFixture.ReadTransport: TVideoTransportSendStatistics;
begin Result:=Transport; end;
function TFixture.ReadPending: QWord;
begin Result:=Transport.PendingBytes; end;
procedure TFixture.CaptureStarted; begin end;
procedure TFixture.ConsumeFrame(const AFrame: TCaptureFrame); begin Inc(Forwarded); end;
procedure TFixture.CaptureStopped; begin end;
procedure TFixture.CaptureFailed(const AMessage: string); begin end;
procedure Check(AValue: Boolean; const AMessage: string);
begin
  if not AValue then raise Exception.Create(AMessage);
  Inc(Passed);
end;
procedure Feed(var S: TTransportPressureState; ATick, APending, ACompleted: QWord);
begin ObserveTransportPressure(S,ATick,APending,ACompleted,8000000); end;
procedure CheckNetworkScenarios;
var S: TTransportPressureState; I: Integer;
begin
  S:=Default(TTransportPressureState);
  { 0.8 Mbit/s progress with a standing 200 kB queue. }
  for I:=0 to 10 do Feed(S,1000+I*100,200000,I*10000);
  Check(not TransportPressureConfirmed(S.Statistics,2000),'One bad window cut bitrate');
  for I:=11 to 20 do Feed(S,1000+I*100,200000,I*10000);
  Check(TransportPressureConfirmed(S.Statistics,3000),'Persistent slow pipe ignored');
  Check(S.Statistics.QueueResidenceMilliseconds=2000,'Window residence is wrong');
  Check(S.Statistics.CompletionBitsPerSecond=800000,'Completion rate is wrong');
  Check(not TransportPressureConfirmed(S.Statistics,4501),'Stale pressure reused');
  Check(not TransportPressureConfirmed(S.Statistics,2999),'Future sample reused');
  Feed(S,3100,0,210000);
  Check(not TransportPressureConfirmed(S.Statistics,3100),'Empty queue retained pressure');
  S:=Default(TTransportPressureState);
  { Plenty of progress: even continuous pending work does not imply shortage. }
  for I:=0 to 50 do Feed(S,1000+I*100,400000,I*150000);
  Check(not TransportPressureConfirmed(S.Statistics,6000),'Fast link cut bitrate');
  S:=Default(TTransportPressureState);
  { Low traffic and short queues: completion throughput is not link capacity. }
  for I:=0 to 50 do Feed(S,1000+I*100,1000,I*10000);
  Check(not TransportPressureConfirmed(S.Statistics,6000),'Source-limited flow cut bitrate');
  S:=Default(TTransportPressureState);
  for I:=0 to 60 do
  begin
    if I mod 10 < 2 then Feed(S,1000+I*100,400000,(I div 10)*400000)
    else Feed(S,1000+I*100,0,(I div 10+1)*400000);
    Check(not TransportPressureConfirmed(S.Statistics,1000+I*100),
      'Repeated short keyframe bursts cut bitrate');
  end;
  S:=Default(TTransportPressureState);
  for I:=0 to 19 do Feed(S,1000+I*100,400000,0);
  Check(not TransportPressureConfirmed(S.Statistics,2900),'No-progress guard fired early');
  Feed(S,3000,400000,0);
  Check(TransportPressureConfirmed(S.Statistics,3000),'Stalled transport ignored');
  Check(S.Statistics.Reason=tprNoProgress,'No-progress reason missing');
  Feed(S,3100,400000,10000);
  Check(not TransportPressureConfirmed(S.Statistics,3100),'Resumed progress kept stall reason');
  S:=Default(TTransportPressureState);
  for I:=0 to 50 do Feed(S,1000+I*100,0,0);
  Check(not TransportPressureConfirmed(S.Statistics,6000),'Idle flow looks stalled');
end;
procedure CheckObservationResets;
var S: TTransportPressureState;
  procedure MakeSlow;
  var I: Integer;
  begin
    S:=Default(TTransportPressureState);
    for I:=0 to 20 do Feed(S,1000+I*100,200000,I*10000);
  end;
begin
  MakeSlow;
  Feed(S,3000,200000,200000);
  Check(S.Statistics.BadWindows=2,'Repeated timestamp changed evidence');
  Feed(S,4501,200000,200000);
  Check(not TransportPressureConfirmed(S.Statistics,4501),'Long observation gap kept pressure');
  MakeSlow; Feed(S,2900,200000,200000);
  Check(not TransportPressureConfirmed(S.Statistics,2900),'Clock rollback kept pressure');
  MakeSlow; Feed(S,3100,200000,0);
  Check(not TransportPressureConfirmed(S.Statistics,3100),'Counter reset kept pressure');
end;
procedure CheckController;
const Drops: array[0..4] of QWord=(2,1,17,5,1);
var Old, Current: TVideoBitrateAdaptationController; I: Integer; R, OldR: Cardinal;
begin
  Old:=TVideoBitrateAdaptationController.Create(8000000);
  Current:=TVideoBitrateAdaptationController.Create(8000000);
  try
    { Selected drop counts from 192; counterfactual with clear network evidence,
      not a replay of unrecorded sub-second transport measurements. }
    for I:=0 to 4 do
    begin
      Old.ObserveAt(vclClear,Drops[I],False,5000+I*5000,OldR);
      Current.ObserveAt(vclClear,Drops[I],False,5000+I*5000,R,False);
    end;
    Check(OldR=2531250,'Selected legacy drop sequence changed');
    Check(R=8000000,'Unconfirmed drops still cause a cascade');
    Check(Current.ObserveAt(vclSevere,0,False,30000,R,False) and (R=6000000),
      'Confirmed pressure no longer protects the transport');
    for I:=1 to 5 do Current.ObserveAt(vclClear,0,True,30000+I*5000,R,False);
    Check(not Current.ObserveAt(vclClear,1,True,60000,R,False),
      'Drop on sixth healthy sample allowed recovery');
    Check(R=6000000,'Recovery advanced during drops');
    for I:=1 to 6 do Current.ObserveAt(vclClear,0,True,60000+I*5000,R,False);
    Check(R=6800000,'Clean recovery lost');
  finally Current.Free; Old.Free; end;
end;
procedure CheckSinkIntegration;
var Probe: TFixture; Output, FilterRef: ICaptureFrameSink;
  Filter: TDesktopChangeVideoFrameSink; I: Integer; Interval: Cardinal;
begin
  Probe:=TFixture.Create; Output:=Probe;
  Filter:=TDesktopChangeVideoFrameSink.Create(Output,0,24,10,1000,nil,
    64000,160000,300000,@Probe.ReadTransport);
  FilterRef:=Filter;
  Filter.SetTargetBitrateBitsPerSecond(8000000);
  Filter.CaptureStarted;
  for I:=0 to 20 do
  begin
    Probe.Transport.TimestampMilliseconds:=1000+I*100;
    Probe.Transport.PendingBytes:=200000;
    Probe.Transport.CompletedBytes:=I*10000;
    Interval:=Filter.RecommendedFrameIntervalMilliseconds;
  end;
  Check(TransportPressureConfirmed(Filter.Statistics.TransportPressure,3000),
    'Production capture pacing did not feed transport evidence');
  Check(InitialTransportBitrateTarget(Filter.Statistics.TransportPressure,3000,8000000)=1000000,
    'Production capture sampling did not export the convergence pair');
  Check(Interval>42,'Fast pacing protection disappeared');
  Filter.SetTargetBitrateBitsPerSecond(6000000);
  Check(not TransportPressureConfirmed(Filter.Statistics.TransportPressure,3000),
    'New bitrate inherited evidence from old queue budget');
  Check(InitialTransportBitrateTarget(Filter.Statistics.TransportPressure,3000,6000000)=0,
    'Target change inherited an initial convergence pair');
  for I:=21 to 41 do
  begin
    Probe.Transport.TimestampMilliseconds:=1000+I*100;
    Probe.Transport.CompletedBytes:=I*10000;
    Filter.RecommendedFrameIntervalMilliseconds;
  end;
  Check(TransportPressureConfirmed(Filter.Statistics.TransportPressure,5100),
    'Congestion cannot re-confirm after target reset');
  Filter.CaptureStarted;
  Check(not TransportPressureConfirmed(Filter.Statistics.TransportPressure,5100),
    'New capture session inherited transport evidence');
  FilterRef:=nil; Output:=nil;
end;
procedure CheckQueueEstimation;
var S: TTransportQueueEstimateState;
  procedure Measure;
  begin
    S := Default(TTransportQueueEstimateState);
    ObserveTransportQueueEstimate(S,1000,60000,0);
    ObserveTransportQueueEstimate(S,1300,60000,150000);
  end;
begin
  S := Default(TTransportQueueEstimateState);
  ObserveTransportQueueEstimate(S,1000,300000,0);
  ObserveTransportQueueEstimate(S,1500,300000,1);
  Check(S.Statistics.Kind=tqeWarming,'Tiny startup completion became a drain rate');
  Check(S.Statistics.DelayMilliseconds=0,'Tiny completion produced an enormous queue estimate');
  Check(Pos('unknown',TransportQueueEstimateText(S.Statistics))>0,
    'Unknown queue was reported as empty');
  Measure;
  Check(S.Statistics.Kind=tqeMeasured,'Sustained completions never yield a rate');
  Check(S.Statistics.CompletionBytesPerSecond=500000,'Window completion rate is wrong');
  Check(S.Statistics.DelayMilliseconds=120,'Measured queue estimate is wrong');
  ObserveTransportQueueEstimate(S,1350,120000,175000);
  Check(S.Statistics.DelayMilliseconds=240,'Fresh measured rate did not follow backlog');
  ObserveTransportQueueEstimate(S,1400,0,200000);
  Check((S.Statistics.Kind=tqeEmpty) and (S.Statistics.CompletionBytesPerSecond=0),
    'Drained queue retained a rate for future bursts');
  ObserveTransportQueueEstimate(S,61400,250000,200064);
  Check((S.Statistics.Kind=tqeWarming) and (S.Statistics.DelayMilliseconds=0),
    'Resume inherited a rate across the pause');
  ObserveTransportQueueEstimate(S,61500,250000,250064);
  Check(S.Statistics.Kind=tqeWarming,'Short polling interval bypassed minimum window');
  ObserveTransportQueueEstimate(S,61700,250000,350064);
  Check((S.Statistics.Kind=tqeMeasured) and (S.Statistics.DelayMilliseconds=500),
    'New busy epoch did not obtain its own estimate');
  Measure;
  ObserveTransportQueueEstimate(S,1600,60000,150000);
  Check(S.Statistics.Kind=tqeWarming,'Zero-progress window reused a healthy rate');
  ObserveTransportQueueEstimate(S,2300,60000,150000);
  Check(S.Statistics.Kind=tqeNoProgress,'Stalled queue was mistaken for empty');
  ObserveTransportQueueEstimate(S,2350,60000,150001);
  Check(S.Statistics.Kind=tqeWarming,'Resumed flow retained stalled label');
  Measure;
  ObserveTransportQueueEstimate(S,1300,60000,150000);
  Check(S.Statistics.WindowMilliseconds=300,'Same timestamp manufactured evidence');
  ObserveTransportQueueEstimate(S,2801,60000,300000);
  Check(S.Statistics.Kind=tqeWarming,'Observation gap reused old rate');
  Measure;
  ObserveTransportQueueEstimate(S,1200,60000,150000);
  Check(S.Statistics.Kind=tqeWarming,'Clock rollback reused old rate');
  Measure;
  ObserveTransportQueueEstimate(S,1400,60000,0);
  Check(S.Statistics.Kind=tqeWarming,'Counter reset reused old rate');
  Measure;
  ObserveTransportQueueEstimate(S,1600,High(QWord),High(QWord));
  Check((S.Statistics.Kind=tqeWarming) and (S.Statistics.DelayMilliseconds=0),
    'Overflow manufactured a measured estimate');
  S := Default(TTransportQueueEstimateState);
  ObserveTransportQueueEstimate(S,1000,80000,0);
  ObserveTransportQueueEstimate(S,1400,80000,40000);
  Check((S.Statistics.Kind=tqeMeasured) and (S.Statistics.DelayMilliseconds=800),
    'Real slow transport estimate was clipped');
end;
procedure CheckReceiverAwareStartup;
var C: TVideoBitrateAdaptationController; T: TVideoTransportSendStatistics;
  Tick, Frames: QWord; Rate: Cardinal; I: Integer;
  procedure Reset;
  begin
    C:=TVideoBitrateAdaptationController.Create(8000000,2000000,20000,True);
    T:=Default(TVideoTransportSendStatistics); Tick:=1000; Frames:=0;
    C.ObserveStartupFlow(T,Frames,Frames,False,False,False,Tick,1000,Rate);
  end;
  function Step(Bytes,Pending: QWord; Fresh,Clear,NetworkBlocked: Boolean): Boolean;
  begin
    Inc(Tick,1000); Inc(T.SubmittedBytes,Bytes); Inc(T.CompletedBytes,Bytes);
    T.PendingBytes:=Pending; Inc(Frames,20);
    if Fresh then C.NoteStartupReceiverFeedback(Tick,Tick,Clear);
    Result:=C.ObserveStartupFlow(T,Frames,Frames,False,
      C.StartupReceiverReady(Tick),NetworkBlocked,Tick,1000,Rate);
  end;
  procedure GrowOnce;
  begin
    Step(250000,0,True,True,False);
    Step(250000,0,True,True,False);
    Step(250000,0,True,True,False);
    Check(Rate=3000000,'Healthy distinct reports failed to permit first probe');
  end;
begin
  Reset;
  try
    Check(not C.StartupReceiverReady(Tick),'Missing receiver reports treated as healthy');
    GrowOnce;
    { The LAN201 rollback samples completed 312/205 KiB with 0/8657 bytes
      pending. One cached receiver alarm must not turn them into bad network. }
    Step(312*1024,0,True,False,False);
    C.NoteStartupReceiverFeedback(Tick,Tick,False);
    Step(205*1024,8657,False,False,False);
    Check((Rate=3000000) and not C.Statistics.ProgressiveStartup.Finished and
      (C.Statistics.ProgressiveStartup.BadWindows=0),
      'LAN receiver alarm was counted as two network failures');
    Check(C.Statistics.ProgressiveStartup.ReceiverReports=4,
      'Re-reading a cached feedback incremented distinct reports');
    Step(375000,0,True,True,False);
    Check(not C.StartupReceiverReady(Tick),'One new clear report resumed growth');
    C.NoteStartupReceiverFeedback(Tick+1,Tick,True);
    Check(not C.StartupReceiverReady(Tick+1),'Cached clear report counted twice');
    Step(375000,0,True,True,False);
    Check(C.StartupReceiverReady(Tick) and (Rate=3000000),
      'Receiver recovery bypassed fresh network window requirements');
    Check(Step(375000,0,True,True,False) and (Rate=4500000),
      'Healthy LAN did not resume exploration after transient receiver pressure');
    for I:=1 to 6 do Step(Rate div 8,0,True,True,False);
    Check(Rate=8000000,'Recovered LAN failed to reach the ceiling within startup');
  finally C.Free; end;
  Reset;
  try
    GrowOnce;
    for I:=1 to 27 do Step(250000,0,True,False,False);
    Check((Rate=3000000) and C.Statistics.ProgressiveStartup.Finished and
      (C.Statistics.ProgressiveStartup.Rollbacks=0),
      'Persistent receiver pressure must pause, then expire without a network cut');
    Inc(Tick,90000);
    for I:=1 to 4 do Step(1000000,0,True,True,False);
    Check(Rate=3000000,'Receiver recovery rearmed expired startup after idle');
  finally C.Free; end;
  Reset;
  try
    GrowOnce;
    Step(0,200000,True,False,True);
    Check(Step(0,200000,False,False,True) and (Rate=2000000),
      'Real transport blockage must still roll back while receiver is unhealthy');
    Check(C.Statistics.ProgressiveStartup.Rollbacks=1,'Network rollback not recorded');
  finally C.Free; end;
  Reset;
  try
    GrowOnce;
    Step(50000,150000,True,True,False);
    Check(Step(50000,150000,True,True,False) and (Rate=2000000),
      'Slow-drain evidence lost without the explicit blocked signal');
  finally C.Free; end;
  Reset;
  try
    Step(250000,0,True,True,False);
    Step(250000,0,True,True,False);
    Check(not C.StartupReceiverReady(Tick+3001),'Stale clear reports permit growth');
    Check(not C.StartupReceiverReady(Tick-1),'Future feedback permits growth');
    C.NoteStartupReceiverFeedback(Tick+4000,Tick+4000,True);
    Check(not C.StartupReceiverReady(Tick+4000),'Feedback gap retained old healthy streak');
    C.NoteStartupReceiverFeedback(Tick+5000,Tick+5000,True);
    Check(C.StartupReceiverReady(Tick+5000),'Fresh reports did not recover after gap');
    C.NoteStartupReceiverFeedback(Tick+5001,Tick+4000,False);
    Check(C.StartupReceiverReady(Tick+5001),'Out-of-order cached report replaced newer evidence');
    C.NoteStartupReceiverFeedback(Tick+9000,Tick+5001,True);
    Check(not C.StartupReceiverReady(Tick+9000),'Delayed report treated as current');
  finally C.Free; end;
  WriteLn('Receiver-aware startup: LAN201 alarm replay, distinct feedback, pause/resume, expiry and real network rollback: OK');
end;

procedure CheckProgressiveStartup;
var C: TVideoBitrateAdaptationController; T: TVideoTransportSendStatistics;
  Tick, Frames, Encoded: QWord; Rate: Cardinal; I: Integer; Changed: Boolean;
  P: TTransportPressureStatistics;
  procedure Reset;
  begin
    C:=TVideoBitrateAdaptationController.Create(8000000,2000000,20000,True);
    T:=Default(TVideoTransportSendStatistics); Tick:=1000; Frames:=0; Encoded:=0;
    C.ObserveStartupFlow(T,Frames,Frames,False,True,False,Tick,1000,Rate);
  end;
  function Step(Bytes,Pending: QWord; Idle,Healthy,Blocked: Boolean): Boolean;
  begin
    Inc(Tick,1000); Inc(T.SubmittedBytes,Bytes); Inc(T.CompletedBytes,Bytes);
    T.PendingBytes:=Pending;
    if not Idle then Inc(Frames,20);
    Result:=C.ObserveStartupFlow(T,Frames,Frames,Idle,Healthy,Blocked,Tick,1000,Rate);
  end;
begin
  Reset;
  try
    Check(Rate=2000000,'Progressive initial target must be the existing floor');
    for I:=1 to 11 do Step(Rate div 8,0,False,True,False);
    Check((Rate=8000000) and (C.Statistics.ProgressiveStartup.Increases=4),
      'Application-limited clean LAN must reach ceiling with four bounded probes');
    Check(C.Statistics.ReductionS=0,'LAN growth introduced reductions');
    Step(0,400000,False,False,True);
    Check(Step(0,400000,False,False,True) and (Rate=6750000),
      'Final ceiling probe must still roll back on sustained congestion');
    for I:=1 to 20 do Step(1000000,0,False,True,False);
    Check((Rate=6750000) and (C.Statistics.ProgressiveStartup.Rollbacks=1),
      'Rejected probe rearmed a growth/cut loop');
  finally C.Free; end;
  Reset;
  try
    { A slower latest-frame encoder consumes37 of60 captures per second.
      Successful paired sends still demonstrate room for bounded bitrate probes. }
    for I:=1 to 11 do
    begin
      Inc(Tick,1000); Inc(Frames,60); Inc(Encoded,37);
      Inc(T.SubmittedBytes,Rate div 8); Inc(T.CompletedBytes,Rate div 8);
      C.ObserveStartupFlow(T,Frames,Encoded,False,True,False,Tick,1000,Rate);
    end;
    Check((Rate=8000000) and (C.Statistics.ProgressiveStartup.Increases=4),
      'Encoder throughput below85% blocked otherwise healthy startup probes');
  finally C.Free; end;
  Reset;
  try
    for I:=1 to 4 do Step(150000,150000,False,False,False);
    Check((Rate=2000000) and C.Statistics.ProgressiveStartup.Finished,
      'Slow mobile should remain at prudent initial rate');
  finally C.Free; end;
  Reset;
  try
    for I:=1 to 10 do Step(0,0,True,True,False);
    Check(Rate=2000000,'Empty idle queue was mistaken for available bandwidth');
    Step(250000,0,False,True,False);
    Check(Step(250000,0,False,True,False) and (Rate=3000000),
      'First motion within startup failed to explore');
    for I:=1 to 5 do Step(0,0,True,True,False);
    Check(not C.Statistics.ProgressiveStartup.Finished,
      'Five-second initial pause prematurely ended startup');
    Check(Rate=3000000,'Idle alone increased startup bitrate');
    Check(not Step(250000,0,False,True,False),
      'Pause retained the old healthy streak');
    Check(Step(250000,0,False,True,False) and (Rate=4500000),
      'Motion after a brief pause cannot resume bounded exploration');
    while Tick<31000 do Step(0,0,True,True,False);
    Check(C.Statistics.ProgressiveStartup.Finished,
      'A pause extended the original 30-second startup deadline');
    Inc(Tick,90000);
    for I:=1 to 5 do Step(1000000,0,False,True,False);
    Check(Rate=4500000,'90-second pause rearmed initial growth');
  finally C.Free; end;
  Reset;
  try
    { Replay the physical Book H.264 startup: incidental movement at3s,
      five seconds idle, then the actual sustained dragging. }
    for I:=1 to 2 do Step(0,0,True,True,False);
    Step(250000,0,False,True,False);
    for I:=1 to 5 do Step(0,0,True,True,False);
    Check((Rate=2000000) and not C.Statistics.ProgressiveStartup.Finished,
      'Physical initial pause consumed the only startup opportunity');
    for I:=1 to 11 do Step(Rate div 8,0,False,True,False);
    Check((Rate=8000000) and (C.Statistics.ProgressiveStartup.Increases=4),
      'Sustained motion after initial pause failed to explore clean LAN');
  finally C.Free; end;
  Reset;
  try
    Step(250000,0,False,True,False);
    Inc(Tick,3000);
    Step(250000,0,False,True,False);
    Step(250000,0,False,True,False);
    Check(Rate=2000000,'Stale samples triggered growth across UI gap');
    Step(250000,0,False,True,False);
    T.CompletedBytes:=0;
    C.ObserveStartupFlow(T,Frames,Frames,False,True,False,Tick+1000,1000,Rate);
    Check(Rate=2000000,'Counter reset was counted as capacity');
  finally C.Free; end;
  Reset;
  try
    for I:=1 to 32 do Step(1000,0,False,True,False);
    Check((Rate=2000000) and C.Statistics.ProgressiveStartup.Finished,
      'Tiny transfers or elapsed startup allowed exploration');
  finally C.Free; end;
  Reset;
  try
    Step(250000,0,False,True,False);
    Step(250000,0,False,True,False);
    P:=Default(TTransportPressureStatistics);
    Changed:=C.ObserveSessionAt(vclSevere,0,False,Tick+6000,1000,P,False,Rate);
    Check(Changed and (Rate=2250000) and C.Statistics.ProgressiveStartup.Finished,
      'Ordinary controller reduction failed to end startup');
    Changed:=C.ObserveAt(vclClear,0,True,Tick+40000,Rate,False,0,True);
    Check(Changed and (Rate=3050000) and (C.Statistics.StaticBoostBase=2250000),
      'Ending startup broke bounded static recovery');
  finally C.Free; end;
  C:=TVideoBitrateAdaptationController.Create(2000000,500000,20000,True);
  try Check(C.Statistics.CurrentBitrateBitsPerSecond=500000,'Data saver initial target invalid');
  finally C.Free; end;
  C:=TVideoBitrateAdaptationController.Create(5000000,1250000,20000,True);
  try Check(C.Statistics.CurrentBitrateBitsPerSecond=1250000,'Balanced initial target invalid');
  finally C.Free; end;
  WriteLn('Progressive startup: fast LAN, slow link, rollback, idle, expiry, resets and ordinary recovery: OK');
end;

procedure CheckSessionInitialTarget;
var C:TVideoBitrateAdaptationController;R:Cardinal;
begin
  C:=TVideoBitrateAdaptationController.Create(8000000,2000000,20000,True,VIDEO_INITIAL_TARGET_BITRATE);
  try
    Check(C.Statistics.CurrentBitrateBitsPerSecond=6000000,'Quality session did not start at 6 Mbps');
    Check((C.Statistics.MinimumBitrateBitsPerSecond=2000000) and
      (C.Statistics.MaximumBitrateBitsPerSecond=8000000),'New initial target changed adaptive limits');
    Check(C.ObserveAt(vclSevere,30,False,10000,R,False,1900000) and (R=2000000),
      '6 Mbps startup could not converge to the existing floor on a slow link');
    Check(C.SetProfileLimits(5000000,1250000)=2000000,'Changing profile forced a bandwidth jump');
  finally C.Free;end;
  C:=TVideoBitrateAdaptationController.Create(5000000,1250000,20000,True,VIDEO_INITIAL_TARGET_BITRATE);
  try Check(C.Statistics.CurrentBitrateBitsPerSecond=5000000,'Initial target exceeded Balanced ceiling');
  finally C.Free;end;
  C:=TVideoBitrateAdaptationController.Create(2000000,500000,20000,True,VIDEO_INITIAL_TARGET_BITRATE);
  try Check(C.Statistics.CurrentBitrateBitsPerSecond=2000000,'Initial target exceeded Data saver ceiling');
  finally C.Free;end;
  C:=TVideoBitrateAdaptationController.Create(8000000,2000000,20000,True,500000);
  try Check(C.Statistics.CurrentBitrateBitsPerSecond=2000000,'Explicit initial target bypassed profile floor');
  finally C.Free;end;
  WriteLn('Session initial 6 Mbps: profile caps and existing congestion recovery: OK');
end;

procedure CheckQueuePacingIntegration;
var Probe: TFixture; Output, FilterRef: ICaptureFrameSink;
  Filter: TDesktopChangeVideoFrameSink; Snapshot: TVideoChangeStatistics;
  procedure Feed(ATick, APending, ACompleted: QWord);
  begin
    Probe.Transport.TimestampMilliseconds:=ATick;
    Probe.Transport.PendingBytes:=APending;
    Probe.Transport.CompletedBytes:=ACompleted;
    Filter.RecommendedFrameIntervalMilliseconds;
  end;
begin
  Probe:=TFixture.Create; Output:=Probe;
  Filter:=TDesktopChangeVideoFrameSink.Create(Output,0,24,10,1000,nil,
    25000,50000,90000,@Probe.ReadTransport);
  FilterRef:=Filter;
  Filter.SetTargetBitrateBitsPerSecond(8000000);
  Filter.CaptureStarted;
  Feed(1000,0,0);
  Feed(1500,0,1);
  Feed(1600,40000,1);
  Feed(2000,40000,2);
  Snapshot:=Filter.Statistics;
  Check((Snapshot.CongestionLevel=vclClear) and
    (Snapshot.MaximumEstimatedTransportQueueDelayMilliseconds=0),
    'Tiny startup completions caused false queue-delay pacing');
  Feed(2100,250000,2);
  Feed(2400,250000,2);
  Snapshot:=Filter.Statistics;
  Check((Snapshot.CongestionLevel=vclSevere) and
    (Snapshot.TargetFrameIntervalMilliseconds=55),
    'Unknown rate disabled byte backlog protection');
  Feed(2500,0,100000);
  Feed(3500,0,100064);
  Feed(4500,40000,100064);
  Feed(4900,40000,120064);
  Feed(5300,40000,140064);
  Snapshot:=Filter.Statistics;
  Check((Snapshot.QueueEstimate.Kind=tqeMeasured) and
    (Snapshot.EstimatedTransportQueueDelayMilliseconds=800) and
    (Snapshot.CongestionLevel=vclSevere) and
    (Snapshot.TargetFrameIntervalMilliseconds=55),
    'Actual slow progress below byte thresholds failed to protect pacing');
  Filter.SetTargetBitrateBitsPerSecond(6000000);
  Snapshot:=Filter.Statistics;
  Check((Snapshot.QueueEstimate.Kind=tqeWarming) and
    (Snapshot.EstimatedTransportQueueDelayMilliseconds=0),
    'Target reset retained old drain estimate');
  FilterRef:=nil; Output:=nil;
end;

procedure CheckInitialConvergenceEvidence;
var S: TTransportPressureState; I: Integer; Completed: QWord;
  procedure Pair(APending, AFirstStep, ASecondStep: QWord);
  var J: Integer;
  begin
    S:=Default(TTransportPressureState); Completed:=0;
    Feed(S,1000,APending,Completed);
    for J:=1 to 20 do
    begin
      if J<=10 then Inc(Completed,AFirstStep) else Inc(Completed,ASecondStep);
      Feed(S,1000+J*100,APending,Completed);
    end;
  end;
begin
  Pair(250000,15000,20000);
  Check(S.Statistics.ConvergenceWindows=2,'Strong pair did not qualify');
  Check(S.Statistics.ConvergenceCompletionBitsPerSecond=1600000,
    'One slower window dominated the working-rate estimate');
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=1900000,
    'Convergence rate margin or upward rounding is wrong');
  Check(InitialTransportBitrateTarget(S.Statistics,4501,8000000)=0,'Stale pair used');
  Check(InitialTransportBitrateTarget(S.Statistics,2999,8000000)=0,'Future pair used');
  for I:=21 to 30 do begin Inc(Completed,40000); Feed(S,1000+I*100,250000,Completed); end;
  Check(InitialTransportBitrateTarget(S.Statistics,4000,8000000)=3700000,
    'Improved progress did not replace the old slow pair');
  Feed(S,4100,0,Completed);
  Check(InitialTransportBitrateTarget(S.Statistics,4100,8000000)=0,'Drained queue reused pair');
  Pair(40000,15000,20000);
  Check(TransportPressureConfirmed(S.Statistics,3000),'Moderate pressure lost');
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=0,
    'Moderate residence caused an aggressive initial reduction');
  Pair(400000,75000,75000);
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=0,
    'Modest target mismatch triggered fast convergence');
  Pair(250000,1500,1500);
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=0,'Tiny completions inferred capacity');
  Pair(250000,15000,0);
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=0,'Empty completion window bridged a pair');
  Pair(250000,0,0);
  Check(S.Statistics.Reason=tprNoProgress,'Stall protection lost');
  Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=0,'Stall without rate guessed capacity');
  Pair(250000,15000,20000);
  Feed(S,3100,250000,0);
  Check(InitialTransportBitrateTarget(S.Statistics,3100,8000000)=0,'Counter reset kept pair');
  Pair(250000,15000,20000);
  Feed(S,4600,250000,Completed);
  Check(InitialTransportBitrateTarget(S.Statistics,4600,8000000)=0,'Sampling gap kept pair');
end;

procedure CheckInitialConvergencePolicy;
var C: TVideoBitrateAdaptationController; R: Cardinal; I: Integer;
begin
  C:=TVideoBitrateAdaptationController.Create(8000000);
  try
    Check(not C.ObserveAt(vclClear,30,False,5000,R,False,1900000),
      'Rate hint bypassed clear pressure');
    Check(C.ObserveAt(vclSevere,30,False,10000,R,False,1900000) and (R=2000000),
      'Initial convergence did not respect profile floor');
    Check(C.Statistics.InitialConvergenceReductions=1,'Fast reduction not counted');
    for I:=1 to 6 do C.ObserveAt(vclClear,0,True,10000+I*5000,R,False);
    Check(R=2800000,'Static/ordinary recovery increment changed');
    C.ObserveAt(vclSevere,0,False,45000,R,False,1000000);
    Check(R=2100000,'Fast convergence changed post-recovery motion policy');
    Check(C.Statistics.InitialConvergenceReductions=1,'Fast convergence repeated');
  finally C.Free; end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  try
    C.ObserveAt(vclSevere,0,False,5000,R,False); { No usable rate yet. }
    Check(R=6000000,'No-progress-only reduction changed');
    Check(not C.ObserveAt(vclSevere,0,False,6000,R,False,1900000),
      'Fast convergence bypassed reduction cooldown');
    Check(C.Statistics.InitialConvergenceReductions=0,'Suppressed attempt consumed convergence');
    C.ObserveAt(vclSevere,0,False,10000,R,False,1900000);
    Check(R=2000000,'Later fresh rate could not finish initial convergence');
  finally C.Free; end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  try
    C.ObserveAt(vclSevere,0,False,5000,R,False,4000000);
    Check(R=4000000,'Initial target ignored valid working-rate hint');
    C.ObserveAt(vclSevere,0,False,10000,R,False,1000000);
    Check(R=3000000,'Second deep cut was allowed in same session');
  finally C.Free; end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  try
    C.ObserveAt(vclSevere,0,False,5000,R,False);
    for I:=1 to 6 do C.ObserveAt(vclClear,0,True,5000+I*5000,R,False);
    C.ObserveAt(vclSevere,0,False,40000,R,False,1900000);
    Check((R=5100000) and (C.Statistics.InitialConvergenceReductions=0),
      'An unused initial allowance was activated after recovery');
  finally C.Free; end;
end;

procedure SimulateBoundedLink(ACapacityBits: Cardinal; AFast: Boolean;
  out AReductions, AFirstFloorTick: QWord; out AFinalRate: Cardinal;
  AStartup: Boolean = False);
var C: TVideoBitrateAdaptationController; S: TTransportPressureState;
  Pending, Completed, Drained, Tick: QWord; I: Integer;
  Level: TVideoCongestionLevel; Hint: Cardinal;
begin
  C:=TVideoBitrateAdaptationController.Create(8000000);
  S:=Default(TTransportPressureState); Pending:=0; Completed:=0;
  AFinalRate:=8000000; AFirstFloorTick:=0;
  try
    { Deterministic fluid transport with bounded admission; not a real QUIC
      or codec replay. The producer and budget follow each controller target. }
    for I:=0 to 400 do
    begin
      Tick:=1000+I*100;
      Drained:=QWord(ACapacityBits) div 80;
      if Drained>Pending then Drained:=Pending;
      Dec(Pending,Drained); Inc(Completed,Drained);
      ObserveTransportPressure(S,Tick,Pending,Completed,AFinalRate);
      if AStartup and (I>0) and (I mod 10=0) then
      begin
        if C.TryStartupConvergence(S.Statistics,Tick,1000,AFinalRate) then
          S:=Default(TTransportPressureState);
        if (AFinalRate=2000000) and (AFirstFloorTick=0) then AFirstFloorTick:=Tick;
      end;
      if (I>0) and (I mod 50=0) then
      begin
        Level:=vclClear;
        if TransportPressureConfirmed(S.Statistics,Tick) then Level:=vclSevere;
        Hint:=0;
        if AFast then Hint:=InitialTransportBitrateTarget(S.Statistics,Tick,AFinalRate);
        if C.ObserveAt(Level,0,False,Tick,AFinalRate,False,Hint) then
          S:=Default(TTransportPressureState);
        if (AFinalRate=2000000) and (AFirstFloorTick=0) then AFirstFloorTick:=Tick;
      end;
      if Pending < VideoQueueBudgetForBitrate(AFinalRate).BackpressureBytes then
        Inc(Pending,QWord(AFinalRate) div 80);
    end;
    AReductions:=C.Statistics.Reductions;
  finally C.Free; end;
end;

procedure CheckInitialConvergenceSimulation;
var LegacyCuts, FastCuts, LegacyFloor, FastFloor, StartupCuts, StartupFloor: QWord;
  LegacyRate, FastRate, StartupRate: Cardinal;
begin
  SimulateBoundedLink(1600000,False,LegacyCuts,LegacyFloor,LegacyRate);
  SimulateBoundedLink(1600000,True,FastCuts,FastFloor,FastRate);
  Check((LegacyRate=2000000) and (FastRate=2000000),'Constrained-link simulation did not converge');
  Check((LegacyCuts=5) and (FastCuts=1),'Fast path failed to skip intermediate targets');
  Check(FastFloor<LegacyFloor,'Fast path reached floor no earlier');
  WriteLn('Bounded 1.6 Mbit/s simulation: legacy ',LegacyCuts,' cuts at ',LegacyFloor,
    ' ms; initial convergence ',FastCuts,' cut at ',FastFloor,' ms');
  SimulateBoundedLink(1600000,False,StartupCuts,StartupFloor,StartupRate,True);
  Check((StartupRate=2000000) and (StartupCuts=1) and (StartupFloor<FastFloor),
    'One-second startup did not precede five-second convergence');
  WriteLn('One-second adaptive startup: ',StartupCuts,' cut at ',StartupFloor,
    ' ms (simulation clock starts at 1000 ms)');
  SimulateBoundedLink(20000000,False,StartupCuts,StartupFloor,StartupRate,True);
  Check((StartupRate=8000000) and (StartupCuts=0),'Adaptive startup reduced healthy LAN');
  SimulateBoundedLink(20000000,True,FastCuts,FastFloor,FastRate);
  Check((FastRate=8000000) and (FastCuts=0),'Fast LAN simulation reduced quality');
end;

procedure CheckStartupAdmission;
var S: TVideoStartupAdmissionState; B: QWord; I: Integer;
  Probe: TFixture; Output, FilterRef: ICaptureFrameSink;
  Filter: TBackpressureVideoFrameSink; Frame: TCaptureFrame;
begin
  S:=Default(TVideoStartupAdmissionState);
  Check(StartupAdmissionBudget(S,1000,0,0,300000)=131072,'Startup allowance not bounded');
  for I:=1 to 6 do B:=StartupAdmissionBudget(S,1000+I*100,200000,I*100000,300000);
  Check(B=300000,'Fast busy LAN could not use normal allowance');
  Check(StartupAdmissionBudget(S,1700,0,600000,300000)=131072,'Idle inherited a fast busy epoch');
  for I:=8 to 14 do B:=StartupAdmissionBudget(S,1000+I*100,200000,600000+(I-7)*40000,300000);
  Check(B=140000,'Mobile allowance did not follow fresh completion rate');
  Check(StartupAdmissionBudget(S,2500,200000,0,300000)=131072,'Counter reset retained high allowance');
  Check(StartupAdmissionBudget(S,2600,200000,0,75000)=75000,'Startup exceeded reduced profile budget');
  Check(StartupAdmissionBudget(S,31000,200000,0,300000)=300000,'Startup did not expire');
  Check(StartupAdmissionBudget(S,32000,0,0,300000)=300000,'Expired startup rearmed');
  S:=Default(TVideoStartupAdmissionState);
  B:=StartupAdmissionBudget(S,2000,100000,0,300000);
  Check(StartupAdmissionBudget(S,1999,100000,0,300000)=300000,'Clock rollback stuck startup');
  Probe:=TFixture.Create; Output:=Probe;
  Filter:=TBackpressureVideoFrameSink.Create(Output,@Probe.ReadPending,300000,@Probe.ReadTransport);
  FilterRef:=Filter; Frame:=Default(TCaptureFrame);
  try
    Probe.Transport.TimestampMilliseconds:=1000;
    Check(Filter.TryConsumeFrame(Frame),'Empty wire blocked first keyframe input');
    { A whole encoded keyframe can exceed the soft budget; only later raw
      inputs are rejected until transport drains it. No packet is truncated. }
    Probe.Transport.PendingBytes:=340000;
    Probe.Transport.TimestampMilliseconds:=1100;
    Check(not Filter.TryConsumeFrame(Frame),'Oversized in-flight keyframe admitted more raw work');
    Probe.Transport.PendingBytes:=150000;
    Probe.Transport.TimestampMilliseconds:=1200;
    Check(not Filter.TryConsumeFrame(Frame),'Startup admitted work above temporary budget');
    Check(Filter.Statistics.StartupAdmissionDrops=1,'Additional startup drop accounting wrong');
    Probe.Transport.PendingBytes:=0; Probe.Transport.CompletedBytes:=340000;
    Probe.Transport.TimestampMilliseconds:=1300;
    Check(Filter.TryConsumeFrame(Frame) and (Probe.Forwarded=2),'Drained keyframe blocked subsequent image');
    Filter.SetTargetBitrateBitsPerSecond(2000000);
    Check(Filter.Statistics.PendingBytesBudget=VideoQueueBudgetForBitrate(2000000).BackpressureBytes,
      'Startup override replaced the normal target budget');
    Probe.Transport.TimestampMilliseconds:=31000;
    Check(Filter.TryConsumeFrame(Frame) and not Filter.Statistics.StartupAdmissionActive,
      'Production admission did not finish its startup period');
  finally FilterRef:=nil; Output:=nil; end;
  WriteLn('Startup admission: measured growth, idle/reset, expiry, whole-keyframe drain and raw-frame gating: OK');
end;

procedure CheckAdmissionLinkModel;
var OldArea, NewArea, OldDone, NewDone: QWord;
  procedure Run(Capacity: QWord; Protect: Boolean; out Area, Done: QWord);
  var State: TVideoStartupAdmissionState; Pending, Drain, Budget: QWord; J: Integer;
  begin
    State:=Default(TVideoStartupAdmissionState); Pending:=0; Done:=0; Area:=0;
    { Fifty-ms whole-frame arrivals, a large first frame, and a 200-ms
      initial completion delay. Fixed target isolates admission behavior. }
    for J:=0 to 399 do
    begin
      Drain:=0;
      if J>=4 then Drain:=Capacity div 160;
      if Drain>Pending then Drain:=Pending;
      Dec(Pending,Drain); Inc(Done,Drain);
      Budget:=300000;
      if Protect then Budget:=StartupAdmissionBudget(State,1000+J*50,Pending,Done,Budget);
      if Pending<=Budget then
        if J=0 then Inc(Pending,340000) else Inc(Pending,50000);
      Inc(Area,Pending);
    end;
  end;
begin
  Run(3000000,False,OldArea,OldDone); Run(3000000,True,NewArea,NewDone);
  Check(NewArea*100<OldArea*75,'Mobile model did not substantially reduce queued-byte time');
  Check(NewDone*100>=OldDone*95,'Mobile admission starved useful link completions');
  WriteLn('Admission model 3 Mbit/s: queued-byte samples ',OldArea,' -> ',NewArea,
    ', completed ',OldDone,' -> ',NewDone);
  Run(20000000,False,OldArea,OldDone); Run(20000000,True,NewArea,NewDone);
  Check(NewDone*100>=OldDone*95,'Fast LAN model lost more than five percent of completed data');
  WriteLn('Admission model 20 Mbit/s: completed ',OldDone,' -> ',NewDone);
end;

procedure CheckStartupPriority;
var Probe: TFixture; Output, FilterRef: ICaptureFrameSink;
  Filter: TDesktopChangeVideoFrameSink; C: TVideoBitrateAdaptationController;
  P: TTransportPressureStatistics; Rate: Cardinal; I, Order: Integer;
begin
  for Order:=0 to 1 do
  begin
    Probe:=TFixture.Create; Output:=Probe;
    Filter:=TDesktopChangeVideoFrameSink.Create(Output,0,24,10,1000,nil,
      64000,160000,300000,@Probe.ReadTransport);
    FilterRef:=Filter;
    C:=TVideoBitrateAdaptationController.Create(8000000);
    try
      Filter.SetTargetBitrateBitsPerSecond(8000000); Filter.CaptureStarted;
      for I:=0 to 20 do
      begin
        Probe.Transport.TimestampMilliseconds:=9000+I*100;
        Probe.Transport.PendingBytes:=300000;
        Probe.Transport.CompletedBytes:=I*41466;
        Filter.RecommendedFrameIntervalMilliseconds;
      end;
      P:=Filter.Statistics.TransportPressure;
      Check(P.ConvergenceWindows=2,'Offset fixture did not create real sink evidence');
      if Order=0 then
        Check(C.ObserveSessionAt(vclSevere,3,False,11000,1000,P,False,Rate),
          'Ordinary deadline missed startup priority')
      else
        Check(C.TryStartupConvergence(P,11000,1000,Rate),'Flow deadline missed startup');
      Check(Rate=3900000,'Offset startup used ordinary six-Mbit target');
      Filter.SetTargetBitrateBitsPerSecond(Rate);
      P:=Filter.Statistics.TransportPressure;
      Check(P.ConvergenceWindows=0,'Real sink target change did not reset evidence');
      if Order=0 then
        Check(not C.TryStartupConvergence(P,11024,1000,Rate),'Following flow double-cut')
      else
        Check(not C.ObserveSessionAt(vclSevere,3,False,11024,1000,P,False,Rate),
          'Following ordinary deadline double-cut');
      Check((Rate=3900000) and (C.Statistics.Reductions=1) and
        (C.Statistics.InitialConvergenceReductions=1),'Offset schedules counted two changes');
      Check(C.ObserveSessionAt(vclSevere,0,False,16000,1000,P,False,Rate) and
        (Rate=2925000),'Subsequent ordinary protection lost');
    finally C.Free; Filter.CaptureStopping; FilterRef:=nil; Output:=nil; end;
  end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  try
    P:=Default(TTransportPressureStatistics);
    P.ObservedTick:=62000; P.WindowTick:=62000; P.Reason:=tprSustained;
    P.ConvergenceWindows:=2; P.ConvergenceCompletionBitsPerSecond:=3317304;
    Check(C.ObserveSessionAt(vclSevere,0,False,62000,1000,P,False,Rate) and
      (Rate=6000000),'Ordinary route bypassed startup expiry');
    Check(C.Statistics.InitialConvergenceReductions=0,'Expired startup counted');
    P.ObservedTick:=63000; P.WindowTick:=63000;
    Check(not C.ObserveSessionAt(vclSevere,0,False,63000,1000,P,False,Rate),
      'Ordinary route bypassed cooldown');
    Check(C.Statistics.CooldownSuppressions=1,'One observation counted cooldown twice');
  finally C.Free; end;
  WriteLn('Startup priority: offset deadlines in both orders, real sink reset, expiry, single observation: OK');
end;

procedure CheckAdaptiveStartup;
var C: TVideoBitrateAdaptationController; S: TTransportPressureState;
  Rate: Cardinal; I: Integer; Completed: QWord;
  procedure Pair(AStep: QWord);
  var J: Integer;
  begin
    S := Default(TTransportPressureState);
    Completed := 0;
    Feed(S,1000,300000,0);
    for J := 1 to 20 do
    begin
      Inc(Completed,AStep);
      Feed(S,1000+J*100,300000,Completed);
    end;
  end;
begin
  C := TVideoBitrateAdaptationController.Create(8000000);
  try
    Pair(51256); { 4.10048 Mbit/s: just above the former half-target gate. }
    Check(InitialTransportBitrateTarget(S.Statistics,3000,8000000)=4800000,
      'Measured 4.1 Mbit/s link rejected despite sustained queue');
    Check(not C.TryStartupConvergence(S.Statistics,2999,1000,Rate),
      'Startup used future evidence');
    Check(not C.TryStartupConvergence(S.Statistics,4501,1000,Rate),
      'Startup reused stale pair');
    Check(C.TryStartupConvergence(S.Statistics,3000,1000,Rate) and (Rate=4800000),
      'Startup did not act after two seconds of evidence');
    Check(C.Statistics.InitialConvergenceReductions=1,'Startup not counted');
    Check(not C.TryStartupConvergence(S.Statistics,3100,1000,Rate),
      'Startup repeated its one-shot adjustment');
    Check(not C.ObserveAt(vclSevere,0,False,5000,Rate,False),
      'Ordinary telemetry immediately cut the new startup target');
    Check(C.ObserveAt(vclSevere,0,False,8000,Rate,False) and (Rate=3600000),
      'Startup disabled subsequent ordinary protection');
  finally C.Free; end;
  C := TVideoBitrateAdaptationController.Create(8000000);
  try
    Pair(10000);
    Check(not C.TryStartupConvergence(S.Statistics,3000,0,Rate),'Missing start tick accepted');
    S.Statistics.ObservedTick:=62000; S.Statistics.WindowTick:=62000;
    Check(not C.TryStartupConvergence(S.Statistics,62000,1000,Rate),
      'Fast startup ran after its sixty-second window');
    Pair(10000);
    Check(C.TryStartupConvergence(S.Statistics,3000,1000,Rate) and (Rate=2000000),
      'Startup ignored profile floor');
  finally C.Free; end;
  C := TVideoBitrateAdaptationController.Create(8000000);
  try
    Pair(10000); S.Statistics.Reason:=tprNoProgress;
    Check(not C.TryStartupConvergence(S.Statistics,3000,1000,Rate),
      'No-progress stall guessed a startup capacity');
    Pair(100000); { Healthy 8 Mbit/s completion: no startup cut. }
    Check(not C.TryStartupConvergence(S.Statistics,3000,1000,Rate) and (Rate=8000000),
      'Healthy LAN lost its full target');
    Check(C.Statistics.Reductions=0,'Ineligible startup mutated ordinary controller');
    C.ObserveAt(vclSevere,0,False,5000,Rate,False);
    Pair(10000); S.Statistics.ObservedTick:=6000; S.Statistics.WindowTick:=6000;
    Check(not C.TryStartupConvergence(S.Statistics,6000,1000,Rate),
      'Startup bypassed ordinary reduction cooldown');
    for I:=1 to 6 do C.ObserveAt(vclClear,0,True,5000+I*5000,Rate,False);
    S.Statistics.ObservedTick:=40000; S.Statistics.WindowTick:=40000;
    Check(not C.TryStartupConvergence(S.Statistics,40000,1000,Rate),
      'Startup activated after a quality recovery');
  finally C.Free; end;
  WriteLn('Adaptive startup: two-second measured convergence, LAN, floor, freshness, cooldown, expiry: OK');
end;

procedure CheckMotionQualityMemory;
var C: TVideoBitrateAdaptationController; Rate: Cardinal;
  Tick: QWord; I: Integer; Changed: Boolean;
  function Step(Level: TVideoCongestionLevel; Static, Allow: Boolean;
    Drops: QWord = 0): Boolean;
  begin
    Inc(Tick,5000);
    Result:=C.ObserveAt(Level,Drops,Allow,Tick,Rate,False,0,Static);
  end;
begin
  C:=TVideoBitrateAdaptationController.Create(8000000);
  Tick:=1000;
  try
    Check(C.ObserveAt(vclSevere,0,False,Tick,Rate,False,2000000),'Set reduced motion target');
    Changed:=Step(vclClear,True,True);
    Check(Changed and (Rate=2800000),'First static boost was lost');
    Check(C.Statistics.StaticBoostBase=2000000,'Static boost base not retained');
    Check(not C.ObserveAt(vclSevere,0,False,Tick+1,Rate,False,0,False),
      'Rollback bypassed existing reduction cooldown');
    Check(C.Statistics.StaticRollbacks=0,'Suppressed cut consumed rollback');
    Check(Step(vclSevere,False,False) and (Rate=2000000),'Rejected boost did not return directly to base');
    Check((C.Statistics.StaticRollbacks=1) and (C.Statistics.StaticBitrateCeiling=2000000),
      'Rejected static boost not remembered');
    Changed:=Step(vclClear,True,True);
    Check(not Changed and (Rate=2000000),'Second idle period repeated the failed boost');
    Check(C.Statistics.SameRateRefinements=1,'Same-rate refinement not offered');
    Check((C.Statistics.Recoveries=1) and (C.Statistics.Reductions=2),
      'Same-rate refinement counted as a bitrate reconfiguration');
    for I:=1 to 20 do Changed:=Step(vclClear,False,False);
    Check(C.Statistics.SameRateRefinements=1,'Consumed idle opportunity repeated itself');
    Check(not Step(vclClear,True,True,1),'Drop during qualified idle permitted refinement');
    Check(C.Statistics.SameRateRefinements=1,'Drop failed to cancel static recovery');
    Check(not Step(vclClear,False,True),'Motion inherited static clear observations');
    for I:=1 to 5 do Changed:=Step(vclClear,False,True);
    Check(Changed and (Rate=2800000),'Static ceiling permanently blocked healthy motion probing');
    for I:=1 to 6 do Changed:=Step(vclClear,False,True);
    Check(Changed and (Rate=3600000) and (C.Statistics.StaticBitrateCeiling=2800000),
      'Sustained healthy motion did not raise learned static ceiling');
    Check(Step(vclSevere,False,False) and (Rate=2700000),
      'Later pressure bypassed normal protection');
    Check(C.Statistics.StaticBitrateCeiling=2700000,'Learned ceiling ignored subsequent lower rate');
  finally C.Free;end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  Tick:=1000;
  try
    Check(Step(vclSevere,False,False) and (Rate=6000000),'Set higher motion baseline');
    Changed:=Step(vclClear,True,True);
    Check(Rate=6800000,'Higher static boost failed');
    Check(Step(vclSevere,False,False) and (Rate=5100000),
      'Static rollback raised a stronger ordinary reduction');
  finally C.Free;end;
  C:=TVideoBitrateAdaptationController.Create(8000000);
  Tick:=1000;
  try
    for I:=1 to 30 do Changed:=Step(vclClear,True,True);
    Check((Rate=8000000) and (C.Statistics.SameRateRefinements=0),
      'Full-quality LAN gained unnecessary refinement');
    Check(C.Statistics.StaticBitrateCeiling=0,'Session inherited another session memory');
  finally C.Free;end;
  WriteLn('Motion quality memory: failed idle boost rollback, bounded same-rate refresh, active recovery: OK');
end;

begin
  CheckSessionInitialTarget;
  CheckAdmissionLinkModel;
  CheckProgressiveStartup;
  CheckReceiverAwareStartup;
  CheckStartupAdmission;
  CheckStartupPriority;
  CheckAdaptiveStartup;
  CheckMotionQualityMemory;
  CheckInitialConvergenceEvidence;
  CheckInitialConvergencePolicy;
  CheckInitialConvergenceSimulation;
  CheckQueueEstimation;
  CheckQueuePacingIntegration;
  CheckNetworkScenarios;
  CheckObservationResets;
  CheckController;
  CheckSinkIntegration;
  WriteLn('Video transport pressure tests: ',Passed,' assertions OK');
end.
