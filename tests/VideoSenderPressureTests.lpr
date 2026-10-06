program VideoSenderPressureTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistLatestFrameVideoEncoder, LetsAssistVideoEncodingPipeline,
  LetsAssistVideoSenderPressure, LetsAssistStaticVideoRecovery;
var Passed: Integer;
procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then raise Exception.Create(AMessage);
  Inc(Passed);
end;
function Sample(ACount, AGeneration, ATick, ACall, AQueue: QWord): TLatestFrameVideoEncoderStatistics; forward;
procedure CheckMeasuredEncoderPacing;
var S:TLatestFrameVideoEncoderStatistics;State:TSenderEncoderPacingState;
    Rate:TVideoRateStatistics;Controller:TVideoBitrateAdaptationController;
    Interval,Bitrate:Cardinal;I:Integer;
begin
  State:=Default(TSenderEncoderPacingState);
  S:=Sample(100,1,5000,23,15);S.FramesEncoded:=100;S.EncoderCallMilliseconds:=2300;
  Interval:=ObserveSenderEncoderPacing(State,S,5000,71,0,7,True,17);
  Check(Interval=27,'23ms service must pace at 27ms, not fixed 46/55/75ms');
  Rate:=Default(TVideoRateStatistics);
  Rate.InputFramesPerSecondTenths:=600;Rate.OutputFramesPerSecondTenths:=370;
  Check(SenderBitrateRecoveryHealthy(True,Rate,vclClear,vclClear,vclClear,True,0),
    'Encoder throughput ratio below85% still cancels bitrate recovery');
  Controller:=TVideoBitrateAdaptationController.Create(8000000,2000000,20000);
  try
    Controller.ObserveAt(vclSevere,0,False,1000,Bitrate,False,2000000);
    for I:=1 to 6 do
      Controller.ObserveAt(vclClear,0,SenderBitrateRecoveryHealthy(True,Rate,
        vclClear,vclClear,vclClear,True,0),I*5000,Bitrate);
    Check(Bitrate>2000000,'Replacement-only workload cannot recover bitrate');
    Check(not SenderBitrateRecoveryHealthy(True,Rate,vclSevere,vclClear,vclClear,True,0),
      'Confirmed sender cost permits growth');
    Check(not SenderBitrateRecoveryHealthy(True,Rate,vclClear,vclSevere,vclClear,True,0),
      'Confirmed network congestion permits growth');
    Check(not SenderBitrateRecoveryHealthy(True,Rate,vclClear,vclClear,vclSevere,True,0),
      'Distressed receiver permits growth');
    Check(not SenderBitrateRecoveryHealthy(True,Rate,vclClear,vclClear,vclClear,False,0),
      'Missing/future/expired receiver evidence permits growth');
    Check(not SenderBitrateRecoveryHealthy(True,Rate,vclClear,vclClear,vclClear,True,4),
      'Actual transport drops permit growth');
    Controller.ObserveAt(vclSevere,4,False,35000,Bitrate);
    Check(Bitrate<2800000,'Network protection lost after pacing separation');
  finally Controller.Free;end;
  S:=Sample(200,1,10000,23,0);S.FramesEncoded:=200;S.EncoderCallMilliseconds:=4600;
  Check(ObserveSenderEncoderPacing(State,S,10000,0,0,7,False,17)=27,
    'Stable slower encoder lost floor when replacements stopped');
  S:=Sample(300,1,15000,6,0);S.FramesEncoded:=300;S.EncoderCallMilliseconds:=5200;
  Check(ObserveSenderEncoderPacing(State,S,15000,0,0,7,False,17)=17,
    'Faster encoder cannot return toward60FPS');
  State:=Default(TSenderEncoderPacingState);
  S:=Sample(100,1,5000,23,0);S.FramesEncoded:=100;S.EncoderCallMilliseconds:=2300;
  Check(ObserveSenderEncoderPacing(State,S,5000,0,20,7,False,17)=34,
    'Native dropped pictures did not affect effective encoder service capacity');
  Check(ObserveSenderEncoderPacing(State,S,10000,0,0,7,False,17)=34,
    'No fresh completed work falsely proves faster service');
  S:=Sample(1,2,15000,6,0);S.FramesEncoded:=1;S.EncoderCallMilliseconds:=6;
  Check(ObserveSenderEncoderPacing(State,S,15000,0,0,7,False,17)=0,
    'New encoder inherited old pacing/cost');
  S.EncoderCallInProgress:=True;S.EncoderCallStartedTick:=15000;
  Check(ObserveSenderEncoderPacing(State,S,17000,0,0,7,False,17)=1000,
    'Running stall lost bounded local pacing safety');
  S.EncoderCallInProgress:=False;
  Check(ObserveSenderEncoderPacing(State,S,30000,0,0,7,False,17)=0,
    'Observation gap retained stale service floor');
  State:=Default(TSenderEncoderPacingState);S:=Sample(100,1,5000,1,0);
  S.FramesEncoded:=100;S.EncoderCallMilliseconds:=100;
  Check(ObserveSenderEncoderPacing(State,S,5000,0,0,950,False,17)=34,
    'Critical CPU lost local pacing independently of fast calls');
