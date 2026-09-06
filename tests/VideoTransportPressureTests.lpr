program VideoTransportPressureTests;
{$mode objfpc}{$H+}
{$interfaces com}
uses SysUtils, LetsAssistTransportPressure, LetsAssistVideoEncodingPipeline,
  LetsAssistCaptureWorker, LetsAssistCaptureIntf, LetsAssistTransportIntf;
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
begin
  CheckNetworkScenarios;
  CheckObservationResets;
  CheckController;
  CheckSinkIntegration;
  WriteLn('Video transport pressure tests: ',Passed,' assertions OK');
end.
