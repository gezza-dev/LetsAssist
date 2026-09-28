program ReceiverRendezvousTests;
{$mode objfpc}{$H+}
uses SysUtils,LetsAssistCrypto,LetsAssistAdmission,LetsAssistAdmissionSession,
  LetsAssistReceiverRendezvous,LetsAssistAuthenticationThrottle,LetsAssistNetworkCredential,
  LetsAssistPublicRendezvousCodec;
procedure Check(Value:Boolean;const Why:string);
begin if not Value then raise Exception.Create(Why);end;
procedure TestCycle(Crypto:TOpaqueCryptoLibrary;BadPassword:Boolean);
var A,R:TAdmissionSession;C:TReceiverRendezvous;T:TAuthenticationThrottle;
  Offer,Reply,Request,Proof,Envelope,Plain:UTF8String;Step:TAdmissionStep;
  Credential,Received:TNetworkCredential;Password:string;
begin
  A:=TAdmissionSession.Create;R:=TAdmissionSession.Create;T:=TAuthenticationThrottle.Create;
  C:=TReceiverRendezvous.Create(R,T,2000);
  try
    Check(C.Open(Crypto,'receiver','','test1234',100,Reply)=rrInvalidBinding,'Empty binding accepted');
    Check(C.Open(Crypto,'receiver','nostr:first','',100,Reply)=rrNoPassword,'Missing password accepted');
    Check(C.Open(Crypto,'receiver','nostr:first','test1234',100,Offer)=rrOpened,'Open failed');
    Check(C.Open(Crypto,'receiver','nostr:first','test1234',100,Reply)=rrBusy,'Duplicate reset an offer');
    Check(C.Open(Crypto,'receiver','ntfy:second','test1234',100,Offer)=rrOpened,'Unanswered route fallback failed');
    A.BeginAssistant(Crypto,'assistant',100);
    Check(A.Accept(Offer,'ntfy:second',Reply)=adsAwaitingPassword,'Offer not received');
    Password:='test1234';if BadPassword then Password:='wrong123';
    Check(A.SupplyPassword(Password,100,Request),'Password not accepted');
    Check(not C.Accept(Request,'nostr:first',100,Step,Reply),'Cross-attempt request accepted');
    Check(C.Accept(Request,'ntfy:second',100,Step,Reply),'Request rejected');
    Check(C.Open(Crypto,'receiver','third:route','test1234',100,Offer)=rrBusy,'Route changed during authentication');
    A.Accept(Reply,'ntfy:second',Proof);
    if BadPassword then begin
      { A bad password may already fail at the assistant; the invalid proof must
        never grant the receiver or allow a credential. }
      if Proof='' then Proof:='admit-proof AA==';
      C.Accept(Proof,'ntfy:second',100,Step,Reply);
      Check((C.Phase=rcRefused) and (T.FailureCount=1),'Refusal not counted once');
      Check(not C.Accept(Proof,'ntfy:second',100,Step,Reply),'Refusal replay processed');
      Check(T.FailureCount=1,'Refusal counted twice');
      Check(not C.Expired(1099) and C.Expired(1100),'Refusal drain deadline');
      C.Reset;
      Check(C.Open(Crypto,'receiver','fourth:route','test1234',100,Reply)=rrThrottled,'Throttle lost on reset');
      Exit;
    end;
    Check(C.Accept(Proof,'ntfy:second',100,Step,Reply) and (Step=adsGranted),'Proof not granted');
    Check(A.Accept(Reply,'ntfy:second',Proof)=adsGranted,'Grant not received');
    Check(C.LocalOffer(Crypto,'192.0.2.1',45999,Envelope),'Local offer missing');
    Check(A.OpenEndpoint(Crypto,Envelope,'ntfy:second',Plain)=eerAccepted,'Authenticated endpoint rejected');
    Check(Plain='address 192.0.2.1 45999','Local offer changed');
    Check(A.OpenEndpoint(Crypto,Envelope,'nostr:first',Plain)=eerUnauthenticated,'Cross-route endpoint accepted');
    Check(A.OpenEndpoint(Crypto,'overlay 100.64.0.1 45820','ntfy:second',Plain)=eerUnsealed,'Plain endpoint accepted');
    A.ReleaseExchange;R.ReleaseExchange;
    Check(A.OpenEndpoint(Crypto,Envelope,'ntfy:second',Plain)=eerAccepted,'Released exchange lost endpoint binding');
    Check(not C.Expired(2099) and C.Expired(2100),'Credential wait deadline');
    Credential:=Default(TNetworkCredential);Credential.SetupKey:='fixture-one-use';
    Credential.ManagementUrl:='https://management.invalid';
    Envelope:=SealNetworkCredential(Crypto,A.SessionKey,'123456789012',Credential);
    Check(not C.TakeCredential(Crypto,'123456789012',Envelope,'nostr:first',200,Received),'Cross-route credential accepted');
    Check(not C.TakeCredential(Crypto,'999999999999',Envelope,'ntfy:second',200,Received),'Wrong recipient accepted');
    Check(C.TakeCredential(Crypto,'123456789012',Envelope,'ntfy:second',200,Received),'Credential rejected');
    Check(Received.SetupKey=Credential.SetupKey,'Credential changed');
    SecureClearString(Received.SetupKey);
    Check(not C.TakeCredential(Crypto,'123456789012',Envelope,'ntfy:second',201,Received),'Credential replay rejoined');
    Check(not C.PeerGone and (C.Phase=rcJoining),'Signalling departure interrupted QUIC preparation');
    Check(not C.Expired(2199) and C.Expired(2200),'Join deadline');
    C.MarkUnderway;Check(not C.Expired(1000000),'Active QUIC expired');
    Check(C.Open(Crypto,'receiver','new:route','test1234',5000,Reply)=rrBusy,'New admission during active session');
    C.Reset;A.Reset;Check((Length(R.SessionKey)=0) and not C.Busy,'Reset retained receiver state');
    Check(A.OpenEndpoint(Crypto,Envelope,'ntfy:second',Plain)<>eerAccepted,'Old endpoint accepted after reset');
    Check(C.Open(Crypto,'receiver','fresh:route','test1234',10000,Reply)=rrOpened,'Receiver did not reopen');
    Check(C.PeerGone and not C.Busy and (Length(R.SessionKey)=0),'Pending departure retained state');
  finally C.Free;T.Free;R.Free;A.Free;end;
end;
var Crypto:TOpaqueCryptoLibrary;LibraryPath:string;
begin
  LibraryPath:=ParamStr(1);
  if LibraryPath='' then LibraryPath:=IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)))+'letsassist_crypto.dll';
  Crypto:=TOpaqueCryptoLibrary.Create(LibraryPath);
  try
    TestCycle(Crypto,False);TestCycle(Crypto,True);
    WriteLn('PASS shared receiver: fallback, binding, one-shot credential, pending/active lifetime, throttle, deadlines and reconnect');
    WriteLn('PASS shared endpoint gate: authenticated route, plaintext rejection and retained/reset key lifetime');
  finally Crypto.Free;end;
end.
