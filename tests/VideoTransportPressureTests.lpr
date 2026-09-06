program VideoTransportPressureTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, LetsAssistTransportPressure, LetsAssistVideoEncodingPipeline,
  LetsAssistCaptureWorker, LetsAssistCaptureIntf, LetsAssistTransportIntf,
  LetsAssistTransportQueueEstimate;
type
  TFixture = class(TInterfacedObject, ICaptureFrameSink)
    Transport: TVideoTransportSendStatistics;
    function ReadTransport: TVideoTransportSendStatistics;
    procedure CaptureStarted;
    procedure ConsumeFrame(const AFrame: TCaptureFrame);
    procedure CaptureStopped;
    procedure CaptureFailed(const AMessage: string);
  end;
var Passed: Integer;
function TFixture.ReadTransport: TVideoTransportSendStatistics;
begin Result:=Transport; end;
procedure TFixture.CaptureStarted; begin end;
procedure TFixture.ConsumeFrame(const AFrame: TCaptureFrame); begin end;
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
  Check(Interval>42,'Fast pacing protection disappeared');
  Filter.SetTargetBitrateBitsPerSecond(6000000);
  Check(not TransportPressureConfirmed(Filter.Statistics.TransportPressure,3000),
    'New bitrate inherited evidence from old queue budget');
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

begin
  CheckQueueEstimation;
  CheckQueuePacingIntegration;
  CheckNetworkScenarios;
  CheckObservationResets;
  CheckController;
  CheckSinkIntegration;
  WriteLn('Video transport pressure tests: ',Passed,' assertions OK');
end.
