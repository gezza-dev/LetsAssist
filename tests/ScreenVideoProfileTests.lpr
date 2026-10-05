program ScreenVideoProfileTests;
{$mode objfpc}{$H+}
uses SysUtils,LetsAssistScreenSender,LetsAssistVideoEncodingPipeline,LetsAssistVideoEncoderIntf;
var Profile:TVideoProfileConfiguration;P:TVideoQualityProfile;
const Active:array[TVideoQualityProfile] of Cardinal=(60,30,12);
      Idle:array[TVideoQualityProfile] of Cardinal=(10,8,5);
      Rate:array[TVideoQualityProfile] of Cardinal=(8000000,5000000,2000000);
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
begin
 for P:=Low(P) to High(P) do begin
  Profile:=ScreenVideoProfileConfiguration(P);
  Check(Profile.FramesPerSecond=Active[P],'Wrong profile active FPS');
  Check(Profile.IdleFramesPerSecond=Idle[P],'Wrong profile idle FPS');
  Check(Profile.TargetBitrateBitsPerSecond=Rate[P],'Wrong profile bitrate ceiling');
  Check(Profile.FramesPerSecond>=Profile.IdleFramesPerSecond,'Invalid idle pacing');
 end;
 WriteLn('PASS production shared profiles: Quality 60/8M, Balanced 30/5M, Data saver 12/2M; idle 10/8/5');
end.
