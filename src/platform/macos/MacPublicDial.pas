unit MacPublicDial;
{$mode objfpc}{$H+}
interface
uses SysUtils,LetsAssistCrypto,LetsAssistRendezvousClient,LetsAssistRendezvousIntf,
  LetsAssistPublicRendezvous,LetsAssistPublicDial,LetsAssistAdmissionSession;
type
  TMacPublicDialState=TPublicDialState;
  TMacPublicDial=class(TPublicDialSession)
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
function CreateMacRendezvousTransport:IRendezvousTransport;
function CreateMacInteractiveRendezvousTransport:IRendezvousTransport;
implementation
uses MacHttpTransport,LetsAssistRendezvousPresence;
function CreateMacRendezvousTransport:IRendezvousTransport;
begin
  Result:=TMacHttpTransport.Create(ExpandFileName(ExtractFilePath(ParamStr(0))+
    '../Frameworks/libletsassist_http.dylib'),False,16384);
end;
function CreateMacInteractiveRendezvousTransport:IRendezvousTransport;
begin
  Result:=TMacHttpTransport.Create(ExpandFileName(ExtractFilePath(ParamStr(0))+
    '../Frameworks/libletsassist_http.dylib'),False,16384,10000,True);
end;
constructor TMacPublicDial.Create(Crypto:TOpaqueCryptoLibrary;Signer:IRendezvousSigner;
  const ID,LocalName:string;PrimaryFactory:TPublicTransportFactory;
  BackupFactory:TPublicTransportFactory;const Relays:string;ProbeTimeout,AnswerTimeout:Cardinal);
begin
  if not Assigned(PrimaryFactory) then PrimaryFactory:=@CreateMacInteractiveRendezvousTransport;
  if not Assigned(BackupFactory) then BackupFactory:=@CreateMacInteractiveRendezvousTransport;
  inherited Create(Crypto,Signer,ID,LocalName,PrimaryFactory,BackupFactory,Relays,ProbeTimeout,AnswerTimeout);
end;
end.
