unit LetsAssistNetworkSettingsGuard;
{$mode objfpc}{$H+}

interface

type
  TNetworkSettingsActivity = record
    ProxyApplying, PendingOperations, SessionActive, AdmissionPending,
      DiagnosticTransfers, SessionCleanup, RetiringWorkers: Boolean;
  end;

{ Original Windows ProxySaving/RelaysSaving policy and messages. The platform
  adapter supplies activity; this check does not stop or replace connections. }
procedure CheckNetworkSettingsChange(const Activity: TNetworkSettingsActivity;
  ForRelays: Boolean = False);

implementation

uses SysUtils;

procedure CheckNetworkSettingsChange(const Activity: TNetworkSettingsActivity;
  ForRelays: Boolean);
var Detail: string;
begin
  Detail := '';
  if Activity.ProxyApplying then
    Detail := 'Proxy changes are still being applied. Please wait.'
  else if Activity.PendingOperations then
    Detail := 'Disconnect the session and wait for pending operations before changing the proxy.'
  else if Activity.SessionActive then
    Detail := 'Disconnect the session before changing the proxy.'
  else if Activity.AdmissionPending then
    Detail := 'Finish or cancel the connection attempt before changing the proxy.'
  else if Activity.DiagnosticTransfers then
    Detail := 'Wait for diagnostic transfers to finish.'
  else if Activity.SessionCleanup then
    Detail := 'Wait for session cleanup to finish.'
  else if Activity.RetiringWorkers then
    Detail := 'Wait for pending operations to finish.';
  if Detail = '' then Exit;
  if ForRelays then
    Detail := StringReplace(Detail, 'proxy', 'relay settings',
      [rfReplaceAll, rfIgnoreCase]);
  raise Exception.Create(Detail);
end;

end.
