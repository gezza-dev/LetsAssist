program PublicReceiverTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes,SysUtils,LetsAssistCrypto,
  LetsAssistDeviceSigner,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,
  LetsAssistRendezvousRouter,LetsAssistRendezvousFactory,LetsAssistPublicRendezvous,
  LetsAssistAdmission,LetsAssistAdmissionSession,LetsAssistAuthenticationThrottle,
  LetsAssistNetworkCredential,LetsAssistPublicRendezvousCodec,LetsAssistOverlayNetwork,
  LetsAssistPublicReceiver,PublicRendezvousFixture;
type
  TFixtureNetwork=class(TOverlayNetwork)
    Current:TOverlayState;
    constructor Create(const LibraryPath:string);override;
    destructor Destroy;override;
    procedure Join(const Device,Key,Management,ConfigPath,StatePath:string);override;
    function Poll:TOverlayState;override;
    function GetState:TOverlayState;override;
    function GetAddress:string;override;
    function ListenThrough(Port:Integer):Boolean;override;
  end;
var Crypto:TOpaqueCryptoLibrary;ReceiverSigner,AssistantSigner:IRendezvousSigner;
    ID,Mode:string;Joins,Relays,Destroyed:Integer;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Mode+': '+Why);end;
constructor TFixtureNetwork.Create(const LibraryPath:string);
begin Check(LibraryPath='fixture-library','library');Current:=ovsIdle;end;
destructor TFixtureNetwork.Destroy;
begin Inc(Destroyed);inherited Destroy;end;
procedure TFixtureNetwork.Join(const Device,Key,Management,ConfigPath,StatePath:string);
begin
  Inc(Joins);
  Check((Device='LetsAssist-'+ID) and (Key='one-use-assisted-key') and
    (Management='https://management.invalid') and (ConfigPath='') and
    (StatePath='fixture-state'),'credential or ephemeral state changed');
  Current:=ovsJoining;
end;
function TFixtureNetwork.Poll:TOverlayState;
begin
  if Mode='join-failure' then Current:=ovsFailed
  else if Mode<>'cancel-join' then Current:=ovsJoined;
  Result:=Current;
end;
function TFixtureNetwork.GetState:TOverlayState;
begin Result:=Current;end;
function TFixtureNetwork.GetAddress:string;
begin Result:='100.64.0.24';end;
function TFixtureNetwork.ListenThrough(Port:Integer):Boolean;
begin Inc(Relays);Check(Port=45999,'must bridge to configured local listener');Result:=Mode<>'relay-failure';end;
procedure RunCase(const CaseName:string);
var Receiver:TPublicReceiverSession;Dial:TRendezvousRouter;Admission:TAdmissionSession;
    Throttle:TAuthenticationThrottle;Factory:TPublicTransportFactory;
    E:TRendezvousEvent;Reply,Plain:UTF8String;Step:TAdmissionStep;
    Deadline,Tick:QWord;Detail:string;State:TPublicReceiverState;
    Credential:TNetworkCredential;Key:TBytes;GotOffer,GotLocalOffer,Granted:Boolean;
    Probe,Idle:Cardinal;ReceiverRelays,AssistantRelays:string;
