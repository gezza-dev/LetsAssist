program NetBirdProvisionTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes, SysUtils, SyncObjs, fpjson,
  jsonparser, LetsAssistHttpIntf, LetsAssistNetBirdApi, LetsAssistNetBirdTasks,
  LetsAssistOverlaySession;
type
  TFixtureHttp = class(TInterfacedObject, IHttpClient)
    Calls, Deletes: TStringList;
    Session:TOverlaySession;
    FailAt, CancelAt, PauseAt, MissingSecretAt: Integer;
    CancelledValue, RejectDelete: Boolean;
    Entered, Resume: TEvent;
    procedure WithdrawSession;
    constructor Create;
    destructor Destroy; override;
    function Send(const Method, URL, Headers: string; const Body: UTF8String;
      out Response: UTF8String): Integer;
    function LastError: string;
    function Cancelled: Boolean;
  end;
  TResumeRequest=class(TThread)
    Wake:TEvent;
    constructor Create(Event:TEvent);
    procedure Execute;override;
  end;
var LiveFixtures:LongInt;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
constructor TResumeRequest.Create(Event:TEvent);
begin Wake:=Event;inherited Create(False);end;
procedure TResumeRequest.Execute;
begin Sleep(40);Wake.SetEvent;end;
procedure TFixtureHttp.WithdrawSession;
var Detail:string;
begin
  Check((Session.Network=nil) and (Session.Mint=nil),'Cleanup ran before worker/network stopped');
  Check(DisposeOfSessionKeys(Self,'https://management.invalid','fixture-token',
    Session.Keys,Detail),'Session cleanup failed: '+Detail);
end;
constructor TFixtureHttp.Create;
begin
  inherited Create;InterlockedIncrement(LiveFixtures);
  Calls:=TStringList.Create;Deletes:=TStringList.Create;
  Entered:=TEvent.Create(nil,True,False,'');Resume:=TEvent.Create(nil,True,False,'');
end;
destructor TFixtureHttp.Destroy;
begin
  Calls.Free;Deletes.Free;Entered.Free;Resume.Free;
  InterlockedDecrement(LiveFixtures);inherited Destroy;
end;
function TFixtureHttp.Cancelled:Boolean;
begin Result:=CancelledValue;end;
function TFixtureHttp.LastError:string;
begin Result:='fixture failure';end;
function TFixtureHttp.Send(const Method,URL,Headers:string;const Body:UTF8String;
  out Response:UTF8String):Integer;