end;
procedure CheckActualOutputPacing;
var S:TLatestFrameVideoEncoderStatistics;State:TSenderEncoderPacingState;
  Interval:Cardinal;
  procedure Feed(Count,Cost,Tick,Pictures,Drops:QWord; Motion:Boolean);
  begin
    S:=Sample(Count,1,Tick,16,0);
    S.FramesEncoded:=Count;S.EncoderCallMilliseconds:=Cost;
    Interval:=ObserveSenderEncoderPacing(State,S,Tick,0,Drops,7,False,17,
      Pictures,True,Motion);
  end;
begin
  State:=Default(TSenderEncoderPacingState);
  Feed(100,2300,5000,100,0,True);
  Check(Interval=0,'First output baseline invented overload');
  Feed(200,3900,10000,180,20,True);
  Check((Interval>=26) and (State.OutputPicturesSinceLastSample=80),
    'Fast dropped calls were mistaken for useful output capacity');
  Check(State.AverageCallMilliseconds=20,
    'Actual pictures did not exclude dropped calls from service denominator');
  Feed(300,4500,15000,280,0,False);
  Check(Interval>=26,'Idle/refresh traffic falsely proves faster output capacity');
  Feed(400,5100,20000,380,0,True);
  Check(Interval=25,'Healthy moving output failed its one-millisecond pacing probe');
  Feed(500,5110,25000,380,100,True);
  Check((Interval>=44) and (Interval<=1000),
    'An all-drop window accelerated capture instead of backing off');
  Feed(600,5710,30000,480,0,False);
  Check(Interval>=44,'Pause discarded learned native capacity');
  Feed(700,6310,35000,10,0,True);
  Check((State.OutputIntervalMilliseconds=0) and (Interval=17),
    'Output counter reset retained stale capacity');
  Feed(800,6910,40000,110,0,True);
  Check(Interval=17,'Fresh output cannot recover after counter reset');
  S:=Sample(1,2,45000,6,0);S.FramesEncoded:=1;S.EncoderCallMilliseconds:=6;
  Check(ObserveSenderEncoderPacing(State,S,45000,0,0,7,False,17,111,True,True)=0,
    'New generation inherited learned output pacing');
  Feed(100,2300,50000,211,0,True);
  Feed(200,3900,55000,291,20,True);
  Check(State.OutputIntervalMilliseconds>0,'Fixture did not learn output capacity');
  Feed(200,3900,65000,291,0,True);
  Check(Interval=0,'Observation gap retained output pacing');
  State:=Default(TSenderEncoderPacingState);
  Feed(100,600,5000,100,0,True);
  Feed(200,1200,10000,180,0,True);
  Check(State.OutputIntervalMilliseconds=0,
    'Asynchronous encoder latency without native drops imposed an output floor');
  State:=Default(TSenderEncoderPacingState);
  Feed(100,600,5000,100,0,True);
  S:=Sample(200,1,10000,6,0);S.FramesEncoded:=200;S.EncoderCallMilliseconds:=1200;
  Interval:=ObserveSenderEncoderPacing(State,S,10000,0,20,950,False,17,180,True,True);
  Check((State.OutputIntervalMilliseconds=0) and (Interval>=34),
    'CPU pacing was compounded into learned hardware capacity');
  Feed(300,1800,15000,260,20,True);
  Check((Interval>=26) and (Interval<34),
    'Recovered CPU safety floor became permanent hardware pacing');
  WriteLn('Actual output pacing: native drops, idle, bounded probe, all-drop, resets and async buffering: OK');
