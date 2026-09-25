program NostrRelaySettingsTests;
{$mode objfpc}{$H+}
uses Classes,SysUtils,fpjson,jsonparser,LetsAssistNostrRelays,LetsAssistSettingsStore,LetsAssistNetworkSettingsGuard;
procedure Check(B:Boolean;const Message:string);
begin if not B then raise Exception.Create(Message);end;
procedure Reject(const S:string);
var Failed:Boolean;
begin
 Failed:=False;try NormalizeNostrRelays(S);except on E:EConvertError do Failed:=True;end;
 Check(Failed,'Invalid relay accepted: '+S);
end;
procedure CheckActivityGuards;
var A:TNetworkSettingsActivity;I:Integer;Rejected:Boolean;
begin
 CheckNetworkSettingsChange(Default(TNetworkSettingsActivity));
 CheckNetworkSettingsChange(Default(TNetworkSettingsActivity),True);
 for I:=0 to 6 do begin
  A:=Default(TNetworkSettingsActivity);
  case I of
   0:A.ProxyApplying:=True;
   1:A.PendingOperations:=True;
   2:A.SessionActive:=True;
   3:A.AdmissionPending:=True;
   4:A.DiagnosticTransfers:=True;
   5:A.SessionCleanup:=True;
   6:A.RetiringWorkers:=True;
  end;
  Rejected:=False;
  try CheckNetworkSettingsChange(A,True);
  except on E:Exception do begin
   Rejected:=True;
   Check(Pos('proxy',LowerCase(E.Message))=0,'Relay guard reported a proxy change');
  end;end;
  Check(Rejected,'Active/retiring operation allowed relay changes');
 end;
 A:=Default(TNetworkSettingsActivity);A.SessionActive:=True;A.AdmissionPending:=True;
 try CheckNetworkSettingsChange(A);raise Exception.Create('Missing Windows guard');
 except on E:Exception do Check(E.Message='Disconnect the session before changing the proxy.',
  'Windows guard priority/message changed');end;
end;
var Dir,Path,S:string;ID:TGUID;L:TStringList;D:TJSONData;
begin
 try
  CheckActivityGuards;
  Check(NormalizeNostrRelays('  NOS.LOL/ '+#10+'wss://relay.example:443/Case')=
   'wss://nos.lol'+LineEnding+'wss://relay.example/Case','Normalization changed URL semantics');
  Check(NormalizeNostrRelays('ws://localhost:8080/relay')='ws://localhost:8080/relay','Self-hosted URL rejected');
  Check(NormalizeNostrRelays('wss://[::1]:9000/path')='wss://[::1]:9000/path','IPv6 URL rejected');
  Reject('https://nos.lol');Reject('wss://user:password@relay.test');Reject('wss://relay.test#fragment');
  Reject('wss://relay.test:65536');Reject('wss://relay.test:0');Reject('wss://relay.test:');
  Reject('wss://[:::1]');Reject('wss://.');Reject('wss://relay..test');Reject('wss://relay.test/a b');
  Reject('nos.lol'+#10+'wss://NOS.LOL:443/');
  Reject(PROJECT_NOSTR_RELAYS+#10+'wss://sixth.test');
  CreateGUID(ID);Dir:=IncludeTrailingPathDelimiter(GetTempDir)+'LetsAssist-relay-settings-'+GUIDToString(ID)+DirectorySeparator;
  ForceDirectories(Dir);EnableUnifiedSettings(Dir);Path:=Dir+'nostr-relays-v1.txt';
  Check(LoadNostrRelays(Path)=PROJECT_NOSTR_RELAYS,'Missing settings did not use defaults');
  Check(LoadNostrRelays(Path,False)='','Defaults incorrectly treated as custom');
  L:=TStringList.Create;
  try
   L.Add('wss://private.example/Relay');WriteSettings(Path,L);
   Check(LoadNostrRelays(Path)='wss://private.example/Relay','Custom list mixed with defaults');
   EnableUnifiedSettings(Dir);
   Check(LoadNostrRelays(Path)='wss://private.example/Relay','Custom list not persistent');
   Check(not FileExists(Path),'Unexpected legacy text file');
   L.LoadFromFile(Dir+'settings.json');S:=L.Text;D:=GetJSON(S);
   try Check((D as TJSONObject).Find('nostrRelays') is TJSONArray,'Custom list is not a JSON array');finally D.Free;end;
   Check(Pos('nos.lol',S)=0,'Project defaults leaked into settings');
   L.Clear;WriteSettings(Path,L);
   Check(LoadNostrRelays(Path)=PROJECT_NOSTR_RELAYS,'Clearing list did not restore defaults');
   L.Add('http://invalid.test');WriteSettings(Path,L);
   S:='';try S:=LoadNostrRelays(Path);except on E:EConvertError do S:='rejected';end;
   Check(S='rejected','Corrupt custom settings silently fell back to project relays');
  finally L.Free;DeleteFile(Dir+'settings.json');RemoveDir(Dir);end;
  WriteLn('PASS relay URL validation, five-relay limit, JSON persistence, defaults/custom isolation.');
 except on E:Exception do begin WriteLn('FAIL ',E.Message);ExitCode:=1;end;end;
end.
