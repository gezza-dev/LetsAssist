program InternetBootstrapTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils,LetsAssistInternetBootstrap,
  LetsAssistOverlaySession,LetsAssistNetBirdTasks,LetsAssistHttpIntf,LetsAssistNetworkCredential;
type
  TFixture=class(TInterfacedObject,IHttpClient)
    Calls,SendCount,JoinCount,WithdrawCount,FailAt:Integer;
    SendFails,JoinFails,SendRaises,JoinRaises:Boolean;
    Overlay:TOverlaySession;
    function Send(const Method,URL,Headers:string;const Body:UTF8String;out Response:UTF8String):Integer;
    function LastError:string;
    function Cancelled:Boolean;
    function SendCredential(const Credential:TNetworkCredential):Boolean;
    function Join(const Key,Management:string;Persistent:Boolean):Boolean;
    procedure Withdraw;
  end;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
function TFixture.Send(const Method,URL,Headers:string;const Body:UTF8String;out Response:UTF8String):Integer;
begin
  Inc(Calls);Response:='';if Calls=FailAt then Exit(500);
  case Calls of
    1,2:Response:='[{"id":"tech","name":"letsassist-technicians"},{"id":"guest","name":"letsassist-assisted"}]';
    3,7:Response:='[]';
    4:Response:='{"id":"policy"}';
    5:Response:='{"id":"key-tech","key":"fixture-tech"}';
    6:Response:='{"id":"key-guest","key":"fixture-guest"}';
  else raise Exception.Create('Unexpected HTTP request');end;
  Result:=200;
end;
function TFixture.LastError:string;begin Result:='fixture HTTP failure';end;
function TFixture.Cancelled:Boolean;begin Result:=False;end;
function TFixture.SendCredential(const Credential:TNetworkCredential):Boolean;
begin
  Inc(SendCount);Check(JoinCount=0,'Joined before sending credential');
  Check((Credential.SetupKey='fixture-guest') and (Credential.ManagementUrl='https://management.invalid'),'Wrong peer credential');
  if SendRaises then raise Exception.Create('fixture send exception');
  Result:=not SendFails;
end;
function TFixture.Join(const Key,Management:string;Persistent:Boolean):Boolean;
begin
  Check(not Persistent,'Token join must be ephemeral');
  Inc(JoinCount);Check(SendCount=1,'Credential not sent exactly once');
  Check((Key='fixture-tech') and (Management='https://management.invalid'),'Wrong local credential');
  Check(Overlay.Keys.AssistedKey='','Peer secret retained through join');
  if JoinRaises then raise Exception.Create('fixture join exception');
  Result:=not JoinFails;
end;
procedure TFixture.Withdraw;
begin
  Inc(WithdrawCount);Check(Overlay.Mint=nil,'Cleanup before worker stopped');
  Check(Overlay.Keys.TechnicianKeyId='key-tech','Lost partial key ID');
end;
procedure RunCase(Mode:Integer);
var F:TFixture;HTTP:IHttpClient;B:TInternetBootstrap;S:TOverlaySession;
  State:TNetBirdTaskState;Failure,Notice:string;Deadline:QWord;
begin
  F:=TFixture.Create;HTTP:=F;S:=TOverlaySession.Create(@F.Withdraw,nil);F.Overlay:=S;
  B:=TInternetBootstrap.Create(S,@F.SendCredential,@F.Join);
  try
    F.SendFails:=Mode=1;F.JoinFails:=Mode=2;F.SendRaises:=Mode=3;F.JoinRaises:=Mode=4;
    if Mode=5 then F.FailAt:=6;
    Check(not B.BeginMint(HTTP,'https://management.invalid','','LetsAssist fixture'),'Empty PAT accepted');
    Check(B.BeginMint(HTTP,'https://management.invalid','fixture-token','LetsAssist fixture'),'Mint refused');
    Check(not B.BeginMint(HTTP,'https://management.invalid','fixture-token','LetsAssist fixture'),'Duplicate mint');
    if Mode=6 then S.DialStarted; { LAN fallback while mint is pending. }
    Deadline:=GetTickCount64+5000;
    repeat State:=B.Collect(Failure,Notice);if State=ntPending then Sleep(1);
    until (State<>ntPending) or (GetTickCount64>=Deadline);
    if Mode=0 then Check((State=ntDone) and S.Expected,'Successful bootstrap failed: '+Failure)
    else Check((State=ntFailed) and not S.Expected and (Failure<>''),'Failure was not propagated');
    Check(S.Mint=nil,'Completed worker retained');
    if Mode<>5 then Check((S.Keys.AssistedKey='') and (S.Keys.TechnicianKey=''),'Secrets retained after callbacks');
    Check((F.JoinCount=Ord(Mode in [0,2,4])) and (F.SendCount=Ord(not (Mode in [5,6]))),'Unexpected callbacks');
    if Mode=3 then Check(Failure='fixture send exception','Original send error lost');
    if Mode=4 then Check(Failure='fixture join exception','Original join error lost');
    Check(B.Collect(Failure,Notice)=ntPending,'Result delivered twice');
    S.Stop(Failure);S.Stop(Failure);Check(F.WithdrawCount=1,'Missing or duplicate key withdrawal');
    Check(S.Keys.TechnicianKey='','Cleanup retained partial secret');
    WriteLn('PASS Internet bootstrap scenario ',Mode);
  finally B.Free;S.Free;HTTP:=nil;end;
end;
procedure TestSelection;
var C:TInternetConfig;
begin
  C:=SelectInternetCredential(True,True,'server','PAT','key');
  Check((C.Kind=icToken) and (C.Secret='PAT') and (C.ManagementURL='server'),'Explicit PAT choice');
  C:=SelectInternetCredential(True,False,'server','PAT','key');
  Check((C.Kind=icSetupKey) and (C.Secret='key'),'Explicit Setup Key choice');
  C:=SelectInternetCredential(True,True,'server','','key');
  Check((C.Kind=icNone) and (C.Secret=''),'Empty PAT switched silently to Setup Key');
  C:=SelectInternetCredential(True,False,'server','PAT','  ');
  Check((C.Kind=icNone) and (C.Secret=''),'Empty Setup Key switched silently to PAT');
  C:=SelectInternetCredential(False,True,'server','PAT','key');
  Check((C.Kind=icNone) and (C.Secret=''),'Missing settings used stale credentials');
  WriteLn('PASS explicit credential choice and missing/empty selection');
end;
var I:Integer;
begin TestSelection;for I:=0 to 6 do RunCase(I);end.