end;
function Sample(ACount, AGeneration, ATick, ACall, AQueue: QWord): TLatestFrameVideoEncoderStatistics;
begin
  Result := Default(TLatestFrameVideoEncoderStatistics);
  Result.CumulativeFramesEncoded := ACount;
  Result.Generation := AGeneration;
  Result.LastEncoderCompletionTick := ATick;
  Result.LastEncoderCallMilliseconds := ACall;
  Result.LastQueueAgeMilliseconds := AQueue;
end;
procedure CheckIsolatedAndRepeated;
var State: TSenderBitratePressureState; S: TLatestFrameVideoEncoderStatistics;
  Level: TVideoCongestionLevel; I: Integer;
begin
  State := Default(TSenderBitratePressureState);
  S := Sample(1,1,5000,1016,0);
  Check(LocalSenderCongestionLevel(S,0,5000,0,7)=vclSevere,'Raw pacing lost prompt slowdown');
  Check(ObserveSenderBitratePressure(State,S,0,5000,0,7)=vclClear,'Isolated slow call cut bitrate');
  Check(State.Reason=sbprTransient,'Isolated cost lacks diagnostic reason');
  for I := 2 to 13 do
    Check(ObserveSenderBitratePressure(State,S,1,I*5000,0,7)=vclClear,'Idle reused prior cost');
  S := Sample(2,1,70000,16,1047);
  Check(ObserveSenderBitratePressure(State,S,1,70000,0,7)=vclClear,'Queue age alone cut bitrate');
  S := Sample(3,1,75000,600,0);
  Check(ObserveSenderBitratePressure(State,S,2,75000,0,7)=vclClear,'Queue age charged as confirmed encoder cost');
  S := Sample(4,1,76000,600,0);
  Check(ObserveSenderBitratePressure(State,S,3,76000,0,7)=vclSevere,'Repeated new severe call cost was ignored');
  Check(State.Reason=sbprPersistent,'Persistent pressure lacks diagnostic reason');
  S := Sample(5,1,80000,16,0);
  Check(ObserveSenderBitratePressure(State,S,4,80000,0,7)=vclClear,'Healthy frame did not clear pressure');
  S := Sample(6,1,85000,700,0);
  Check(ObserveSenderBitratePressure(State,S,5,85000,0,7)=vclClear,'Healthy gap did not reset confirmation');
  S := Sample(7,2,90000,700,0);
  Check(ObserveSenderBitratePressure(State,S,6,90000,0,7)=vclClear,'Rebuild inherited old cost confirmation');
  S := Sample(8,2,100000,700,0);
  Check(ObserveSenderBitratePressure(State,S,7,100000,0,7)=vclClear,'Long observation gap bridged unrelated costs');
  S := Sample(9,2,99000,700,0);
  Check(ObserveSenderBitratePressure(State,S,8,99000,0,7)=vclClear,'Clock rollback kept confirmation');
  S := Sample(10,2,104000,235,0);
  Level := ObserveSenderBitratePressure(State,S,9,104000,0,7);
  Check(Level=vclElevated,'Mixed severe/elevated became falsely severe');
  S := Sample(11,2,109000,235,0);
  Check(ObserveSenderBitratePressure(State,S,10,109000,0,7)=vclElevated,'Repeated elevated cost lost');
  State := Default(TSenderBitratePressureState);
  S := Sample(1,1,5000,700,0);
  ObserveSenderBitratePressure(State,S,0,5000,0,7);
  Check(ObserveSenderBitratePressure(State,S,0,5001,0,7)=vclClear,'Same completion counted twice');
  State := Default(TSenderBitratePressureState);
  S := Sample(1,1,1,700,0);
  Check(ObserveSenderBitratePressure(State,S,0,10000,0,7)=vclClear,'Expired sample charged');
  S.LastEncoderCompletionTick := 20000;
  Check(ObserveSenderBitratePressure(State,S,0,10001,0,7)=vclClear,'Future sample charged');
