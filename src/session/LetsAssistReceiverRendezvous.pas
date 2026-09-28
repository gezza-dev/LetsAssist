unit LetsAssistReceiverRendezvous;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistAdmission,LetsAssistAdmissionSession,
  LetsAssistAuthenticationThrottle,LetsAssistNetworkCredential,LetsAssistOverlaySession;
type
  TReceiverPhase=(rcIdle,rcPassword,rcCredential,rcJoining,rcWaiting,rcActive,rcRefused);
  TReceiverRequest=(rrOpened,rrBusy,rrThrottled,rrNoPassword,rrInvalidBinding,rrOpenFailed);
  { Single-owner controller. The GUI queue and the worker call the same policy;
    their adapters provide scheduling, transport and presentation, not admission
    decisions. Admission/throttle are borrowed and outlive this controller. }
  TReceiverRendezvous=class
  private
    FAdmission:TAdmissionSession;
    FThrottle:TAuthenticationThrottle;
    FPhase:TReceiverPhase;
    FBinding:string;
    FAuthenticationStarted:Boolean;
    FDeadline:QWord;
    FIdleTimeout:Cardinal;
  public
    constructor Create(Admission:TAdmissionSession;Throttle:TAuthenticationThrottle;
      IdleTimeout:Cardinal=OVERLAY_IDLE_TIMEOUT_MS);
    function Open(Crypto:TOpaqueCryptoLibrary;const LocalName:UTF8String;
      const Binding,Password:string;NowTick:QWord;out Reply:UTF8String):TReceiverRequest;
    function Accept(const Envelope:UTF8String;const Binding:string;NowTick:QWord;
      out Step:TAdmissionStep;out Reply:UTF8String):Boolean;
    function TakeCredential(Crypto:TOpaqueCryptoLibrary;const ID:string;
      const Envelope:UTF8String;const Binding:string;NowTick:QWord;
      out Credential:TNetworkCredential):Boolean;
    function OfferOverlay(Crypto:TOpaqueCryptoLibrary;Overlay:TOverlaySession;
      const Binding:string;ListenPort:Word;NowTick:QWord;out Envelope:UTF8String):Boolean;
    function LocalOffer(Crypto:TOpaqueCryptoLibrary;const Address:string;
      Port:Word;out Envelope:UTF8String):Boolean;
    function PeerGone:Boolean;
    procedure MarkUnderway;
    function Expired(NowTick:QWord):Boolean;
    function Busy:Boolean;
    procedure Reset;
    property Phase:TReceiverPhase read FPhase;
    property Binding:string read FBinding;
  end;
implementation
uses LetsAssistPublicRendezvousCodec,LetsAssistOverlayNetwork;
constructor TReceiverRendezvous.Create(Admission:TAdmissionSession;
  Throttle:TAuthenticationThrottle;IdleTimeout:Cardinal);
begin
  inherited Create;
  if not Assigned(Admission) or not Assigned(Throttle) or (IdleTimeout=0) then
    raise Exception.Create('Invalid receiver rendezvous controller');
  FAdmission:=Admission;FThrottle:=Throttle;FIdleTimeout:=IdleTimeout;
end;
procedure TReceiverRendezvous.Reset;
begin
  FAdmission.Reset;FPhase:=rcIdle;FBinding:='';FDeadline:=0;FAuthenticationStarted:=False;
end;
function TReceiverRendezvous.Busy:Boolean;
begin Result:=FPhase<>rcIdle;end;
function TReceiverRendezvous.Open(Crypto:TOpaqueCryptoLibrary;const LocalName:UTF8String;
  const Binding,Password:string;NowTick:QWord;out Reply:UTF8String):TReceiverRequest;
begin
  Reply:='';
  if Binding='' then Exit(rrInvalidBinding);
  { A relay fallback may replace an unanswered offer. Once authentication has
    started, another route must never take ownership of this attempt. }
  if Busy and ((FPhase<>rcPassword) or FAuthenticationStarted or (Binding=FBinding)) then Exit(rrBusy);
  if not FThrottle.CanAttempt(NowTick) then Exit(rrThrottled);
  if Password='' then Exit(rrNoPassword);
  Reset;FBinding:=Binding;
  if not FAdmission.OpenReceiver(Crypto,LocalName,Binding,Password,Reply) then Exit(rrOpenFailed);
  FPhase:=rcPassword;Result:=rrOpened;
