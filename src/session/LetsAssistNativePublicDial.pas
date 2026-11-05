unit LetsAssistNativePublicDial;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,
  LetsAssistPublicRendezvous,LetsAssistPublicDial,LetsAssistAdmissionSession;
type
  TNativePublicDialState=TPublicDialState;
  TNativePublicDial=class(TPublicDialSession)
    constructor Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
      const ID,LocalName:string;PrimaryFactory:TPublicTransportFactory=nil;
      BackupFactory:TPublicTransportFactory=nil;const Relays:string='';
      ProbeTimeout:Cardinal=8000;AnswerTimeout:Cardinal=PUBLIC_DIAL_ANSWER_TIMEOUT_MS);
  end;
const
  pdsConnecting=LetsAssistPublicDial.pdsConnecting;
  pdsAwaitingPassword=LetsAssistPublicDial.pdsAwaitingPassword;
  pdsAuthenticating=LetsAssistPublicDial.pdsAuthenticating;
  pdsGranted=LetsAssistPublicDial.pdsGranted;
  pdsFailed=LetsAssistPublicDial.pdsFailed;
  pdsCancelled=LetsAssistPublicDial.pdsCancelled;
function CreateNativeRendezvousTransport:IRendezvousTransport;
function CreateNativeInteractiveRendezvousTransport:IRendezvousTransport;
implementation
uses LetsAssistNativeRendezvousTransport,LetsAssistRendezvousPresence;
function CreateNativeRendezvousTransport:IRendezvousTransport;
begin
  Result:=LetsAssistNativeRendezvousTransport.CreateNativeRendezvousTransport;
end;
function CreateNativeInteractiveRendezvousTransport:IRendezvousTransport;
begin
  Result:=LetsAssistNativeRendezvousTransport.CreateNativeInteractiveRendezvousTransport;
end;
constructor TNativePublicDial.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const ID,LocalName:string;PrimaryFactory:TPublicTransportFactory;
  BackupFactory:TPublicTransportFactory;const Relays:string;ProbeTimeout,AnswerTimeout:Cardinal);
begin
  if not Assigned(PrimaryFactory) then PrimaryFactory:=@CreateNativeInteractiveRendezvousTransport;
  if not Assigned(BackupFactory) then BackupFactory:=@CreateNativeInteractiveRendezvousTransport;
  inherited Create(Crypto,Signer,ID,LocalName,PrimaryFactory,BackupFactory,Relays,ProbeTimeout,AnswerTimeout);
end;
end.
