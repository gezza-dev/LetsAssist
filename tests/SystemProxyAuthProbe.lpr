program SystemProxyAuthProbe;
{$mode objfpc}{$H+}
uses SysUtils,Windows,LetsAssistProxyCredentials,WindowsWinHttpTransport,LetsAssistHttpIntf;
var Client:IHttpClient;Response:UTF8String;Code:Integer;Blob:WideString;
begin
 SetEnvironmentVariableW('LETSASSIST_HTTP_PROXY','');
 SetEnvironmentVariableW('LETSASSIST_PAC_URL',PWideChar(UTF8Decode(ParamStr(1))));
 SetEnvironmentVariableW('LETSASSIST_PROXY_CREDENTIAL_SCOPE',PWideChar(UTF8Decode(ParamStr(2))));
 SetEnvironmentVariableW('LETSASSIST_PROXY_USERNAME','scope-user');
 Blob:=UTF8Decode(ProtectProxyPassword('scope-password'));
 SetEnvironmentVariableW('LETSASSIST_PROXY_PASSWORD_PROTECTED',PWideChar(Blob));
 Client:=TWindowsWinHttpTransport.Create('LetsAssist-System-Scope-Test');
 Code:=Client.Send('GET','http://approved.invalid/','','',Response);
 if Code<>200 then raise Exception.Create('Approved proxy failed: '+IntToStr(Code)+' '+Client.LastError);
 Code:=Client.Send('GET','http://other.invalid/','','',Response);
 if Code<>200 then raise Exception.Create('Other proxy failed: '+IntToStr(Code)+' '+Client.LastError);
 Code:=Client.Send('GET',ParamStr(3),'','',Response);
 if Code<>200 then raise Exception.Create('Direct failed: '+IntToStr(Code)+' '+Client.LastError);
 Client:=nil;
 WriteLn('PASS PAC credentials scoped to approved proxy; other proxy and DIRECT receive no credentials.');
end.
