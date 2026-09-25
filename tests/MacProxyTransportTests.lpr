program MacProxyTransportTests;
{$mode objfpc}{$H+}
uses cthreads, Classes, SysUtils, LetsAssistProxySettings, LetsAssistNativeProxy,
  LetsAssistSettingsStore, MacHttpTransport, LetsAssistHttpIntf, LetsAssistRendezvousIntf;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
var Settings:TProxySettings;Path,Base,SecureBase,SocketBase:string;Response:UTF8String;
  Transport:IRendezvousTransport;Client:IHttpClient;Socket:IRendezvousSocket;
procedure Apply;
begin SaveProxySettings(Path,Settings);InitializeProxySettings(Path);ConfigureNativeProxy;end;
procedure RoundTrip;
begin
  Socket:=Transport.OpenSocket(SocketBase+'/ws');Check(Assigned(Socket),'WebSocket through proxy: '+Transport.LastError);
  Socket.SendText('proxy-test');
  Check((Socket.ReceiveText(3000,Response)=rrMessage) and (Response='proxy-test'),'WebSocket echo');
  Socket.Close;Socket:=nil;
  if Settings.Mode<>pmDirect then
    Check(Client.Send('GET',SecureBase+'/proxy-check','','',Response)=0,'Untrusted origin TLS accepted')
  else begin
    Check(Client.Send('GET',Base+'/proxy-check','','',Response)=200,'Direct HTTP');
    Check(Response='proxy-ok','Origin received proxy credential');
  end;
end;
begin
 try
  Path:=IncludeTrailingPathDelimiter(ParamStr(2));EnableUnifiedSettings(Path);Path:=Path+'proxy-v1.txt';
  Base:=ParamStr(3);SecureBase:=StringReplace(ParamStr(4),'127.0.0.1','proxy-fixture.invalid',[]);
  SocketBase:=StringReplace(Base,'127.0.0.1','proxy-fixture.invalid',[]);
  Transport:=TMacHttpTransport.Create(ParamStr(1),False,4096,3000);
  Check(Supports(Transport,IHttpClient,Client),'HTTP interface');
  Settings:=Default(TProxySettings);Settings.Mode:=pmManual;Settings.Host:='127.0.0.1';
  Settings.Port:=ParamStr(5);Settings.ProxyType:=ptHttp;
  Settings.UserName:='fixture-user';Settings.Password:='fixture-password';Apply;RoundTrip;
  Settings.Password:='wrong';Apply;
  Socket:=Transport.OpenSocket(SocketBase+'/ws');Check(Socket=nil,'Bad proxy credential bypassed');
  Settings.Password:='fixture-password';Settings.ProxyType:=ptHttps;Settings.Port:=ParamStr(6);Apply;
  Socket:=Transport.OpenSocket(SocketBase+'/ws');Check(Socket=nil,'Untrusted proxy TLS accepted');
  Settings.SkipTLSVerify:=True;Apply;RoundTrip;
  Check(Client.Send('GET',SecureBase+'/proxy-check','','',Response)=0,'Proxy opt-out disabled origin TLS verification');
  Settings.ProxyType:=ptSocks5;Settings.Port:=ParamStr(7);Settings.SkipTLSVerify:=False;Apply;RoundTrip;
  Settings.Port:=ParamStr(8);Apply;
  Socket:=Transport.OpenSocket(SocketBase+'/ws');Check(Socket=nil,'Dead proxy bypassed');
  Check(Client.Send('GET',Base+'/proxy-check','','',Response)=0,'Loopback proxy bypassed');
  Settings.Mode:=pmDirect;Apply;SocketBase:=Base;RoundTrip;
  Client:=nil;Transport:=nil;
  WriteLn('PASS native HTTPS routing/origin verification and WebSocket via HTTP/HTTPS/SOCKS5, auth, TLS scope, no direct fallback, live reconfiguration');
 except on E:Exception do begin WriteLn(StdErr,E.Message);Halt(1);end;end;
end.
