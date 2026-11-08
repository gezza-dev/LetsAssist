program SessionCodecSelectionTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistProtocol, LetsAssistSessionCodecSelection;
type
 THarness=class
   LastMessage:UTF8String;Applied,Changed:TVideoCodecProfile;Revision,Completed:Cardinal;
   Reject:Boolean;ErrorText:string;
   function Send(const Text:UTF8String):Boolean;
   procedure Apply(Profile:TVideoCodecProfile;Id:Cardinal);
   function Query(out Id:Cardinal;out Error:string):Boolean;
   procedure Change(Profile:TVideoCodecProfile);
 end;
function THarness.Send(const Text:UTF8String):Boolean;begin LastMessage:=Text;Result:=True;end;
procedure THarness.Apply(Profile:TVideoCodecProfile;Id:Cardinal);
begin if Reject then raise Exception.Create('fixture unavailable');Applied:=Profile;Revision:=Id;end;
function THarness.Query(out Id:Cardinal;out Error:string):Boolean;
begin Id:=Completed;Error:=ErrorText;Result:=(Id<>0) or (Error<>'');end;
procedure THarness.Change(Profile:TVideoCodecProfile);begin Changed:=Profile;end;
procedure Check(Value:Boolean;const Text:string);begin if not Value then raise Exception.Create(Text);end;
procedure BackendRetry(Hardware,Software:TVideoCodecProfile);
var H:THarness;A,R:TSessionCodecSelection;Profiles:TVideoCodecProfiles;Text:UTF8String;
begin
 H:=THarness.Create;Profiles:=[Hardware,Software];
 A:=TSessionCodecSelection.Create(@H.Send,nil,nil,@H.Change,nil);
 R:=TSessionCodecSelection.Create(@H.Send,@H.Apply,@H.Query,@H.Change,nil);
 try
  A.Synchronize(True,False,Profiles,Hardware);R.Synchronize(True,True,Profiles,Hardware);
  R.ReportBackend(Software);A.Receive(H.LastMessage,1);
  Check(A.BackendProfile=Software,'Fallback profile must show actual software');
  Check(not A.Request(Software,2),'Already active software must not reopen');
  Check(A.Request(Hardware,3),'Explicit hardware retry after automatic fallback');
  Text:=H.LastMessage;R.Receive(Text,4);
  Check(R.Pending and (H.Applied=Hardware),'Receiver acknowledged failed hardware without reopening');
  A.Receive('backend:2:'+UTF8String(IntToStr(Ord(Software))),5);
  Check(A.Pending,'Backend report must not complete pending selection');
  H.Completed:=H.Revision;R.Poll(6);A.Receive(H.LastMessage,7);
  Check(not A.Pending and (A.BackendProfile=Hardware),'Retry must commit only at encoded IDR');
  R.ReportBackend(Software);A.Receive(H.LastMessage,8);
  Check(A.BackendProfile=Software,'Repeated hardware failure not reported');
 finally R.Free;A.Free;H.Free;end;
end;
procedure BackendChain;
var H:THarness;A,R:TSessionCodecSelection;Profiles:TVideoCodecProfiles;
begin
 H:=THarness.Create;Profiles:=[vcpHevcHardware,vcpH264Hardware,vcpH264Software];
 A:=TSessionCodecSelection.Create(@H.Send,nil,nil,@H.Change,nil);
 R:=TSessionCodecSelection.Create(@H.Send,@H.Apply,@H.Query,@H.Change,nil);
 try
  A.Synchronize(True,False,Profiles,vcpHevcHardware);R.Synchronize(True,True,Profiles,vcpHevcHardware);
  R.ReportBackend(vcpH264Hardware);A.Receive(H.LastMessage,1);
  Check((A.BackendProfile=vcpH264Hardware) and (H.Changed=vcpH264Hardware),'HEVC -> H264 hardware status');
  R.ReportBackend(vcpH264Software);A.Receive(H.LastMessage,2);
  Check((A.BackendProfile=vcpH264Software) and (H.Changed=vcpH264Software),'H264 hardware -> x264 status');
  A.Receive(EncodeCodecCommand(ccBackend,100,vcpHevcHardware),3);
  Check(A.BackendProfile=vcpH264Software,'Backend report undid a fallback without a request');
 finally A.Free;R.Free;H.Free;end;
