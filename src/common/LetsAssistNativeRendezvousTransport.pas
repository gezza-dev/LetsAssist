unit LetsAssistNativeRendezvousTransport;
{$mode objfpc}{$H+}
interface
uses LetsAssistRendezvousIntf;
function NativeHTTPRuntime:string;
function CreateNativeRendezvousTransport:IRendezvousTransport;
function CreateNativeInteractiveRendezvousTransport:IRendezvousTransport;
implementation
uses SysUtils,LetsAssistNativeHttpTransport;
function NativeHTTPRuntime:string;
begin
  {$IF defined(DARWIN)}
  Result:=ExpandFileName(ExtractFilePath(ParamStr(0))+'../Frameworks/libletsassist_http.dylib');
  {$ELSEIF defined(LINUX)}
  Result:=ExtractFilePath(ParamStr(0))+'libLetsAssistNetBird.so';
  {$ELSE}
  {$FATAL Native rendezvous HTTP runtime requires an explicit platform adapter}
  {$ENDIF}
end;
function CreateNativeRendezvousTransport:IRendezvousTransport;
begin Result:=TNativeHttpTransport.Create(NativeHTTPRuntime,False,16384);end;
function CreateNativeInteractiveRendezvousTransport:IRendezvousTransport;
begin Result:=TNativeHttpTransport.Create(NativeHTTPRuntime,False,16384,10000,True);end;
end.