end;
function TReceiverRendezvous.Accept(const Envelope:UTF8String;const Binding:string;
  NowTick:QWord;out Step:TAdmissionStep;out Reply:UTF8String):Boolean;
begin
  Step:=adsIdle;Reply:='';Result:=False;
  if (FPhase<>rcPassword) or (Binding<>FBinding) or
    not Assigned(FAdmission.Exchange) or not IsAdmissionEnvelope(Envelope) then Exit;
  FAuthenticationStarted:=True;
  Step:=FAdmission.Accept(Envelope,Binding,Reply);Result:=True;
  case Step of
    adsGranted:begin
      FThrottle.RecordSuccess;FPhase:=rcCredential;FDeadline:=NowTick+FIdleTimeout;
    end;
    adsRefused,adsFailed:begin
      FThrottle.RecordFailure(NowTick);FPhase:=rcRefused;
      { Allow the final refusal to leave before retiring the attempt. }
      FDeadline:=NowTick+1000;
    end;
  end;
end;
function TReceiverRendezvous.TakeCredential(Crypto:TOpaqueCryptoLibrary;const ID:string;
  const Envelope:UTF8String;const Binding:string;NowTick:QWord;
  out Credential:TNetworkCredential):Boolean;
begin
  Credential:=Default(TNetworkCredential);Result:=False;
  if (FPhase<>rcCredential) or (Binding<>FBinding) or
    (Length(FAdmission.SessionKey)=0) or not IsNetworkCredentialEnvelope(Envelope) then Exit;
  try Credential:=OpenNetworkCredential(Crypto,FAdmission.SessionKey,ID,Envelope);
  except on ENetworkCredential do Exit;end;
  { Claim before invoking any network adapter: duplicate/reentrant deliveries
    cannot create another join or replace the authenticated credential. }
  FPhase:=rcJoining;FDeadline:=NowTick+FIdleTimeout;Result:=True;
end;
function TReceiverRendezvous.LocalOffer(Crypto:TOpaqueCryptoLibrary;const Address:string;
  Port:Word;out Envelope:UTF8String):Boolean;
begin
  Envelope:='';Result:=(FPhase=rcCredential) and (Address<>'') and (Port<>0) and
    (Length(FAdmission.SessionKey)>0);
  if Result then Envelope:=SealPublicPayload(Crypto,FAdmission.SessionKey,
    UTF8String('address '+Address+' '+IntToStr(Port)));
end;
function TReceiverRendezvous.OfferOverlay(Crypto:TOpaqueCryptoLibrary;Overlay:TOverlaySession;
  const Binding:string;ListenPort:Word;NowTick:QWord;out Envelope:UTF8String):Boolean;
var Payload:UTF8String;
begin
  Envelope:='';Result:=False;
  if FPhase<>rcJoining then Exit;
  if Binding<>FBinding then
    raise Exception.Create('Receiver rendezvous attempt changed before the overlay offer');
  if not Assigned(Overlay) or not Overlay.PrepareReceiver(ListenPort,Payload) then Exit;
  Envelope:=SealPublicPayload(Crypto,FAdmission.SessionKey,Payload);
  FPhase:=rcWaiting;FDeadline:=NowTick+FIdleTimeout;Result:=True;
end;
function TReceiverRendezvous.PeerGone:Boolean;
begin
  { Once joining, QUIC may already be in flight and its authenticated session
    owns the lifetime. Public-channel detachment must not tear it down. }
  Result:=FPhase in [rcPassword,rcCredential,rcRefused];
  if Result then Reset;
end;
procedure TReceiverRendezvous.MarkUnderway;
begin FPhase:=rcActive;FDeadline:=0;end;
function TReceiverRendezvous.Expired(NowTick:QWord):Boolean;
begin Result:=OverlayHasBeenIdleTooLong(FDeadline,NowTick,FPhase=rcActive);end;
end.
