unit MacPublicDial;
{$mode objfpc}{$H+}
interface
uses LetsAssistNativePublicDial,LetsAssistRendezvousIntf;
type
  TMacPublicDialState=TNativePublicDialState;
  TMacPublicDial=TNativePublicDial;
const
  pdsConnecting=LetsAssistNativePublicDial.pdsConnecting;
  pdsAwaitingPassword=LetsAssistNativePublicDial.pdsAwaitingPassword;
  pdsAuthenticating=LetsAssistNativePublicDial.pdsAuthenticating;
  pdsGranted=LetsAssistNativePublicDial.pdsGranted;
  pdsFailed=LetsAssistNativePublicDial.pdsFailed;
  pdsCancelled=LetsAssistNativePublicDial.pdsCancelled;
function CreateMacRendezvousTransport:IRendezvousTransport;
function CreateMacInteractiveRendezvousTransport:IRendezvousTransport;
implementation
function CreateMacRendezvousTransport:IRendezvousTransport;
begin Result:=CreateNativeRendezvousTransport;end;
function CreateMacInteractiveRendezvousTransport:IRendezvousTransport;
begin Result:=CreateNativeInteractiveRendezvousTransport;end;
end.