begin
  Mode:=CaseName;Joins:=0;Relays:=0;Destroyed:=0;
  Receiver:=nil;Dial:=nil;Admission:=nil;Throttle:=TAuthenticationThrottle.Create;
  GotOffer:=False;GotLocalOffer:=False;Granted:=False;Probe:=20000;Idle:=3000;
  ReceiverRelays:='wss://fixture.invalid/receiver';AssistantRelays:=ReceiverRelays;
  Factory:=@NostrFixtureTransport;
  if Mode='fallback' then begin Factory:=@UnreachableTransport;Probe:=200;end;
  if Mode='notify-ntfy' then begin Factory:=@UnreachableTransport;Probe:=200;end;
  if Mode='disjoint' then begin AssistantRelays:='wss://fixture.invalid/assistant';Probe:=300;end;
  if (Mode='no-credential') or (Mode='no-quic') then Idle:=300;
  try
    Receiver:=TPublicReceiverSession.Create(Crypto,ReceiverSigner,Throttle,ID,'192.0.2.24',
      'Windows-compatible receiver','test1234',ReceiverRelays,'fixture-library',
      'fixture-state',45999,Factory,@FixtureTransport,TFixtureNetwork,Probe,Idle);
    if Mode='idle-cancel' then begin
      Check(Receiver.TryCancelIdle,'idle suspension failed');Receiver.WaitFor;
      Check(not Receiver.RendezvousReady,'cancelled listener reachable');Exit;
    end;
    if Mode='lan-active' then Receiver.MarkSessionUnderway;
    Dial:=CreatePublicRendezvous(Crypto,AssistantSigner,'public://rendezvous',ID,
      rrAssistant,Factory,@FixtureTransport,AssistantRelays,nil,Probe);
    Admission:=TAdmissionSession.Create;
    Admission.BeginAssistant(Crypto,'Windows assistant',GetTickCount64);
    Deadline:=GetTickCount64+15000;
    repeat
      while Dial.NextEvent(E) do begin
        if E.Kind<>rekEnvelope then Continue;
        if IsAdmissionEnvelope(E.Payload) then begin
          Check(Mode<>'lan-active','admission opened during LAN session');
          Step:=Admission.Accept(E.Payload,E.Binding,Reply);
          if (Mode='invalid-proof') and (Copy(Reply,1,Length('admit-proof '))='admit-proof ') then Reply:='admit-proof AA==';
          if Reply<>'' then Dial.SendEnvelope(Reply);
          if Step=adsAwaitingPassword then begin
            Check(Receiver.Busy,'admission not reported busy');
            Check(not Receiver.TryCancelIdle,'outbound/settings race cancelled busy receiver');
            if (Mode='notify-nostr') or (Mode='notify-ntfy') then begin
              Tick:=GetTickCount64;Dial.CancelPendingAdmission;
              repeat Sleep(10);State:=Receiver.Snapshot(Detail);
              until ((State=prsListening) and not Receiver.Busy) or (GetTickCount64-Tick>3000);
              Check((State=prsListening) and not Receiver.Busy,'cancel did not release receiver promptly');
              Check((Joins=0) and (Throttle.FailureCount=0),'cancel allocated network or penalized password');
              Check(not Receiver.Finished,'cancel stopped the listener');Exit;
            end;
            if Mode='cancel-password' then begin
              Receiver.Cancel;Receiver.WaitFor;Check(Joins=0,'cancel allocated network');Exit;
            end;
            Credential:=Default(TNetworkCredential);
            Credential.SetupKey:='must-never-join';Credential.ManagementUrl:='https://management.invalid';
            SetLength(Key,32);FillChar(Key[0],32,42);
            Dial.SendEnvelope(SealNetworkCredential(Crypto,Key,ID,Credential));
            if Mode='wrong-password' then
              Check(Admission.SupplyPassword('wrong123',GetTickCount64,Reply),'password input')
            else Check(Admission.SupplyPassword('test1234',GetTickCount64,Reply),'password input');
            Dial.SendEnvelope(Reply);
          end;
          if Step=adsGranted then begin
            Granted:=True;
            Check(Mode<>'wrong-password','wrong password granted');
            if Mode<>'no-credential' then begin
              Credential.SetupKey:='must-never-join';
              Dial.SendEnvelope(SealNetworkCredential(Crypto,Admission.SessionKey,'000000000000',Credential));
              Dial.SendEnvelope('overlay 100.64.0.9 45820');
              Credential.SetupKey:='one-use-assisted-key';
              Reply:=SealNetworkCredential(Crypto,Admission.SessionKey,ID,Credential);
              Dial.SendEnvelope(Reply);Dial.SendEnvelope(Reply); // one-shot, no rejoin
            end;
          end;
          if Step in [adsRefused,adsFailed] then begin
            Check((Mode='wrong-password') or (Mode='invalid-proof'),'unexpected authentication failure');
            Check(Joins=0,'unauthenticated network allocation');
            Receiver.Cancel;Receiver.WaitFor;
            if Mode='invalid-proof' then Check((Throttle.FailureCount=1) and
              not Throttle.CanAttempt(GetTickCount64),'throttle lost during cleanup');Exit;
          end;
        end else if Copy(E.Payload,1,7)='sealed ' then begin
          Check(Granted,'endpoint before authentication');
          Plain:=OpenPublicPayload(Crypto,Admission.SessionKey,E.Payload);
          if Copy(Plain,1,8)='address ' then begin
            Check(Plain='address 192.0.2.24 45999','Windows LAN offer/port mismatch');
            Check(not GotLocalOffer,'duplicate LAN offer');GotLocalOffer:=True;Continue;
          end;
          Check(GotLocalOffer,'Windows overlay wait was never started by a LAN offer');
          Check(Plain='overlay 100.64.0.24 45820','endpoint/port mismatch');
          Check(not GotOffer,'duplicate endpoint');GotOffer:=True;
        end;
      end;
      State:=Receiver.Snapshot(Detail);
      if (Mode='cancel-join') and (State=prsJoining) then begin
        Receiver.Cancel;Receiver.WaitFor;Check((Joins=1) and (Destroyed=1),'join cleanup');Exit;
      end;
      if Receiver.Finished then begin
        Check(((Mode='no-credential') or (Mode='no-quic') or (Mode='join-failure') or (Mode='relay-failure')),'unexpected finish: '+Detail);
        Check(State=prsFailed,'failure state missing');
        Check(Destroyed=Joins,'failed attempt leaked network');Exit;
      end;
      if GotOffer and (Mode<>'no-quic') then begin
        Check((Joins=1) and (Relays=1),'replay or relay count');
        Receiver.MarkSessionUnderway;
        { A late signed departure must not stop an already active QUIC session. }
        Dial.CancelPendingAdmission;Dial.WaitFor;FreeAndNil(Dial);
        Tick:=GetTickCount64;
        repeat Sleep(20);State:=Receiver.Snapshot(Detail);until GetTickCount64-Tick>Idle+200;
        Check((State=prsActive) and not Receiver.Finished,'peer departure/idle timer killed QUIC session');
        Receiver.Cancel;Receiver.WaitFor;Check(Destroyed=1,'session end leaked network');Exit;
      end;
      if (Mode='lan-active') and (GetTickCount64+14000>Deadline) then begin
        Check((Joins=0) and (State=prsActive),'LAN activity did not suspend admission');Exit;
      end;
      Sleep(10);
    until GetTickCount64>=Deadline;
    raise Exception.Create(Mode+': timed out: '+Detail);
  finally
    if Assigned(Dial) then begin Dial.Cancel;Dial.WaitFor;Dial.Free;end;
    Receiver.Free;Admission.Free;Throttle.Free;SecureClearBytes(Key);
  end;
