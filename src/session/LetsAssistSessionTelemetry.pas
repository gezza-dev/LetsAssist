unit LetsAssistSessionTelemetry;
{$mode objfpc}{$H+}
interface
uses LetsAssistProtocol;
function VideoQualityProxyLabel(Peer,Local:TSessionCapabilities):string;
function VideoQualityRendezvousLabel(const Route:string):string;
implementation
function VideoQualityProxyLabel(Peer,Local:TSessionCapabilities):string;
  function Flag(C:TSessionCapabilities):string;
  begin
    if (C and LETSASSIST_CAPABILITY_PROXY_STATUS)=0 then Exit('--');
    if (C and LETSASSIST_CAPABILITY_PROXY_ENABLED)<>0 then Result:='YES' else Result:='NO';
  end;
begin Result:=Flag(Peer)+'/'+Flag(Local);end;
function VideoQualityRendezvousLabel(const Route:string):string;
begin
  Result:='--';
  if Pos('Nostr',Route)>0 then Result:='Nostr'
  else if Pos('ntfy',Route)>0 then Result:='Ntfy';
end;
end.
