program PublicRendezvousProbe;
{$mode objfpc}{$H+}
uses Classes,SysUtils,Windows,LetsAssistCrypto,LetsAssistDeviceSigner,LetsAssistAdmission,
 LetsAssistRendezvousIntf,LetsAssistRendezvousClient,LetsAssistRendezvousRouter,
 LetsAssistPublicRendezvous,LetsAssistPublicRendezvousCodec,WindowsWinHttpTransport,PublicRendezvousFixture;
function Factory:IRendezvousTransport;
begin Result:=TWindowsWinHttpTransport.Create('LetsAssist-public-rendezvous-test',False,16384);end;
procedure Check(V:Boolean;const Why:string);begin if not V then raise Exception.Create(Why);end;
var C:TOpaqueCryptoLibrary;RS,TS:IRendezvousSigner;S,P:TBytes;ID,Binding,Mode:string;
 R,T:TRendezvousRouter;RA,TA:TAdmissionExchange;E:TRendezvousEvent;Out_:UTF8String;
 Round,Rounds,Received:Integer;ProbeTimeout:Cardinal;Deadline,StartTick:QWord;Granted:Boolean;Primary:IRendezvousTransport;BackendFactory:TPublicTransportFactory;
begin
 C:=nil;R:=nil;T:=nil;RA:=nil;TA:=nil;
 try
  C:=TOpaqueCryptoLibrary.Create(ExtractFilePath(ParamStr(0))+'letsassist_crypto.dll');
  C.GenerateSigningKey(S,P);RS:=TLetsAssistDeviceSigner.Create(C,S);SecureClearBytes(S);
  C.GenerateSigningKey(S,P);TS:=TLetsAssistDeviceSigner.Create(C,S);SecureClearBytes(S);
  ID:=PublicIdentity(C,RS.DeviceKey);Mode:=ParamStr(1);BackendFactory:=@Factory;
  ProbeTimeout:=8000;if Mode='fixture' then begin BackendFactory:=@FixtureTransport;ProbeTimeout:=1000;end;

  if Mode='ntfy' then Primary:=nil else if Mode='fixture' then Primary:=TPublicRendezvousTransport.Create(C,RS,pbNostr,rrReceiver,ID,@UnreachableTransport)
  else Primary:=TPublicRendezvousTransport.Create(C,RS,pbNostr,rrReceiver,ID,@Factory);
  R:=TRendezvousRouter.Create('public://rendezvous',ID,rrReceiver,'',Primary,
   TPublicRendezvousTransport.Create(C,RS,pbNtfy,rrReceiver,ID,BackendFactory),RS,ProbeTimeout);
  Sleep(2500);Rounds:=1;if Mode='fixture' then Rounds:=2;
  for Round:=1 to Rounds do begin
  RA:=TAdmissionExchange.Create(C,adReceiver,'test receiver');TA:=TAdmissionExchange.Create(C,adAssistant,'test technician');
  if Mode='ntfy' then Primary:=nil else if Mode='fixture' then Primary:=TPublicRendezvousTransport.Create(C,TS,pbNostr,rrAssistant,ID,@UnreachableTransport)
  else Primary:=TPublicRendezvousTransport.Create(C,TS,pbNostr,rrAssistant,ID,@Factory);
  T:=TRendezvousRouter.Create('public://rendezvous',ID,rrAssistant,'',Primary,
   TPublicRendezvousTransport.Create(C,TS,pbNtfy,rrAssistant,ID,BackendFactory),TS,ProbeTimeout);
  Granted:=False;StartTick:=GetTickCount64;Deadline:=StartTick+45000;
  while GetTickCount64<Deadline do begin
   while R.NextEvent(E) do begin
    if E.Kind=rekSessionRequest then begin
     Binding:=E.Binding;Check(Binding<>'','Missing receiver binding');RA.BindTransport(Binding);
     Check(RA.Open('test1234',Out_),'Receiver admission failed');R.SendEnvelope(Out_);
    end else if (E.Kind=rekEnvelope) then begin
     Check(E.Binding=Binding,'Receiver binding changed');RA.Accept(E.Payload,Out_);
     Check(not(RA.Step in [adsFailed,adsRefused]),'Receiver refused admission: '+RA.Detail);
     if Out_<>'' then R.SendEnvelope(Out_);
    end;
   end;
   while T.NextEvent(E) do begin
    if E.Kind=rekEnvelope then begin
     Check(E.Binding=Binding,'Peers disagree on transport binding');TA.BindTransport(E.Binding);TA.Accept(E.Payload,Out_);
     if TA.Step=adsAwaitingPassword then Check(TA.SupplyPassword('test1234',Out_),'Password input failed');
     Check(not(TA.Step in [adsFailed,adsRefused]),'Technician admission failed: '+TA.Detail);
     if Out_<>'' then T.SendEnvelope(Out_);
     if TA.Step=adsGranted then Granted:=True;
    end;
   end;
   if Granted then Break;Sleep(10);
  end;
  Check(Granted and (RA.Step=adsGranted),'Timed out: '+T.RouteDescription);
  Check(BytesHex(RA.SessionKey)=BytesHex(TA.SessionKey),'Session keys differ');
  WriteLn('PASS native admission ',T.RouteDescription,' in ',GetTickCount64-StartTick,' ms; shared keys and binding match');
  if Mode='fixture' then FixtureReorderNext;
  T.SendEnvelope(SealPublicPayload(C,TA.SessionKey,'ordered-first'));
  T.SendEnvelope(SealPublicPayload(C,TA.SessionKey,'ordered-second'));
  Received:=0;Deadline:=GetTickCount64+10000;
  repeat
   while R.NextEvent(E) do if E.Kind=rekEnvelope then begin
    Inc(Received);Out_:=OpenPublicPayload(C,RA.SessionKey,E.Payload);
    if Received=1 then Check(Out_='ordered-first','First endpoint out of order')
    else if Received=2 then Check(Out_='ordered-second','Second endpoint out of order')
    else Check(False,'Duplicate endpoint delivered');
   end;
   Sleep(10);
  until (Received=2) or (GetTickCount64>=Deadline);
  Check(Received=2,'Encrypted endpoint delivery timed out');
  WriteLn('PASS encrypted ordered endpoints, round ',Round);
  T.Cancel;T.WaitFor;FreeAndNil(T);FreeAndNil(RA);FreeAndNil(TA);
  end;
 except on E_:Exception do begin WriteLn('FAIL ',E_.Message);ExitCode:=1;end;end;
 if Assigned(T) then begin T.Cancel;T.WaitFor;T.Free;end;
 if Assigned(R) then begin R.Cancel;R.WaitFor;R.Free;end;
 RA.Free;TA.Free;RS:=nil;TS:=nil;Primary:=nil;C.Free;
end.
