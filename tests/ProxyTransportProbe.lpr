program ProxyTransportProbe;
{$mode objfpc}{$H+}
uses SysUtils, WindowsWinHttpTransport, LetsAssistHttpIntf, LetsAssistProxySettings, LetsAssistSettingsStore;
var Client: IHttpClient; Response: UTF8String; Status: Integer;
begin
  if ParamCount = 2 then
  begin
    EnableUnifiedSettings(ParamStr(2));
    InitializeProxySettings(IncludeTrailingPathDelimiter(ParamStr(2))+'proxy-v1.txt');
  end;
  if not (ParamCount in [1,2]) or ((ParamCount=1) and (GetEnvironmentVariable('LETSASSIST_HTTP_PROXY') = '') and (GetEnvironmentVariable('LETSASSIST_PAC_URL') = '')) then
  begin WriteLn('Usage: set LETSASSIST_HTTP_PROXY and pass one HTTPS URL'); Halt(2); end;
  Client := TWindowsWinHttpTransport.Create('LetsAssist-Proxy-Probe');
  Status := Client.Send('GET', ParamStr(1), '', '', Response);
  WriteLn('WinHTTP through configured proxy: HTTP ', Status);
  if Status <= 0 then begin WriteLn(Client.LastError); Halt(1); end;
end.
