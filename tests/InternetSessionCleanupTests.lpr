program InternetSessionCleanupTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils,SyncObjs,LetsAssistInternetSession,LetsAssistRendezvousIntf;
type TFixtureSession=class(TInternetSession)
  protected
    procedure LoadConfiguration(out Config:TInternetConfig);override;
    function CreateHTTP(Cleanup:Boolean):IRendezvousTransport;override;
    function PrepareState(Persistent:Boolean;out ConfigPath:string):string;override;
    procedure CleanupState;override;
end;
var Entered,ContinueGate:TEvent;CleanupCount,HTTPCount:LongInt;FailLoad,FailCleanup:Boolean;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail);end;
procedure TFixtureSession.LoadConfiguration(out Config:TInternetConfig);
begin
  Config.ManagementURL:='https://management.invalid';Config.Secret:='fixture-token';
  Entered.SetEvent;Check(ContinueGate.WaitFor(3000)=wrSignaled,'Test gate timeout');
  if FailLoad then raise Exception.Create('original configuration failure');
end;
function TFixtureSession.CreateHTTP(Cleanup:Boolean):IRendezvousTransport;
begin InterlockedIncrement(HTTPCount);Result:=nil;raise Exception.Create('Unexpected HTTP creation');end;
function TFixtureSession.PrepareState(Persistent:Boolean;out ConfigPath:string):string;
begin Result:='';raise Exception.Create('Unexpected state-file creation');end;
procedure TFixtureSession.CleanupState;
begin
  InterlockedIncrement(CleanupCount);
  if FailCleanup then raise Exception.Create('secondary cleanup failure');
end;
procedure RunCase(Mode:Integer);
var S:TFixtureSession;State:TInternetState;Detail,Path,Notice:string;Port:Word;
begin
  Entered.ResetEvent;ContinueGate.ResetEvent;CleanupCount:=0;HTTPCount:=0;
  FailLoad:=Mode=0;FailCleanup:=Mode in [0,2];
  S:=TFixtureSession.Create(nil,nil,'fixture','123456789012','987654321012','fixture','',nil,nil);
  try
    Check(Entered.WaitFor(3000)=wrSignaled,'Worker did not start');
    if Mode=1 then S.Cancel else if Mode=2 then S.Cancel('original transport failure');
    ContinueGate.SetEvent;S.WaitFor;
    State:=S.Snapshot(Detail,Path,Port);Notice:=S.TakeCleanupFailure;
    Check(S.TakeNotice='','Cleanup error was reported as a network policy notice');
    Check((CleanupCount=1) and (HTTPCount=0) and (Port=0),'Cleanup/cancellation ordering');
    case Mode of
      0:Check((State=misFailed) and (Detail='original configuration failure') and
        (Notice='secondary cleanup failure'),'Configuration error overwritten by cleanup');
      1:Check(State=misStopped,'Normal cancellation became an error');
      2:Check((State=misFailed) and (Detail='original transport failure') and
        (Notice='secondary cleanup failure'),'Transport failure lost during cancellation');
    end;
    S.Cancel;S.Cancel;Check(CleanupCount=1,'Cleanup repeated after worker exit');
    WriteLn('PASS Internet worker cleanup scenario ',Mode);
  finally ContinueGate.SetEvent;S.Free;end;
end;
var I:Integer;
begin
  Entered:=TEvent.Create(nil,True,False,'');ContinueGate:=TEvent.Create(nil,True,False,'');
  try for I:=0 to 2 do RunCase(I);finally ContinueGate.Free;Entered.Free;end;
end.