end;
procedure CheckIndependentSignals;
var State: TSenderBitratePressureState; S: TLatestFrameVideoEncoderStatistics;
begin
  State := Default(TSenderBitratePressureState); S := Sample(0,1,0,0,0);
  Check(ObserveSenderBitratePressure(State,S,0,5000,0,950)=vclSevere,'High CPU delayed');
  Check(State.Reason=sbprCpu,'CPU reason lost');
  Check(ObserveSenderBitratePressure(State,S,0,10000,10,0)=vclClear,'Replacements alone cut bitrate');
  Check(LocalSenderCongestionLevel(S,0,10000,10,0)=vclSevere,'Replacement pacing lost');
  Check(ObserveSenderBitratePressure(State,S,0,15000,3,0)=vclClear,'Small replacement burst cut bitrate');
  S.EncoderCallInProgress := True; S.EncoderCallStartedTick := 19000;
  Check(LocalSenderCongestionLevel(S,0,20000,0,0)=vclSevere,'Running raw pacing delay lost');
  Check(ObserveSenderBitratePressure(State,S,0,20000,0,0)=vclClear,'One second in-flight spike cut bitrate');
  Check(ObserveSenderBitratePressure(State,S,0,21000,0,0)=vclSevere,'Two second running stall ignored');
  Check(State.Reason=sbprRunningStall,'Running stall reason lost');
  S.EncoderCallInProgress := False;
  Check(ObserveSenderBitratePressure(State,S,0,25000,0,0)=vclClear,'Stopped call kept stale pressure');
end;
procedure ReplayPhysical190;
var State: TSenderBitratePressureState; RawController, FilteredController: TVideoBitrateAdaptationController;
  Previous, Tick: QWord; RawRate, FilteredRate: Cardinal;
  procedure Feed(const S: TLatestFrameVideoEncoderStatistics; Drops, Replacements: QWord);
  var Raw, Filtered: TVideoCongestionLevel;
  begin
    Raw := LocalSenderCongestionLevel(S,Previous,Tick,Replacements,7);
    Filtered := ObserveSenderBitratePressure(State,S,Previous,Tick,Replacements,7);
    RawController.ObserveAt(VideoBitrateCongestionLevel(vclClear,Raw),Drops,False,Tick,RawRate);
    FilteredController.ObserveAt(VideoBitrateCongestionLevel(vclClear,Filtered),Drops,False,Tick,FilteredRate);
    Previous := S.CumulativeFramesEncoded;
  end;
var I: Integer;
begin
  State := Default(TSenderBitratePressureState); Previous := 0;
  RawController := TVideoBitrateAdaptationController.Create(8000000);
  FilteredController := TVideoBitrateAdaptationController.Create(8000000);
  try
    Tick := 5000; Feed(Sample(29,1,5000,16,0),7,6);
    Check(FilteredRate=6000000,'Real startup backpressure should still reduce bitrate');
    Tick := 10000; Feed(Sample(31,2,6100,78,1047),0,0);
    for I := 3 to 12 do begin Tick := I*5000; Feed(Sample(31,2,6100,78,1047),0,0); end;
    Tick := 65000; Feed(Sample(32,3,63000,344,31),0,0);
    for I := 14 to 18 do begin Tick := I*5000; Feed(Sample(32,3,63000,344,31),0,0); end;
    Tick := 95000; Feed(Sample(118,3,95000,16,0),0,0);
    Tick := 100000; Feed(Sample(220,3,100000,16,0),0,0);
    Tick := 135000; Feed(Sample(845,3,134000,16,0),0,0);
    Tick := 140000; Feed(Sample(846,3,138000,1016,0),0,0);
    for I := 29 to 33 do begin Tick := I*5000; Feed(Sample(846,3,138000,1016,0),0,0); end;
    Check(RawRate=3375000,'Replay does not reproduce the three recorded reductions');
    Check(FilteredRate=6000000,'Transient encoder costs still cause cascading reductions');
    WriteLn('0.3.190 event replay: raw target ',RawRate,', filtered target ',FilteredRate,
      '; startup drop protection retained: OK');
  finally FilteredController.Free; RawController.Free; end;