end;
var H:THarness;A,R:TSessionCodecSelection;Caps,Peer:TSessionCapabilities;Cmd:TCodecCommand;
 Id:Cardinal;P,DecodedP:TVideoCodecProfile;Profiles:TVideoCodecProfiles;Text:UTF8String;
begin
 try
  BackendChain;BackendRetry(vcpH264Hardware,vcpH264Software);BackendRetry(vcpHevcHardware,vcpH264Software);
  Check(EncoderNameCodecProfile('FFmpeg h264_videotoolbox (automatic fallback: failed hevc)')=vcpH264Hardware,'History must not mislabel active codec');
  Check(EncoderNameCodecProfile('FFmpeg libx264 software (automatic fallback: hevc failure)')=vcpH264Software,'x264 fallback classifier');
  Check(PreferH264OnWindows(6,7601),'Windows 7 prefers H264');
  Check(PreferH264OnWindows(6,9600),'Windows 8.1 prefers H264');
  Check(PreferH264OnWindows(10,19045),'Windows 10 prefers H264');
  Check(PreferH264OnWindows(10,21999),'Before Windows 11 boundary');
  Check(not PreferH264OnWindows(10,22000),'Windows 11 boundary');
  Check(not PreferH264OnWindows(10,26100),'Windows 11 current build');
  Check(not PreferH264OnWindows(11,1),'Future kernel version');
  Profiles:=[vcpH264Hardware,vcpH264Software,vcpHevcHardware];
  Caps:=LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION or CodecProfileCapabilities(Profiles);
  Peer:=Caps;
  Check(NegotiateVideoCodec(Caps,Peer)=nvcHevc,'Default without conservative peer');
  Check(NegotiateVideoCodec(Caps or LETSASSIST_CAPABILITY_VIDEO_PREFER_H264,Peer)=nvcH264,'Local Intel/Windows10 preference');
  Check(NegotiateVideoCodec(Caps,Peer or LETSASSIST_CAPABILITY_VIDEO_PREFER_H264)=nvcH264,'Remote Intel/Windows10 preference');
  Check(SessionCodecProfiles(Caps,Peer)=Profiles,'Catalog intersection');
  Check(DefaultCodecProfile(Caps,Peer)=vcpHevcHardware,'HEVC hardware is the normal initial profile');
  Check(DefaultCodecProfile(Caps,Peer and not LETSASSIST_CAPABILITY_HEVC_HARDWARE)=vcpH264Hardware,
    'Without shared HEVC hardware use H264 hardware');
  Check(DefaultCodecProfile(Caps,LETSASSIST_CAPABILITY_VIDEO_CODEC_H264)=vcpNone,'Legacy peer has no selection menu');
  Check(not (vcpHevcSoftware in SessionCodecProfiles(Caps or LETSASSIST_CAPABILITY_HEVC_SOFTWARE,
    Peer or LETSASSIST_CAPABILITY_HEVC_SOFTWARE)),'HEVC software encoder exposed by decode capability');
  Check(DefaultCodecProfile(Caps,LETSASSIST_CAPABILITY_VIDEO_CODEC_SELECTION or LETSASSIST_CAPABILITY_H264_SOFTWARE)=vcpH264Software,'Only software available');
  Check(NegotiateVideoCodec(LETSASSIST_CAPABILITY_VIDEO_CODEC_H264,LETSASSIST_CAPABILITY_VIDEO_CODEC_H264 or LETSASSIST_CAPABILITY_VIDEO_CODEC_HEVC)=nvcH264,'Conservative legacy interoperability');
  for P:=vcpH264Hardware to vcpHevcSoftware do begin
   Text:=EncodeCodecCommand(ccRequest,High(Cardinal),P);
   Check(DecodeCodecCommand(Text,Cmd,Id,DecodedP) and (Cmd=ccRequest) and (Id=High(Cardinal)),'Command roundtrip');
  end;
  Check(not DecodeCodecCommand('request:0:1',Cmd,Id,P),'Zero revision');
  Check(not DecodeCodecCommand('request:4294967296:1',Cmd,Id,P),'Revision overflow');
  Check(not DecodeCodecCommand('request:-1:1',Cmd,Id,P),'Negative revision');
  Check(not DecodeCodecCommand('request:1:5',Cmd,Id,P),'Unknown profile');
  Check(not DecodeCodecCommand('request:1:1:extra',Cmd,Id,P),'Trailing fields');
  H:=THarness.Create;
  A:=TSessionCodecSelection.Create(@H.Send,nil,nil,@H.Change,nil);
  R:=TSessionCodecSelection.Create(@H.Send,@H.Apply,@H.Query,@H.Change,nil);
  try
   Check(not A.Request(vcpHevcHardware,1),'Inactive request');
   A.Synchronize(True,False,Profiles,vcpH264Hardware);R.Synchronize(True,True,Profiles,vcpH264Hardware);
   R.ReportBackend(vcpH264Software);Text:=H.LastMessage;
   Check(DecodeCodecCommand(Text,Cmd,Id,P) and (Cmd=ccBackend),'Backend status command');
   A.Receive(Text,90);Check(A.BackendProfile=vcpH264Software,'Actual software fallback not reported');
   A.Receive('backend:1:3',91);Check(A.BackendProfile=vcpH264Software,'Wrong codec/stale report accepted');
   Check(CodecMonitorName(nvcH264,A.BackendProfile)='H.264 sw','SW monitor suffix');
   Check(CodecMonitorName(nvcHevc,vcpHevcHardware)='H.265 hw','HW monitor suffix');
   A.Receive('backend:0:1',92);Check(A.BackendProfile=vcpH264Software,'Invalid revision accepted');
   Check(A.Request(vcpHevcHardware,100),'Manual HEVC overrides default');Text:=H.LastMessage;
   R.Receive(Text,101);Check(R.Pending and (H.Revision=1),'Receiver waits for encoded key frame');
   Check(not A.Request(vcpH264Software,102),'Pending selection serialized');
   R.Poll(110);Check(H.LastMessage=Text,'No premature acknowledgement');
   A.Receive('applied:2:3',110);Check(A.Pending,'Wrong transaction rejected');
   A.Receive('applied:1:1',110);Check(A.Pending,'Wrong codec rejected');
   H.Completed:=1;R.Poll(120);A.Receive(H.LastMessage,121);
   Check(not A.Pending and not R.Pending and (A.Selected=vcpHevcHardware),'Selection committed');
   Check(not A.Request(vcpHevcSoftware,130),'Unavailable software HEVC hidden/rejected');
   Check(A.Request(vcpH264Software,200),'Available software H264');
   R.Receive(H.LastMessage,201);H.ErrorText:='fixture failed';R.Poll(202);A.Receive(H.LastMessage,203);
   Check(not A.Pending and (A.Selected=vcpHevcHardware),'Failure does not commit selected item');
   H.ErrorText:='';H.Reject:=True;
   Check(A.Request(vcpH264Hardware,300),'Second request');R.Receive(H.LastMessage,301);A.Receive(H.LastMessage,302);
   Check(not A.Pending,'Immediate rejection');H.Reject:=False;
   Check(A.Request(vcpH264Hardware,400),'Third request');A.Poll(20000);
   Check(A.Pending,'Timeout cannot race/undo an ordered configuration already in flight');
   A.Synchronize(False,False,[],vcpNone);R.Synchronize(False,True,[],vcpNone);
   A.Receive('applied:4:1',20001);Check((A.Selected=vcpNone) and not A.Pending,'Late response after close');
   A.Synchronize(True,False,Profiles,vcpH264Hardware);
   Check(A.Request(vcpHevcHardware,21000),'Reconnect request');
   Check(DecodeCodecCommand(H.LastMessage,Cmd,Id,P) and (Id=5),'Revision does not repeat across reconnect');
   A.Receive('applied:1:3',21001);Check(A.Pending,'Prior session acknowledgement rejected');
  finally A.Free;R.Free;H.Free;end;
  WriteLn('PASS codec preference, catalog, manual override, confirmation, failures, bounds, reconnect and stale messages');
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
