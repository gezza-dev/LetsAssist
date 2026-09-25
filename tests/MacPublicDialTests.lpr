program MacPublicDialTests;
{$mode objfpc}{$H+}
uses cthreads, Classes, SysUtils, LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistAdmission,LetsAssistAdmissionSession,
  LetsAssistNostrRelays,LetsAssistRendezvousFactory,LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistRendezvousRouter,
  LetsAssistPublicRendezvous,LetsAssistPublicRendezvousCodec,LetsAssistNetworkCredential,
  PublicRendezvousFixture,MacPublicDial,MacHttpTransport;
var Crypto:TOpaqueCryptoLibrary;ReceiverSigner,AssistantSigner:IRendezvousSigner;
    Seed,PublicKey:TBytes;ID,LibraryPath,RelayURL:string;
function NativeFactory:IRendezvousTransport;
begin Result:=TMacHttpTransport.Create(LibraryPath,True,16384,2000);end;
procedure Check(V:Boolean;const Why:string);
begin if not V then raise Exception.Create(Why);end;
procedure CheckRelayURLs(const Relays:string);
var Expected,Actual:TStringList;I:Integer;
begin
  Expected:=TStringList.Create;Actual:=TStringList.Create;
  try
    Expected.Text:=Relays;
    if Relays='' then Expected.Text:=PROJECT_NOSTR_RELAYS;
    Actual.Text:=FixtureRelayURLs;
    for I:=0 to Expected.Count-1 do Expected[I]:=RelayTransportURL(Expected[I]);
    Check(Actual.Count=Expected.Count,'Unexpected number of relay destinations: '+Actual.Text);
    for I:=0 to Actual.Count-1 do
      Check(Expected.IndexOf(Actual[I])>=0,'Used a relay outside the configured list: '+Actual[I]);
  finally Actual.Free;Expected.Free;end;
end;
procedure RunCase(const Mode:string;WrongPassword,CancelAtPassword:Boolean;
  CancelAfterPassword:Boolean=False);
var Receiver:TRendezvousRouter;Admission:TAdmissionSession;Dial:TMacPublicDial;
    Factory:TPublicTransportFactory;
    E:TRendezvousEvent;Reply,Payload:UTF8String;State:TMacPublicDialState;
    Deadline,Tick:QWord;Detail,Route,Peer:string;Sent,Endpoints,CredentialReceived,ReceiverGranted:Boolean;
    Credential,Opened:TNetworkCredential;Probe:Cardinal;Relays,ReceiverRelays:string;
