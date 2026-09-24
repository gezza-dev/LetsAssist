program IdentityDialTests;
{$mode objfpc}{$H+}{$interfaces corba}
uses SysUtils, LetsAssistIdentityDial;
type
  TLookup = class(TObject, ILanIdentityLookup)
    Starts, Cancels, Polls, Status: Integer;
    FailStart: Boolean;
    Target: string;
    procedure BeginLookup(const ID: string);
    procedure CancelLookup;
    function Lookup(out Host, Fingerprint: string; out Port: Word): Integer;
  end;
procedure TLookup.BeginLookup(const ID: string);
begin
  Inc(Starts); Target:=ID;
  if FailStart then raise Exception.Create('fixture: network unavailable');
end;
procedure TLookup.CancelLookup;
begin Inc(Cancels); end;
function TLookup.Lookup(out Host, Fingerprint: string; out Port: Word): Integer;
begin
  Inc(Polls); Host:='192.0.2.1'; Fingerprint:='verified certificate pin'; Port:=45820;
  Result:=Status;
end;
procedure Check(Value: Boolean; const Detail: string);
begin if not Value then raise Exception.Create(Detail); end;
var Flow:TIdentityDial; Backend:TLookup; Endpoint:TIdentityDialEndpoint;
  Before:Integer;
begin
  Backend:=TLookup.Create; Flow:=TIdentityDial.Create;
  try
    Check(Flow.Start('111222333444',nil)=idrPublic,'Absent LAN backend must use public rendezvous');
    Check(Flow.Target='111222333444','Public fallback lost requested ID');
    Check(Flow.Poll(True,Endpoint)=idrNone,'Public fallback emitted twice');
    Backend.FailStart:=True;
    Check(Flow.Start('222333444555',Backend)=idrPublic,'LAN startup failure must fall back');
    Check(not Flow.Pending and (Backend.Cancels=1),'Failed lookup must be cancelled');
    Backend.FailStart:=False;Backend.Status:=-1;
    Check(Flow.Start('333444555666',Backend)=idrWaiting,'LAN-first lookup did not start');
    Check(Backend.Target=Flow.Target,'Backend looked up the wrong ID');
    Check(Flow.Poll(True,Endpoint)=idrWaiting,'Pending lookup fell back too soon');
    Check((Endpoint.Host='') and (Endpoint.Fingerprint='') and (Endpoint.Port=0),
      'Pending lookup exposed an unverified endpoint');
    Backend.Status:=1;
    Check(Flow.Poll(True,Endpoint)=idrLan,'Verified LAN answer was not used');
    Check((Endpoint.Host='192.0.2.1') and (Endpoint.Port=45820) and
      (Endpoint.Fingerprint='verified certificate pin'),'Endpoint certificate binding was lost');
    Before:=Backend.Polls;
    Check(Flow.Poll(True,Endpoint)=idrNone,'LAN result emitted twice');
    Check((Backend.Polls=Before) and (Endpoint.Host=''),'Consumed result was polled again');
    Flow.Start('444555666777',Backend); Backend.Status:=0;
    Check(Flow.Poll(True,Endpoint)=idrPublic,'LAN timeout did not use public rendezvous');
    Check((Flow.Target='444555666777') and (Endpoint.Host=''),'Timeout lost ID or leaked endpoint');
    Check(Flow.Poll(True,Endpoint)=idrNone,'Timeout emitted twice');
    Flow.Start('555666777888',Backend); Backend.Status:=1;
    Before:=Backend.Polls;
    Check(Flow.Poll(False,Endpoint)=idrCancelled,'Closing/active session/proxy change did not cancel');
    Check((Backend.Polls=Before) and (Endpoint.Fingerprint=''),'Cancelled lookup consumed a late answer');
    Check(Flow.Poll(True,Endpoint)=idrNone,'Cancelled lookup restarted');
    Flow.Start('666777888999',Backend);Before:=Backend.Cancels;
    Flow.Cancel;Flow.Cancel;
    Check(Backend.Cancels=Before+1,'Cancellation must be idempotent');
    Check(Flow.Poll(True,Endpoint)=idrNone,'Explicit cancellation fell back to public');
    Flow.Start('777888999000',Backend);Before:=Backend.Cancels;
    Flow.Start('888999000111',Backend);
    Check((Backend.Cancels=Before+1) and (Backend.Target='888999000111'),
      'Replacement did not cancel the earlier lookup');
    Before:=Backend.Cancels;FreeAndNil(Flow);
    Check(Backend.Cancels=Before+1,'Destruction left a pending lookup');
    WriteLn('PASS: shared LAN-first dial, missing/failing backend, timeout, certificate pin, cancellation and late-result suppression');
  finally Flow.Free; Backend.Free; end;
end.