var N:Integer;D:TJSONData;Group,Role:string;
begin
  Check(Pos('https://management.invalid/api/',URL)=1,'Unexpected API destination');
  Response:='';
  if Method='DELETE' then begin
    Deletes.Add(URL);
    if RejectDelete and (Deletes.Count=1) then Exit(500);
    Exit(204);
  end;
  Calls.Add(Method+' '+URL);N:=Calls.Count;
  if N=PauseAt then begin
    Entered.SetEvent;
    Check(Resume.WaitFor(3000)=wrSignaled,'Fixture pause timed out');
  end;
  if N=CancelAt then CancelledValue:=True;
  if N=FailAt then Exit(500);
  case N of
    1,2: begin
      Check((Method='GET') and (Pos('/api/groups',URL)>0),'Groups must be resolved first');
      Response:='[{"id":"tech","name":"letsassist-technicians"},'+
        '{"id":"guest","name":"letsassist-assisted"}]';
    end;
    3: begin
      Check((Method='GET') and (Pos('/api/policies',URL)>0),'Policy lookup order');
      Response:='[]';
    end;
    4: begin
      Check((Method='POST') and (Pos('/api/policies',URL)>0),'Policy must precede keys');
      D:=GetJSON(Body);
      try
        Check(D.FindPath('rules').Items[0].FindPath('sources').Items[0].AsString='tech','Policy source');
        Check(D.FindPath('rules').Items[0].FindPath('destinations').Items[0].AsString='guest','Policy destination');
        Check(not D.FindPath('rules').Items[0].FindPath('bidirectional').AsBoolean,'Policy must be one-way');
      finally D.Free;end;
      Response:='{"id":"policy"}';
    end;
    5,6: begin
      Check((Method='POST') and (Pos('/api/setup-keys',URL)>0),'Key request order');
      if N=5 then begin Group:='tech';Role:='tecnico';end
      else begin Group:='guest';Role:='assistito';end;
      D:=GetJSON(Body);
      try
        Check(D.FindPath('name').AsString='LetsAssist fixture ('+Role+')','Windows key naming');
        Check(D.FindPath('type').AsString='one-off','Reusable key created');
        Check(D.FindPath('usage_limit').AsInteger=1,'Key usage limit');
        Check(D.FindPath('ephemeral').AsBoolean,'Key must be ephemeral');
        Check(D.FindPath('expires_in').AsInteger=SESSION_KEY_LIFETIME_SECONDS,'Key lifetime');
        Check(D.FindPath('auto_groups').Items[0].AsString=Group,'Key group');
      finally D.Free;end;
      if N=MissingSecretAt then Response:='{"id":"key-'+Group+'"}'
      else Response:='{"id":"key-'+Group+'","key":"fixture-'+Group+'-secret"}';
    end;
    7: begin
      Check((Method='GET') and (Pos('/api/policies',URL)>0),'Open-access check order');
      Response:='[{"name":"Default","enabled":true,"rules":[{"enabled":true,'+
        '"action":"accept","sources":[{"name":"All"}],"destinations":[{"name":"All"}]}]}]';
    end;
  else raise Exception.Create('Unexpected provisioning request');end;
  Result:=200;
end;

procedure RunCase(UseTask:Boolean;FailAt,CancelAt,MissingSecretAt:Integer);
var F:TFixtureHttp;HTTP:IHttpClient;Keys:TSessionKeys;Failure,Notice,Detail:string;
  Task:TNetBirdMintTask;Success:Boolean;State:TNetBirdTaskState;ExpectedCount:Integer;
begin
  F:=TFixtureHttp.Create;HTTP:=F;Task:=nil;
  try
    F.FailAt:=FailAt;F.MissingSecretAt:=MissingSecretAt;
    if UseTask then begin
      F.PauseAt:=CancelAt;
      Task:=TNetBirdMintTask.Create(HTTP,'https://management.invalid','fixture-token','LetsAssist fixture');
      if CancelAt>0 then begin
        Check(F.Entered.WaitFor(3000)=wrSignaled,'Worker did not reach cancellable request');
        Check(Task.Outcome(Keys,Failure,Notice)=ntPending,'Worker published keys before completion');
        Check(Keys.TechnicianKey='','Pending result exposed a key');
        Task.Terminate;F.Resume.SetEvent;
      end;
      Task.WaitFor;State:=Task.Outcome(Keys,Failure,Notice);Success:=State=ntDone;
      FreeAndNil(Task);
    end else begin
      F.CancelAt:=CancelAt;
      Success:=MintSessionKeys(HTTP,'https://management.invalid','fixture-token',
        'LetsAssist fixture',Keys,Failure,Notice,@F.Cancelled);
    end;
    if (FailAt=0) and (CancelAt=0) and (MissingSecretAt=0) then begin
      Check(Success and (F.Calls.Count=7),'Full provisioning failed: '+Failure);
      Check((Keys.TechnicianKey='fixture-tech-secret') and
        (Keys.AssistedKey='fixture-guest-secret'),'Complete key pair missing');
      Check(Pos('account rule "Default"',Notice)>0,'Windows open-access notice was lost');
    end else begin
      Check(not Success and (Failure<>''),'Failure/cancellation was accepted');
      Check((Keys.TechnicianKey='') and (Keys.AssistedKey=''),'Partial secret escaped');
      if FailAt>0 then Check(F.Calls.Count=FailAt,'Requests continued after error');
      if CancelAt>0 then Check(F.Calls.Count=CancelAt,'Requests continued after cancel');
      if MissingSecretAt>0 then Check(F.Calls.Count=MissingSecretAt,'Malformed key accepted');
    end;
    ExpectedCount:=0;
    if Keys.AssistedKeyId<>'' then Inc(ExpectedCount);
    if Keys.TechnicianKeyId<>'' then Inc(ExpectedCount);
    if (CancelAt=5) or (FailAt=6) then
      Check((Keys.TechnicianKeyId='key-tech') and (Keys.AssistedKeyId=''),'Partial key ID lost');
    if MissingSecretAt=6 then Check(ExpectedCount=2,'Created key with missing secret cannot be cleaned');
    Check(DisposeOfSessionKeys(HTTP,'https://management.invalid','fixture-token',Keys,Detail),'Cleanup failed');
    Check(F.Deletes.Count=ExpectedCount,'Wrong number of keys removed');
    if ExpectedCount=2 then begin
      Check(Pos('key-guest',F.Deletes[0])>0,'Assisted key must be removed first');
      F.Deletes.Clear;F.RejectDelete:=True;
      Check(not DisposeOfSessionKeys(HTTP,'https://management.invalid','fixture-token',Keys,Detail),
        'Deletion error was ignored');
      Check(F.Deletes.Count=2,'Failure deleting first key prevented second cleanup');
    end;
  finally
    F.Resume.SetEvent;Task.Free;HTTP:=nil;
  end;
  Check(LiveFixtures=0,'API or worker leaked its HTTP client');
