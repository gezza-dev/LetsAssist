program ProxyApplyStateTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistProxyApplyState, LetsAssistNetworkSettingsGuard;
procedure Check(Value: Boolean; const Detail: string);
begin
  if not Value then raise Exception.Create(Detail);
end;
var State: TProxyApplyState; Activity: TNetworkSettingsActivity;
  Rejected: Boolean;
begin
  State := Default(TProxyApplyState);
  Check(not State.Blocked, 'Initial connections blocked');
  Check(not State.TakeRendezvousConnected(True), 'Unexpected initial notification');
  State.Request(True);
  Check(State.Pending and State.Blocked, 'Changes must wait for connection cleanup');
  Check(not State.TakeRendezvousConnected(True), 'Old receiver completed new settings');
  Activity := Default(TNetworkSettingsActivity);
  Activity.ProxyApplying := State.Pending;
  Rejected := False;
  try CheckNetworkSettingsChange(Activity);
  except on E: Exception do Rejected := True; end;
  Check(Rejected, 'Concurrent settings change accepted');
  State.BeginApply;
  State.Failed;
  Check(not State.Pending and State.Blocked, 'Failure must block new connections');
  Check(not State.TakeRendezvousConnected(True), 'Failed application reported connected');
  State.Request(True);
  State.BeginApply;
  Check(State.Blocked, 'Failed configuration unblocked before successful retry');
  State.Succeeded;
  Check(not State.Blocked, 'Successful retry did not unblock connections');
  Check(not State.TakeRendezvousConnected(False), 'Disconnected receiver reported ready');
  Check(State.TakeRendezvousConnected(True), 'Missing reconnect notification');
  Check(not State.TakeRendezvousConnected(True), 'Repeated reconnect notification');
  State.Request;
  State.BeginApply;
  State.Succeeded;
  Check(not State.Blocked, 'Startup apply failed');
  Check(not State.TakeRendezvousConnected(True), 'Unrequested startup notification');
  WriteLn('Shared proxy state: cleanup guard, failure, retry and one-shot notification: OK');
end.
