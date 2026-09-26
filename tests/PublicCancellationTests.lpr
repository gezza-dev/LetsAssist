program PublicCancellationTests;
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF} Classes,SysUtils,LetsAssistCrypto,
 LetsAssistDeviceSigner,LetsAssistRendezvousIntf,LetsAssistRendezvousClient,
 LetsAssistRendezvousRouter,LetsAssistPublicRendezvous,
 LetsAssistPublicRendezvousCodec,PublicRendezvousFixture;
procedure Check(B:Boolean;const Why:string);
begin if not B then raise Exception.Create(Why);end;
var C:TOpaqueCryptoLibrary;RS,TS:IRendezvousSigner;Seed,Key:TBytes;ID:string;
procedure Run(B:TPublicBackend);
var R,T:TRendezvousRouter;RT,TT:IRendezvousTransport;E:TRendezvousEvent;
 Factory:TPublicTransportFactory;Round:Integer;Deadline,Started:QWord;
 Ready,Gone:Boolean;Binding,OldBinding:string;
begin
 R:=nil;T:=nil;
 if B=pbNostr then Factory:=@NostrFixtureTransport else Factory:=@FixtureTransport;
 RT:=TPublicRendezvousTransport.Create(C,RS,B,rrReceiver,ID,Factory,nil,'wss://cancel.fixture');
 if B=pbNostr then R:=TRendezvousRouter.Create('public://rendezvous',ID,rrReceiver,'',RT,nil,RS,20000)
 else R:=TRendezvousRouter.Create('public://rendezvous',ID,rrReceiver,'',nil,RT,RS,20000);
 try
  for Round:=1 to 2 do begin
   TT:=TPublicRendezvousTransport.Create(C,TS,B,rrAssistant,ID,Factory,nil,'wss://cancel.fixture');
   if B=pbNostr then T:=TRendezvousRouter.Create('public://rendezvous',ID,rrAssistant,'',TT,nil,TS,20000)
   else T:=TRendezvousRouter.Create('public://rendezvous',ID,rrAssistant,'',nil,TT,TS,20000);
   Ready:=False;Deadline:=GetTickCount64+20000;
   repeat
    while R.NextEvent(E) do begin
     Check(E.Kind<>rekPeerGone,'unexpected departure during reconnect');
     if E.Kind=rekSessionRequest then begin Binding:=E.Binding;R.SendEnvelope('admit-offer fixture');end;
    end;
    while T.NextEvent(E) do if (E.Kind=rekEnvelope) and (E.Payload='admit-offer fixture') then Ready:=True;
    if not Ready then Sleep(10);
   until Ready or (GetTickCount64>=Deadline);
   Check(Ready,'password prompt offer not delivered');
   if Round=2 then begin
    Check(Binding<>OldBinding,'attempt binding reused');
    FixtureReplayLastBye;
    Deadline:=GetTickCount64+600;
    repeat
     while R.NextEvent(E) do Check(E.Kind<>rekPeerGone,'stale signed bye cancelled the new attempt');
     Sleep(10);
    until GetTickCount64>=Deadline;
   end;
   Started:=GetTickCount64;T.CancelPendingAdmission;T.Cancel;
   Check(GetTickCount64-Started<100,'cancel blocked caller');
   Gone:=False;Deadline:=Started+3000;
   repeat
    while R.NextEvent(E) do if E.Kind=rekPeerGone then begin
     Check(E.Binding=Binding,'departure belongs to another binding');Gone:=True;
    end;
    if not Gone then Sleep(10);
   until Gone or (GetTickCount64>=Deadline);
   Check(Gone,'signed cancellation not received within three seconds');
   WriteLn('PASS backend=',Ord(B),' round=',Round,' peer notification ms=',GetTickCount64-Started);
   T.WaitFor;FreeAndNil(T);OldBinding:=Binding;
  end;
 finally
  if Assigned(T) then begin T.Cancel;T.WaitFor;T.Free;end;
  R.Cancel;R.WaitFor;R.Free;
 end;
end;
begin
 C:=TOpaqueCryptoLibrary.Create(ExtractFilePath(ParamStr(0))+'letsassist_crypto.dll');
 try
  C.GenerateSigningKey(Seed,Key);RS:=TLetsAssistDeviceSigner.Create(C,Seed);SecureClearBytes(Seed);
  C.GenerateSigningKey(Seed,Key);TS:=TLetsAssistDeviceSigner.Create(C,Seed);SecureClearBytes(Seed);
  ID:=PublicIdentity(C,RS.DeviceKey);
  Run(pbNostr);Run(pbNtfy);
  WriteLn('PASS signed cancellation, duplicate delivery, stale bye rejection and reconnect on Nostr/ntfy');
 finally RS:=nil;TS:=nil;C.Free;end;
end.
