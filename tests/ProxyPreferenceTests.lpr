program ProxyPreferenceTests;
{$mode objfpc}{$H+}
uses Classes, SysUtils, {$IFDEF WINDOWS}Windows,{$ENDIF} fpjson, jsonparser, LetsAssistProxySettings, LetsAssistSettingsStore, LetsAssistProxyCredentials;
procedure Check(B:Boolean;const S:string);begin if not B then raise Exception.Create(S);end;
var Dir,Path,Before:string; P,Q:TProxySettings; L:TStringList; Failed:Boolean; D:TJSONData;
begin
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));Check(Dir<>'','Fixture path required');
 ForceDirectories(Dir);EnableUnifiedSettings(Dir);Path:=Dir+'proxy-v1.txt';
 Check(LoadProxySettings(Path).Mode=pmDirect,'Default');
 Check(not LoadProxySettings(Path).SkipTLSVerify,'Certificate verification is not enabled by default');
 P.Mode:=pmManual;P.ProxyType:=ptHttp;P.Host:='192.168.178.3';P.Port:='3128';SaveProxySettings(Path,P);
 Q:=LoadProxySettings(Path);Check((Q.Mode=pmManual) and (Q.Host=P.Host),'Round trip');
 Check(not FileExists(Path),'Unexpected legacy text file');
 L:=TStringList.Create;try L.LoadFromFile(Dir+'settings.json');Before:=L.Text;finally L.Free;end;
 P.Port:='0';Failed:=False;try SaveProxySettings(Path,P);except Failed:=True;end;Check(Failed,'Invalid port accepted');
 L:=TStringList.Create;try L.LoadFromFile(Dir+'settings.json');Check(L.Text=Before,'Invalid save modified JSON');finally L.Free;end;
 InitializeProxySettings(Path);Check(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')='http://192.168.178.3:3128','Manual runtime');
 P.Mode:=pmDirect;SaveProxySettings(Path,P);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')<>'','Save changed active routing');
 InitializeProxySettings(Path);Check(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')='','Direct ignores stale launcher');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_RESOLVED')='1','Direct WinHTTP marker');
 // Legacy six-field JSON remains HTTP, including protected credentials.
 L:=TStringList.Create;
 try
  L.Add('manual');L.Add('old.proxy');L.Add('3128');L.Add('0');L.Add('');L.Add('');WriteSettings(Path,L);
 finally L.Free;end;
 Q:=LoadProxySettings(Path);Check(Q.ProxyType=ptHttp,'Legacy HTTP type changed');
 Check(not Q.SkipTLSVerify,'Legacy preferences disable verification');
 P.Mode:=pmManual;P.ProxyType:=ptHttps;P.Port:='443';P.UserName:='';P.Password:='';SaveProxySettings(Path,P);
 Q:=LoadProxySettings(Path);Check(Q.ProxyType=ptHttps,'HTTPS type not saved');InitializeProxySettings(Path);
 Check(Pos('https://',SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'))=1,'HTTPS runtime');
 P.SkipTLSVerify:=True;SaveProxySettings(Path,P);Q:=LoadProxySettings(Path);Check(Q.SkipTLSVerify,'Certificate preference not saved');InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='1','HTTPS opt-out not applied');
 P.UserName:='remember-user';P.Password:='remember-password';SaveProxySettings(Path,P);
 P.Mode:=pmDirect;SaveProxySettings(Path,P);InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')='','Direct retained proxy');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME')='','Direct activated saved username');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_PASSWORD_PROTECTED')='','Direct activated saved password');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='','Direct activated TLS opt-out');
 Q:=LoadProxySettings(Path);
 Check((Q.Mode=pmDirect) and Q.Authenticate and (Q.UserName=P.UserName) and
   (UnprotectProxyPassword(Q.PasswordProtected)=P.Password) and Q.SkipTLSVerify,
   'Direct lost saved manual credentials or certificate preference');
 L:=TStringList.Create;try L.LoadFromFile(Dir+'settings.json');
   Check(Pos(P.Password,L.Text)=0,'Plaintext password stored');finally L.Free;end;
 Q.Mode:=pmManual;Q.Password:=UnprotectProxyPassword(Q.PasswordProtected);
 SaveProxySettings(Path,Q);InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME')=P.UserName,'Restored username not active');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='1','Restored TLS preference not active');
 P.Mode:=pmManual;
 P.SystemCredentialProxy:='http://system.proxy:3128';P.SystemUserName:='system-user';P.SystemPassword:='system-password';
 SaveProxySettings(Path,P);Q:=LoadProxySettings(Path);
 Check((Q.SystemCredentialProxy=P.SystemCredentialProxy) and (Q.SystemUserName=P.SystemUserName) and
   (UnprotectProxyPassword(Q.SystemPasswordProtected)=P.SystemPassword),'System credentials did not persist separately');
 InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME')=P.UserName,'System credentials overrode manual');
 P.Mode:=pmSystem;SaveProxySettings(Path,P);InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME')=P.SystemUserName,'System credentials not selected');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_CREDENTIAL_SCOPE')=P.SystemCredentialProxy,'System credential scope missing');
 P.Mode:=pmDirect;SaveProxySettings(Path,P);InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME')='','Direct activated system credentials');
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_CREDENTIAL_SCOPE')='','Direct retained system scope');
 P.Mode:=pmManual;
 P.ProxyType:=ptSocks5;P.Port:='1080';P.UserName:='user';P.Password:='password';P.Authenticate:=False;SaveProxySettings(Path,P);
 Q:=LoadProxySettings(Path);Check((Q.ProxyType=ptSocks5) and Q.Authenticate,'SOCKS5 automatic authentication');
 InitializeProxySettings(Path);Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='','SOCKS retained TLS opt-out');
 P.Password:='';Failed:=False;try SaveProxySettings(Path,P);except Failed:=True;end;Check(Failed,'Partial credentials saved');
 P.Password:=StringOfChar('x',256);Failed:=False;try SaveProxySettings(Path,P);except Failed:=True;end;Check(Failed,'Oversize SOCKS5 password saved');
 P.UserName:='';P.Password:='';SaveProxySettings(Path,P);Q:=LoadProxySettings(Path);Check(not Q.Authenticate,'Empty credentials did not disable auth');
 Check(SelectSystemProxy(False,'','192.168.178.3:3128','')='http://192.168.178.3:3128','System single proxy');
 Check(SelectSystemProxy(False,'','','')='','System direct');
 Check(SelectSystemProxy(True,'','','')='wpad+','WPAD snapshot');
 Check(SelectSystemProxy(False,'http://pac','','')='pac+http://pac','PAC snapshot');
 Failed:=False;try SelectSystemProxy(False,'','192.168.178.3:3128','<local>');except Failed:=True;end;Check(Failed,'Bypass ignored');
 Q:=LoadManualProxySettings(Path,ptHttps);
 Check((Q.Host='192.168.178.3') and (Q.Port='443') and
   (Q.UserName='remember-user') and Q.SkipTLSVerify and
   (UnprotectProxyPassword(Q.PasswordProtected)='remember-password'), 'HTTPS profile overwritten by SOCKS5');
 Q:=LoadManualProxySettings(Path,ptHttp);
 Check((Q.Host='old.proxy') and (Q.Port='3128'),'Legacy HTTP profile not migrated');
 Q:=LoadManualProxySettings(Path,ptSocks5);
 Check((Q.Port='1080') and not Q.Authenticate,'SOCKS5 profile did not remain independent');
 L:=TStringList.Create;try L.LoadFromFile(Dir+'settings.json');
  D:=GetJSON(L.Text);try Check(D.FindPath('proxy.manualProfiles') is TJSONObject,'Profiles must be a JSON object');finally D.Free;end;
  Check(Pos('remember-password',L.Text)=0,'Plaintext password leaked into profiles');finally L.Free;end;
 WriteLn('PASS independent HTTP/HTTPS/SOCKS5 profiles and legacy migration');
 WriteLn('PASS proxy JSON preferences, validation, deferred activation, direct/manual routing, system selection and unsupported fail-closed.');
end.