end;
procedure RunStopDuringMint(PartialFailure:Boolean);
var F:TFixtureHttp;HTTP:IHttpClient;Session:TOverlaySession;Release:TResumeRequest;
    Detail:string;Started:QWord;
begin
  F:=TFixtureHttp.Create;HTTP:=F;Release:=nil;
  Session:=TOverlaySession.Create(@F.WithdrawSession);F.Session:=Session;
  try
    F.PauseAt:=5;
    if PartialFailure then F.FailAt:=6;
    Session.Mint:=TNetBirdMintTask.Create(HTTP,'https://management.invalid',
      'fixture-token','LetsAssist fixture');
    Check(F.Entered.WaitFor(3000)=wrSignaled,'Mint did not reach in-flight request');
    Release:=TResumeRequest.Create(F.Resume);Started:=GetTickCount64;
    Session.Stop(Detail);
    Check((Detail='') and (GetTickCount64-Started>=30),'Stop failed to join the in-flight mint');
    if PartialFailure then Check(F.Deletes.Count=1,'Partial mint ID not withdrawn')
    else Check(F.Deletes.Count=2,'Late minted pair not withdrawn');
    Check((Session.Mint=nil) and (Session.Keys.TechnicianKey='') and
      (Session.Keys.AssistedKeyId=''),'Mint retained after stop');
    Session.Stop(Detail);
    if PartialFailure then Check(F.Deletes.Count=1,'Partial cleanup repeated')
    else Check(F.Deletes.Count=2,'Cleanup repeated');
  finally
    F.Resume.SetEvent;
    if Assigned(Release) then begin Release.WaitFor;Release.Free;end;
    Session.Free;HTTP:=nil;
  end;
  Check(LiveFixtures=0,'Stop retained HTTP transport');
end;
var UseTask:Boolean;
begin
  for UseTask:=False to True do begin
    RunCase(UseTask,0,0,0);
    RunCase(UseTask,2,0,0);
    RunCase(UseTask,6,0,0);
    RunCase(UseTask,0,5,0);
    RunCase(UseTask,0,6,0);
    RunCase(UseTask,0,0,6);
  end;
  RunStopDuringMint(False);RunStopDuringMint(True);
  WriteLn('PASS: shared teardown waits for in-flight mint and withdraws complete/partial late keys exactly once');
  WriteLn('PASS: shared NetBird provisioning and Windows task, policy/key invariants, partial failure, cancellation and cleanup');
end.