end;
procedure CheckControllerIntegration;
var State: TSenderBitratePressureState; S: TLatestFrameVideoEncoderStatistics;
  Controller: TVideoBitrateAdaptationController; Level: TVideoCongestionLevel;
  Rate: Cardinal; I: Integer;
begin
  State := Default(TSenderBitratePressureState);
  Controller := TVideoBitrateAdaptationController.Create(8000000);
  try
    for I := 1 to 2 do
    begin
      S := Sample(I,1,I*5000,700,0);
      Level := ObserveSenderBitratePressure(State,S,I-1,I*5000,0,0);
      Controller.ObserveAt(VideoBitrateCongestionLevel(vclClear,Level),0,False,I*5000,Rate);
    end;
    Check(Rate=6000000,'Sustained severe encoder overload no longer adapts');
    for I := 3 to 8 do
    begin
      S := Sample(I,1,I*5000,16,0);
      Level := ObserveSenderBitratePressure(State,S,I-1,I*5000,0,0);
      Controller.ObserveAt(Level,0,True,I*5000,Rate);
    end;
    Check(Rate=6800000,'Healthy active video cannot recover bitrate');
  finally Controller.Free; end;
  State := Default(TSenderBitratePressureState);
  Controller := TVideoBitrateAdaptationController.Create(8000000);
  try
    for I := 1 to 3 do
    begin
      S := Sample(I,1,I*5000,235,0);
      Level := ObserveSenderBitratePressure(State,S,I-1,I*5000,0,0);
      Controller.ObserveAt(Level,0,False,I*5000,Rate);
    end;
    Check(Rate=6000000,'Sustained elevated encoder overload no longer adapts');
  finally Controller.Free; end;
  Controller := TVideoBitrateAdaptationController.Create(8000000);
  try
    Check(Controller.ObserveAt(VideoBitrateCongestionLevel(vclSevere,vclClear),0,False,5000,Rate),
      'Network severe pressure was delayed by local confirmation');
    Check(Rate=6000000,'Wrong response to network backlog');
  finally Controller.Free; end;
  Controller := TVideoBitrateAdaptationController.Create(8000000);
  try
    Check(Controller.ObserveAt(vclClear,4,False,5000,Rate),'Transport drop burst was delayed');
  finally Controller.Free; end;
end;
procedure CheckInitialRefinement;
var S:TInitialVideoRefinementState;I:Integer;
begin
  S:=Default(TInitialVideoRefinementState);
  Check(not ObserveInitialVideoRefinement(S,100,0,100,True,True,True),
    'Initial refinement ran before a picture existed');
  Check(not ObserveInitialVideoRefinement(S,1000,1,1000,True,True,True),
    'Initial refinement ran before fresh receiver confirmation');
  for I:=1 to 5 do
    Check(not ObserveInitialVideoRefinement(S,1000+I*100,1,1000,True,True,True),
      'Rereading one feedback report armed initial refinement');
  Check(ObserveInitialVideoRefinement(S,2000,1,2000,True,True,True),
    'First static picture needed movement to refine');
  for I:=3 to 8 do
    Check(not ObserveInitialVideoRefinement(S,I*1000,4,I*1000,True,True,True),
      'Initial refinement repeated its bounded train');
  S:=Default(TInitialVideoRefinementState);
  ObserveInitialVideoRefinement(S,1000,1,1000,False,True,True);
  Check(not ObserveInitialVideoRefinement(S,2000,20,2000,False,True,True),
    'Initial refinement injected duplicates during motion');
  Check(not ObserveInitialVideoRefinement(S,3000,20,3000,True,False,True),
    'Initial refinement bypassed backpressure or encoder readiness');
  Check(not ObserveInitialVideoRefinement(S,4000,20,3000,True,True,False),
    'Unhealthy receiver permitted initial refinement');
  Check(not ObserveInitialVideoRefinement(S,5000,20,5000,True,True,True),
    'Unhealthy report did not reset confirmation');
  Check(ObserveInitialVideoRefinement(S,6000,20,6000,True,True,True),
    'Healthy initial refinement could not recover within deadline');
  S:=Default(TInitialVideoRefinementState);
  ObserveInitialVideoRefinement(S,1000,1,1000,True,True,True);
  Check(not ObserveInitialVideoRefinement(S,11000,1,11000,True,True,True) and S.Done,
    'Initial refinement survived ten-second expiry');
  S:=Default(TInitialVideoRefinementState);
  ObserveInitialVideoRefinement(S,1000,1,1000,True,True,True);
  Check(not ObserveInitialVideoRefinement(S,900,1,900,True,True,True) and S.Done,
    'Clock rollback retained initial refinement');
  WriteLn('Initial refinement: one static train, fresh distinct feedback, pressure/deadline: OK');
