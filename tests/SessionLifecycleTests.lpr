program SessionLifecycleTests;
{$mode objfpc}{$H+}
uses SysUtils,LetsAssistSession,LetsAssistSessionLifecycle;
type TFixture=class
  Life:TSessionLifecycle;
  Seen:array[TSessionLifecycleAction] of Integer;
  Failures:set of TSessionLifecycleAction;
  Reports,StartFailures:Integer;
  Reenter:Boolean;
  procedure Run(Action:TSessionLifecycleAction;const T:TSessionTransition);
  procedure Report(const Detail:string);
  procedure StartFailed(const Detail:string);
end;
procedure Check(B:Boolean;const S:string);
begin if not B then raise Exception.Create(S);end;
procedure TFixture.Run(Action:TSessionLifecycleAction;const T:TSessionTransition);
begin
  Inc(Seen[Action]);Check(Life.State=T.State,'State was not published before callback');
  if (Action=slaPassword) and Reenter then Life.Apply(ssReady,ssReady,'nested ready');
  if Action in Failures then raise Exception.Create('fixture failure');
end;
procedure TFixture.Report(const Detail:string);
begin Inc(Reports);end;
procedure TFixture.StartFailed(const Detail:string);
begin
  Inc(StartFailures);Check(Detail='fixture failure','Startup error was replaced');
  Life.Apply(ssFailed,ssFailed,Detail);
end;
var F:TFixture;Count:Integer;
begin
 F:=TFixture.Create;F.Life:=TSessionLifecycle.Create(@F.Run,@F.Report,@F.StartFailed);
 try
  F.Life.Apply(ssConnecting,ssConnecting,'connect');
  F.Life.Apply(ssIdle,ssConnecting,'old listener');
  Check((F.Life.State=ssConnecting) and (F.Seen[slaFinishConnection]=0),'Stale idle closed a new attempt');
  F.Life.Apply(ssReady,ssReady,'ready');F.Life.Apply(ssReady,ssReady,'duplicate');
  Check(F.Seen[slaStartDesktop]=1,'Desktop started more than once');
  F.Failures:=[slaFiles,slaWallpaper,slaStopDesktop,slaFinishConnection,slaFinishDiagnostics,slaEndLog];
  F.Life.Apply(ssDisconnecting,ssDisconnecting,'closing');
  Check(F.Seen[slaFlushLogs]=1,'Missing pre-stop log flush');
  F.Life.Apply(ssIdle,ssIdle,'closed');
  Check((F.Seen[slaSweepLogs]=1) and (F.Seen[slaRestore]=1),'An exception skipped final cleanup');
  Count:=F.Reports;Check(Count>=6,'Cleanup failures not reported');
  F.Life.Apply(ssIdle,ssIdle,'duplicate');
  Check(F.Seen[slaFinishConnection]=1,'Finalization repeated');
  F.Failures:=[];F.Reenter:=True;
  F.Life.Apply(ssConnecting,ssConnecting,'reconnect');
  F.Life.Apply(ssAwaitingPassword,ssAwaitingPassword,'password');
  Check((F.Life.State=ssReady) and (F.Seen[slaStartDesktop]=2),'Synchronous reentry lost ready state');
  F.Life.Apply(ssIdle,ssIdle,'closed');
  Check(F.Seen[slaFinishConnection]=2,'New session not finalized');
  F.Reenter:=False;F.Failures:=[slaStartDesktop];
  F.Life.Apply(ssConnecting,ssConnecting,'connect');F.Life.Apply(ssReady,ssReady,'ready');
  Check((F.StartFailures=1) and (F.Life.State=ssFailed) and (F.Seen[slaRestore]=3),'Failed startup not rolled back');
  Count:=F.Seen[slaStartDesktop];F.Life.Apply(ssReady,ssIdle,'stale ready');
  Check(F.Seen[slaStartDesktop]=Count,'Queued ready resurrected a stopped session');
  F.Failures:=[slaPassword];F.Life.Apply(ssConnecting,ssConnecting,'connect');
  F.Life.Apply(ssAwaitingPassword,ssAwaitingPassword,'password');
  Check((F.StartFailures=2) and (F.Life.State=ssFailed),'Password failure did not close session');
  F.Failures:=[];F.Reenter:=False;
  Count:=F.Seen[slaRestore];
  F.Life.Apply(ssListening,ssListening,'listener resumed after finalized failure');
  F.Life.Apply(ssListening,ssListening,'duplicate listener');
  Check(F.Seen[slaRestore]=Count,'Listener finalized an already completed session');
  F.Life.Apply(ssNegotiating,ssNegotiating,'incoming peer');
  F.Life.Apply(ssReady,ssReady,'incoming ready');
  F.Life.Apply(ssDisconnecting,ssDisconnecting,'peer closing');
  F.Life.Apply(ssListening,ssListening,'receiver listening again');
  Check(F.Seen[slaRestore]=Count+1,'Receiver listening transition skipped window restoration');
  F.Life.Apply(ssListening,ssListening,'duplicate listener');
  Check(F.Seen[slaRestore]=Count+1,'Receiver restoration repeated');
  F.Life.Apply(ssNegotiating,ssNegotiating,'next incoming peer');
  F.Life.Apply(ssReady,ssReady,'next ready');
  F.Life.Apply(ssListening,ssListening,'direct listener return');
  Check(F.Seen[slaRestore]=Count+2,'Direct ready-to-listening skipped restoration');
  WriteLn('PASS shared lifecycle: state-before-cleanup, stale idle/ready, idempotent startup/finalization, reconnect, reentry, failure rollback and cleanup after exceptions');
 finally F.Life.Free;F.Free;end;
end.
