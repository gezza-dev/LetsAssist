program MacDialRetryTests;
{$mode objfpc}{$H+}
uses SysUtils,MacDialRetry;
procedure Check(Value:Boolean;const Detail:string);
begin if not Value then raise Exception.Create(Detail); end;
var R:TMacDialRetry;
begin
  R:=TMacDialRetry.Create;
  try
    R.BeginAttempt; R.ConnectionClosed(100);
    Check(R.Pending and not R.Take(399),'Retry did not wait');
    Check(R.Take(400) and not R.Take(401),'Retry was not consumed once');
    R.ConnectionClosed(500); Check(not R.Pending and not R.Take(1000),'Repeated a second failure');
    R.BeginAttempt; R.ConnectionClosed(100); R.Cancel;
    Check(not R.Take(1000),'Cancel revived a connection');
    R.BeginAttempt; R.ReachedPeer; R.ConnectionClosed(100);
    Check(not R.Take(1000),'Automatically retried a password/authentication failure');
    R.BeginAttempt; R.ConnectionClosed(100); Check(R.Take(400),'Fresh user attempt cannot retry');
    WriteLn('PASS: one pre-password retry, delay, cancellation, no authentication retry');
  finally R.Free; end;
end.