end;
const Cases:array[0..14] of string=(
  'notify-nostr','notify-ntfy','idle-cancel','success','fallback','disjoint',
  'wrong-password','invalid-proof','cancel-password','cancel-join',
  'join-failure','relay-failure','no-credential','no-quic','lan-active');
var Seed,PublicKey:TBytes;CaseName:string;
begin
  try
    if ParamStr(1)<>'' then Crypto:=TOpaqueCryptoLibrary.Create(ParamStr(1))
    else Crypto:=TOpaqueCryptoLibrary.Create(IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+'letsassist_crypto.dll');
    Crypto.GenerateSigningKey(Seed,PublicKey);ReceiverSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
    Crypto.GenerateSigningKey(Seed,PublicKey);AssistantSigner:=TLetsAssistDeviceSigner.Create(Crypto,Seed);SecureClearBytes(Seed);
    ID:=PublicIdentity(Crypto,ReceiverSigner.DeviceKey);
    for CaseName in Cases do begin
      if (ParamStr(2)='') or (ParamStr(2)=CaseName) then begin
        RunCase(CaseName);WriteLn('PASS public receiver: ',CaseName);Flush(Output);
      end;
    end;
  except on E:Exception do begin WriteLn(StdErr,E.Message);ExitCode:=1;end;end;
  ReceiverSigner:=nil;AssistantSigner:=nil;Crypto.Free;
end.
