program MacPublicDialTests;
{$mode objfpc}{$H+}
uses cthreads, SysUtils, LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistAdmission,
  LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistRendezvousRouter,
  LetsAssistPublicRendezvous,LetsAssistPublicRendezvousCodec,LetsAssistNetworkCredential,
  PublicRendezvousFixture,MacPublicDial,MacHttpTransport;
var Crypto:TOpaqueCryptoLibrary;ReceiverSigner,AssistantSigner:IRendezvousSigner;
    Seed,PublicKey:TBytes;ID,LibraryPath,RelayURL:string;
function NativeFactory:IRendezvousTransport;
begin Result:=TMacHttpTransport.Create(LibraryPath,True,16384,2000);end;
procedure Check(V:Boolean;const Why:string);
begin if not V then raise Exception.Create(Why);end;
procedure RunCase(const Mode:string;WrongPassword,CancelAtPassword:Boolean);
var Receiver:TRendezvousRouter;Admission:TAdmissionExchange;Dial:TMacPublicDial;
    Primary,Backup:IRendezvousTransport;Factory:TPublicTransportFactory;
    E:TRendezvousEvent;Reply,Payload:UTF8String;State:TMacPublicDialState;
    Deadline,Tick:QWord;Detail,Route,Peer:string;Sent,Endpoints,CredentialReceived:Boolean;
    Credential,Opened:TNetworkCredential;Probe:Cardinal;Relays:string;
begin
  Receiver:=nil;Admission:=nil;Dial:=nil;Sent:=False;Endpoints:=False;CredentialReceived:=False;
  try
    Relays:='wss://fixture.invalid';Factory:=@NostrFixtureTransport;Probe:=25000;
    if Mode='loopback' then begin Factory:=@NativeFactory;Relays:=RelayURL;end;
    if Mode='fallback' then begin Factory:=@UnreachableTransport;Probe:=300;end;
    Primary:=TPublicRendezvousTransport.Create(Crypto,ReceiverSigner,pbNostr,rrReceiver,ID,Factory,nil,Relays);
    Backup:=TPublicRendezvousTransport.Create(Crypto,ReceiverSigner,pbNtfy,rrReceiver,ID,@FixtureTransport);
    Receiver:=TRendezvousRouter.Create('public://rendezvous',ID,rrReceiver,'',Primary,Backup,ReceiverSigner,Probe);
    Admission:=TAdmissionExchange.Create(Crypto,adReceiver,'Windows-compatible receiver');
    Dial:=TMacPublicDial.Create(Crypto,AssistantSigner,ID,'Mac assistant',Factory,@FixtureTransport,Relays,Probe,30000);
    Credential:=Default(TNetworkCredential);Credential.SetupKey:='fake-one-use-test-key';Credential.ManagementUrl:='https://management.invalid';
    Check(not Dial.SendCredential(Credential),'Credential accepted before password');
    Check(not Dial.SupplyPassword('test1234'),'Password accepted before peer offer');
    Deadline:=GetTickCount64+35000;
    repeat
      while Receiver.NextEvent(E) do begin
        if E.Kind=rekSessionRequest then begin
          Admission.BindTransport(E.Binding);Check(Admission.Open('test1234',Reply),'Receiver opening failed');
          Receiver.SendEnvelope(Reply);
          Receiver.SendEnvelope('address 192.0.2.123 45820');
          Receiver.SendEnvelope('sealed invalid');
        end else if E.Kind=rekEnvelope then begin
          if IsAdmissionEnvelope(E.Payload) then begin
            Admission.BindTransport(E.Binding);Admission.Accept(E.Payload,Reply);
            if Reply<>'' then Receiver.SendEnvelope(Reply);
          end else if IsNetworkCredentialEnvelope(E.Payload) then begin
            Check(Admission.Step=adsGranted,'Credential released before verification');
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
        Check(Admission.Step=adsGranted,'Receiver has not granted');
        if Mode='fallback' then Check(Pos('ntfy',Route)>0,'Backup not selected')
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
        RunCase('nostr',False,False);RunCase('nostr',False,False);
        RunCase('fallback',False,False);RunCase('nostr',True,False);
        RunCase('nostr',False,True);TimeoutCase;
      end;
    except on E:Exception do begin WriteLn(StdErr,E.Message);ExitCode:=1;end;end;
  finally ReceiverSigner:=nil;AssistantSigner:=nil;Crypto.Free;end;
end.
