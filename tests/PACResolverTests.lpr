program PACResolverTests;
{$mode objfpc}{$H+}
uses SysUtils, Windows, LetsAssistProxy, LetsAssistProxySettings,
 WindowsWinHttpTransport, LetsAssistHttpIntf;
var C:IHttpClient;Body:UTF8String;Code:Integer;Failed:Boolean;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
begin
 Check(SelectSystemProxy(True,'http://127.0.0.1/proxy.pac','','')='pac+http://127.0.0.1/proxy.pac','Explicit PAC precedence');
 Check(PACProxyURL(1,'','')='','PAC DIRECT');
 Check(SelectSystemProxy(True,'','','')='wpad+','Automatic detection snapshot');
 Check(SelectSystemProxy(True,'','127.0.0.1:3128','')='wpad+http://127.0.0.1:3128','WPAD static fallback snapshot');
 Check(ProxyResolutionFailure('wpad',12180,'')='','No WPAD direct');
 Check(ProxyResolutionFailure('wpad',12180,'http://127.0.0.1:3128')='http://127.0.0.1:3128','No WPAD static fallback');
 Failed:=False;try ProxyResolutionFailure('wpad',12167,'');except Failed:=True;end;Check(Failed,'PAC download failure bypassed');
 Failed:=False;try ProxyResolutionFailure('http://pac/',12180,'');except Failed:=True;end;Check(Failed,'Explicit PAC used WPAD fallback');
 Check(PACProxyURL(3,'127.0.0.1:3128','')='http://127.0.0.1:3128','PAC proxy');
 Failed:=False;try PACProxyURL(3,'127.0.0.1:3128;other:3128','');except Failed:=True;end;Check(Failed,'Proxy list accepted');
 Failed:=False;try PACProxyURL(3,'','');except Failed:=True;end;Check(Failed,'Empty named proxy bypassed');
 if ParamCount=2 then begin
  SetEnvironmentVariableW('LETSASSIST_HTTP_PROXY','');
  SetEnvironmentVariableW('LETSASSIST_PAC_URL',PWideChar(UTF8Decode(ParamStr(1))));
  C:=TWindowsWinHttpTransport.Create('LetsAssist-PAC-Test');
  Code:=C.Send('GET',ParamStr(2),'','',Body);
  WriteLn('HTTP ',Code,' ',C.LastError);WriteLn(Body);
  Check(Code=200,'PAC HTTP request failed');
 end;
 WriteLn('PASS PAC policy');
end.