begin
  Receiver:=nil;Admission:=nil;Dial:=nil;Sent:=False;Endpoints:=False;CredentialReceived:=False;ReceiverGranted:=False;
  try
    ResetFixtureRelayURLs;
    Relays:='wss://fixture.invalid/Custom'+LineEnding+'wss://second.fixture.invalid:8443/relay';
    Factory:=@NostrFixtureTransport;Probe:=25000;
    if Mode='defaults' then Relays:='';
    if Mode='loopback' then begin Factory:=@NativeFactory;Relays:=RelayURL;end;
    if Mode='fallback' then begin Factory:=@UnreachableTransport;Probe:=300;end;
    ReceiverRelays:=Relays;
    if Mode='disjoint' then begin
      Relays:='wss://assistant-only.invalid';ReceiverRelays:='wss://receiver-only.invalid';Probe:=1000;
    end;
    Receiver:=CreatePublicRendezvous(Crypto,ReceiverSigner,'public://rendezvous',ID,
      rrReceiver,Factory,@FixtureTransport,ReceiverRelays,nil,Probe);
    Admission:=TAdmissionSession.Create;
    Dial:=TMacPublicDial.Create(Crypto,AssistantSigner,ID,'Mac assistant',Factory,@FixtureTransport,Relays,Probe,30000);
    Credential:=Default(TNetworkCredential);Credential.SetupKey:='fake-one-use-test-key';Credential.ManagementUrl:='https://management.invalid';
    Check(not Dial.SendCredential(Credential),'Credential accepted before password');
    Check(not Dial.SupplyPassword('test1234'),'Password accepted before peer offer');
    Deadline:=GetTickCount64+35000;
    repeat
      while Receiver.NextEvent(E) do begin
        if E.Kind=rekSessionRequest then begin
          Check(Admission.OpenReceiver(Crypto,'Windows-compatible receiver',E.Binding,'test1234',Reply),'Receiver opening failed');
          Receiver.SendEnvelope(Reply);
          Receiver.SendEnvelope('address 192.0.2.123 45820');
          Receiver.SendEnvelope('sealed invalid');
        end else if E.Kind=rekEnvelope then begin
          if IsAdmissionEnvelope(E.Payload) then begin
            ReceiverGranted:=Admission.Accept(E.Payload,E.Binding,Reply)=adsGranted;
            if Reply<>'' then Receiver.SendEnvelope(Reply);
            // The Windows receiver releases the exchange before credentials arrive.
            if ReceiverGranted then Admission.ReleaseExchange;
          end else if IsNetworkCredentialEnvelope(E.Payload) then begin
            Check(ReceiverGranted,'Credential released before verification');
            Opened:=OpenNetworkCredential(Crypto,Admission.SessionKey,ID,E.Payload);
            Check((Opened.SetupKey=Credential.SetupKey) and (Opened.ManagementUrl=Credential.ManagementUrl),'Credential encryption/binding mismatch');
            CredentialReceived:=True;
          end;
        end;
      end;
      State:=Dial.Snapshot(Detail,Route,Peer);
      if State=pdsAwaitingPassword then begin
        Check(Peer='Windows-compatible receiver','Peer name missing');
        Check(not Dial.TakePayload(Payload),'Unauthenticated endpoint delivered');
        if CancelAtPassword then begin
          Tick:=GetTickCount64;Dial.Cancel;Dial.WaitFor;
          Check(GetTickCount64-Tick<3000,'Cancel waited too long');
          Check(Dial.Snapshot(Detail,Route,Peer)=pdsCancelled,'Cancel state');
          Check(not Dial.RendezvousReady,'Canceled rendezvous still ready');
          Check(not Dial.SupplyPassword('test1234'),'Password accepted after cancellation');
          WriteLn('PASS ',Mode,': cancel while awaiting password');Exit;
        end;
        if WrongPassword then Check(Dial.SupplyPassword('wrong123'),'Wrong-password submission failed')
        else Check(Dial.SupplyPassword('test1234'),'Password submission failed');
        Check(not Dial.SupplyPassword('test1234'),'Duplicate password accepted');
        if CancelAfterPassword then begin
          Dial.Cancel;Dial.WaitFor;
          Check(Dial.Snapshot(Detail,Route,Peer)=pdsCancelled,'Cancel after password state');
          Check(not Dial.RendezvousReady,'Canceled authentication still ready');
          Check(not Dial.SendCredential(Credential),'Credential accepted after cancellation');
          Check(not Dial.TakePayload(Payload),'Endpoint delivered after cancellation');
          WriteLn('PASS ',Mode,': cancel after password submission');Exit;
        end;
      end;
      if State=pdsFailed then begin
        Check(WrongPassword,'Dial failed: '+Detail);
        Check(not Dial.RendezvousReady,'Failed rendezvous still ready');
        Check(not Dial.SendCredential(Credential),'Credential after failed password');
        Check(not Dial.TakePayload(Payload),'Payload after failed password');
        WriteLn('PASS ',Mode,': wrong password rejected');Exit;
      end;
      if State=pdsGranted then begin
        Check(not WrongPassword,'Wrong password granted');
        Check(ReceiverGranted,'Receiver has not granted');
        if (Mode='fallback') or (Mode='disjoint') then Check(Pos('ntfy',Route)>0,'Backup not selected')
        else Check(Pos('Nostr',Route)>0,'Unexpected route');
        Check(Dial.RendezvousReady,'Authenticated router not reflected in LED snapshot');
        if not Sent then begin
          Check(not Dial.TakePayload(Payload),'Unsealed/preauthentication endpoint delivered');
          Check(Dial.SendCredential(Credential),'Verified credential not queued');
          Check(not Dial.SendCredential(Credential),'Duplicate credential accepted');
          Receiver.SendEnvelope('overlay 100.64.0.99 45820');
          Receiver.SendEnvelope(SealPublicPayload(Crypto,Admission.SessionKey,'overlay 100.64.0.2 45820'));
          Sent:=True;
        end;
        if Dial.TakePayload(Payload) then begin
          Check(not Endpoints,'Duplicate endpoint delivered');
          Check(Payload='overlay 100.64.0.2 45820','Wrong/unauthenticated endpoint delivered');Endpoints:=True;
        end;
        if Endpoints and CredentialReceived then begin
          if Mode='disjoint' then CheckRelayURLs(Relays+LineEnding+ReceiverRelays)
          else if Mode<>'loopback' then CheckRelayURLs(Relays);
          WriteLn('PASS ',Mode,': signed routing, OPAQUE, sealed endpoint and one-shot encrypted credential');Exit;
        end;
      end;
      Sleep(10);
    until GetTickCount64>=Deadline;
    raise Exception.Create('Public dial timed out: '+Detail+' '+Route);
  finally
    Dial.Free;
    if Assigned(Receiver) then begin Receiver.Cancel;Receiver.WaitFor;Receiver.Free;end;
    Admission.Free;
  end;
end;
procedure TimeoutCase;
var Dial:TMacPublicDial;Detail,Route,Peer:string;Tick:QWord;
begin
  Dial:=TMacPublicDial.Create(Crypto,AssistantSigner,ID,'Mac',@UnreachableTransport,
    @UnreachableTransport,'wss://offline.invalid',100,250);
  try
    Tick:=GetTickCount64;Dial.WaitFor;
    Check(Dial.Snapshot(Detail,Route,Peer)=pdsFailed,'Unanswered dial did not fail');
    Check(GetTickCount64-Tick<3000,'Unanswered dial cleanup blocked');
    WriteLn('PASS bounded unanswered dial and worker teardown');
  finally Dial.Free;end;
end;
begin
  Crypto:=nil;
  try
    try
      Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1));LibraryPath:=ParamStr(2);RelayURL:=ParamStr(3);
      Crypto.GenerateSigningKey(Seed,PublicKey);ReceiverSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
      Crypto.GenerateSigningKey(Seed,PublicKey);AssistantSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
      ID:=PublicIdentity(Crypto,ReceiverSigner.DeviceKey);
      if RelayURL<>'' then begin RunCase('loopback',False,False);RunCase('loopback',True,False);end
      else begin
        RunCase('defaults',False,False);RunCase('nostr',False,False);
        RunCase('fallback',False,False);RunCase('disjoint',False,False);RunCase('nostr',True,False);
        RunCase('nostr',False,True);RunCase('nostr',False,False,True);TimeoutCase;
      end;
    except on E:Exception do begin WriteLn(StdErr,E.Message);ExitCode:=1;end;end;
  finally ReceiverSigner:=nil;AssistantSigner:=nil;Crypto.Free;end;
end.
