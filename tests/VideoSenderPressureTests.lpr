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
  Check(ObserveSenderBitratePressure(State,S,1,70000,0,7)=vclClear,'One queued frame after idle cut bitrate');
  S := Sample(3,1,75000,600,0);
  Check(ObserveSenderBitratePressure(State,S,2,75000,0,7)=vclSevere,'Repeated new severe cost was ignored');
  Check(State.Reason=sbprPersistent,'Persistent pressure lacks diagnostic reason');
  S := Sample(4,1,80000,16,0);
  Check(ObserveSenderBitratePressure(State,S,3,80000,0,7)=vclClear,'Healthy frame did not clear pressure');
  S := Sample(5,1,85000,700,0);
  Check(ObserveSenderBitratePressure(State,S,4,85000,0,7)=vclClear,'Healthy gap did not reset confirmation');
  S := Sample(6,2,90000,700,0);
  Check(ObserveSenderBitratePressure(State,S,5,90000,0,7)=vclClear,'Rebuild inherited old cost confirmation');
  S := Sample(7,2,100000,700,0);
  Check(ObserveSenderBitratePressure(State,S,6,100000,0,7)=vclClear,'Long observation gap bridged unrelated costs');
  S := Sample(8,2,99000,700,0);
  Check(ObserveSenderBitratePressure(State,S,7,99000,0,7)=vclClear,'Clock rollback kept confirmation');
  S := Sample(9,2,104000,235,0);
  Level := ObserveSenderBitratePressure(State,S,8,104000,0,7);
  Check(Level=vclElevated,'Mixed severe/elevated became falsely severe');
  S := Sample(10,2,109000,235,0);
  Check(ObserveSenderBitratePressure(State,S,9,109000,0,7)=vclElevated,'Repeated elevated cost lost');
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
    for I:=4 to 9 do
    begin
      Allowed:=ObserveStaticVideoRecovery(S,I*5000,113,9900,True,True);
      Changed:=Controller.ObserveAt(vclClear,0,Allowed,I*5000,Rate);
      if I<9 then Check(not Changed,'Idle recovery skipped healthy-sample confirmation');
    end;
    Check(Changed and (Rate=6800000),'Static recovery did not take one bounded step');
    ConsumeStaticVideoRecovery(S);
    for I:=10 to 30 do
      Check(not ObserveStaticVideoRecovery(S,I*5000,116,9900,True,True),
        'Refinement inputs or static silence rearmed recovery');
    ObserveStaticVideoRecovery(S,155000,216,154000,False,True);
    Check(S.Armed,'New movement cannot rearm after previous refinement');
    Check(not ObserveStaticVideoRecovery(S,160000,216,154000,True,False),
      'Congestion/missing feedback permitted static recovery');
    Check(not ObserveStaticVideoRecovery(S,165000,216,154000,True,True),
      'Unhealthy sample did not break idle streak');
    Check(ObserveStaticVideoRecovery(S,170000,216,154000,True,True),
      'Healthy idle did not become eligible again');
    Check(not ObserveStaticVideoRecovery(S,190000,216,154000,True,True) and not S.Armed,
      'Observation gap retained old motion');
    ObserveStaticVideoRecovery(S,195000,316,194000,False,True);
    Check(not ObserveStaticVideoRecovery(S,194000,316,193000,True,True) and not S.Armed,
      'Clock rollback retained recovery opportunity');
  finally Controller.Free; end;
  WriteLn('Static recovery: one step after confirmed idle, bounded rearming and pressure: OK');
end;
begin
  try
    CheckIsolatedAndRepeated; CheckIndependentSignals; CheckStaticRecovery;
    ReplayPhysical190; CheckControllerIntegration;
    WriteLn('LetsAssist sender bitrate pressure tests: ',Passed,' checks OK');
  except on E: Exception do begin WriteLn(E.Message); Halt(1); end; end;
end.