end;
procedure CheckStaticRecovery;
var S: TStaticVideoRecoveryState; Controller: TVideoBitrateAdaptationController;
  I: Integer; Rate: Cardinal; Allowed, Changed: Boolean;
begin
  S:=Default(TStaticVideoRecoveryState);
  Controller:=TVideoBitrateAdaptationController.Create(8000000);
  try
    Controller.ObserveAt(vclSevere,0,False,5000,Rate);
    Check(Rate=6000000,'Static recovery fixture must start reduced');
    ObserveStaticVideoRecovery(S,5000,13,4900,True,True);
    Check(not S.Armed,'Startup alone armed static recovery');
    ObserveStaticVideoRecovery(S,10000,113,9900,False,True);
    Check(S.Armed,'Real movement did not arm recovery');
    Allowed:=ObserveStaticVideoRecovery(S,15000,113,9900,True,True);
    Check(not Allowed,'First idle sample inherited active recovery streak');
    Controller.ObserveAt(vclClear,0,Allowed,15000,Rate);
    Allowed:=ObserveStaticVideoRecovery(S,20000,113,9900,True,True);
    Changed:=Controller.ObserveAt(vclClear,0,Allowed,20000,Rate,False,0,True);
    Check(Changed and (Rate=6800000),
      'Two healthy idle windows must refine before20s cooldown or six extra samples');
    ConsumeStaticVideoRecovery(S);
    for I:=5 to 30 do
      Check(not ObserveStaticVideoRecovery(S,I*5000,116,9900,True,True),
        'Refinement inputs or static silence rearmed recovery');
    Check(not ObserveStaticVideoRecovery(S,155000,216,9900,True,True),
      'Late duplicate output during idle rearmed refinement');
    ObserveStaticVideoRecovery(S,156000,316,155000,False,True);
    Check(S.Armed,'New movement cannot rearm after previous refinement');
    Check(not ObserveStaticVideoRecovery(S,160000,316,155000,True,False),
      'Congestion/missing feedback permitted static recovery');
    Check(not ObserveStaticVideoRecovery(S,165000,316,155000,True,True),
      'Unhealthy sample did not break idle streak');
    Check(ObserveStaticVideoRecovery(S,170000,316,155000,True,True),
      'Healthy idle did not become eligible again');
    Check(not ObserveStaticVideoRecovery(S,190000,316,155000,True,True) and not S.Armed,
      'Observation gap retained old motion');
    ObserveStaticVideoRecovery(S,195000,416,194000,False,True);
    Check(not ObserveStaticVideoRecovery(S,194000,416,193000,True,True) and not S.Armed,
      'Clock rollback retained recovery opportunity');
  finally Controller.Free; end;
  WriteLn('Static recovery: one step after confirmed idle, bounded rearming and pressure: OK');
end;
begin
  try
    CheckIsolatedAndRepeated; CheckIndependentSignals; CheckStaticRecovery; CheckInitialRefinement;
    CheckMeasuredEncoderPacing; CheckActualOutputPacing;
    ReplayPhysical190; CheckControllerIntegration;
    WriteLn('LetsAssist sender bitrate pressure tests: ',Passed,' checks OK');
  except on E: Exception do begin WriteLn(E.Message); Halt(1); end; end;
end.
