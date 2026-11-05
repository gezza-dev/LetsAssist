unit MacInternetSession;
{$mode objfpc}{$H+}
interface
uses LetsAssistPosixInternetSession;
type
  TMacInternetState=TPosixInternetState;
  TMacInternetSession=TPosixInternetSession;
const
  misLookingUp=LetsAssistPosixInternetSession.misLookingUp;
  misPassword=LetsAssistPosixInternetSession.misPassword;
  misAuthenticating=LetsAssistPosixInternetSession.misAuthenticating;
  misPreparing=LetsAssistPosixInternetSession.misPreparing;
  misPreparingProxy=LetsAssistPosixInternetSession.misPreparingProxy;
  misReady=LetsAssistPosixInternetSession.misReady;
  misStopping=LetsAssistPosixInternetSession.misStopping;
  misStopped=LetsAssistPosixInternetSession.misStopped;
  misFailed=LetsAssistPosixInternetSession.misFailed;
function ParseMacOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
implementation
function ParseMacOverlayEndpoint(const Payload:UTF8String;out Host:string;out Port:Word):Boolean;
begin Result:=ParsePosixOverlayEndpoint(Payload,Host,Port);end;
end.
