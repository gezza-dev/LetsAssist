program ProxyLiveProbe;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistProxySettings, LetsAssistSettingsStore,
 WindowsProxyAdapter, WindowsWinHttpTransport, LetsAssistHttpIntf;
var S:TProxySettings;Path,Dir:string;C,Old:IHttpClient;Body:UTF8String;Code:Integer;
procedure Apply;
begin SaveProxySettings(Path,S);InitializeProxySettings(Path);ConfigureNativeProxy;C:=TWindowsWinHttpTransport.Create('LiveProxyTest');end;
procedure Check(B:Boolean;const M:string);begin if not B then raise Exception.Create(M);end;
begin
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));ForceDirectories(Dir);EnableUnifiedSettings(Dir);Path:=Dir+'proxy-v1.txt';
 S:=Default(TProxySettings);S.Mode:=pmManual;S.ProxyType:=ptSocks5;S.Host:='127.0.0.1';S.Port:=ParamStr(2);S.UserName:='lab-user';S.Password:='Lab:pass+@ %123';
 Apply;Code:=C.Send('POST','http://auth-target.invalid/test','Connection: close','fixture-body',Body);Check(Code=200,'First SOCKS request failed: '+C.LastError);Old:=C;
 S.Password:='wrong-password';Apply;Code:=C.Send('POST','http://auth-target.invalid/test','','fixture-body',Body);Check(Code=407,'Changed password did not take effect');
 Code:=Old.Send('POST','http://auth-target.invalid:81/test','','fixture-body',Body);Check(Code=200,'Old adapter did not retain its snapshot');Old:=nil;
 S.Password:='Lab:pass+@ %123';Apply;Code:=C.Send('POST','http://auth-target.invalid/test','','fixture-body',Body);Check(Code=200,'Corrected password did not take effect');
 S.Mode:=pmDirect;Apply;Code:=C.Send('POST',ParamStr(3),'','fixture-body',Body);Check(Code=200,'Direct switch failed');
 S.Mode:=pmManual;Apply;Code:=C.Send('POST','http://auth-target.invalid/test','','fixture-body',Body);Check(Code=200,'Proxy re-enable failed');
 WriteLn('PASS same-process SOCKS credentials change, immutable old adapter, direct and proxy re-enable.');
 C:=nil;
end.
