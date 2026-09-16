program ProxyAuthProbe;
{$mode objfpc}{$H+}
uses Classes, SysUtils, Windows, LetsAssistProxySettings, LetsAssistProxyCredentials,
 LetsAssistSettingsStore, WindowsWinHttpTransport, LetsAssistHttpIntf, LetsAssistRendezvousIntf;
var S:TProxySettings; C:IHttpClient; R:IRendezvousTransport; Socket:IRendezvousSocket;
 Body:UTF8String; Code:Integer; Dir,Path:string; L:TStringList; Failed:Boolean;
procedure Check(B:Boolean;const M:string);begin if not B then raise Exception.Create(M);end;
begin
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));ForceDirectories(Dir);EnableUnifiedSettings(Dir);Path:=Dir+'proxy-v1.txt';
 S:=Default(TProxySettings);S.Mode:=pmManual;S.ProxyType:=ptHttp;S.Host:='127.0.0.1';S.Port:=ParamStr(2);
 if ParamStr(5)='socks5' then S.ProxyType:=ptSocks5;
 if ParamStr(5)='https' then S.ProxyType:=ptHttps;
 S.Authenticate:=True;S.UserName:='lab-user';S.Password:='Lab:pass+@ %123';
 if ParamStr(3)='wrong' then S.Password:='wrong-password';
 SaveProxySettings(Path,S);S:=LoadProxySettings(Path);
 Check(UnprotectProxyPassword(S.PasswordProtected)<>'','DPAPI roundtrip');
 L:=TStringList.Create;
 try
 L.LoadFromFile(Dir+'settings.json');Check(Pos('Lab:pass',L.Text)=0,'Plaintext password persisted');
 L.Text:=S.PasswordProtected;L.SaveToFile(Dir+'protected-fixture.txt');
 finally L.Free;end;
 InitializeProxySettings(Path);
 if ParamStr(3)='prepare' then Halt(0);
 C:=TWindowsWinHttpTransport.Create('LetsAssist-auth-fixture');
 if ParamStr(3)='ws' then begin
   R:=C as IRendezvousTransport;Socket:=R.OpenSocket(ParamStr(4));
   Check(Assigned(Socket),'WebSocket auth failed: '+C.LastError);Socket.Abort; Socket:=nil;
 end else begin
   Code:=C.Send('POST',ParamStr(4),'Content-Type: text/plain', 'fixture-body',Body);
   WriteLn('HTTP ',Code,' ',C.LastError);
   if ParamStr(3)='wrong' then Check((Code=407) and (Pos('Proxy authentication failed',C.LastError)>0),'Wrong password not clearly rejected')
   else Check(Code=200,'Proxy authentication failed: '+C.LastError);
 end;
 // Corruption must fail closed before a transport can be used.
 S.PasswordProtected:='not-a-protected-secret';Failed:=False;
 try UnprotectProxyPassword(S.PasswordProtected);except Failed:=True;end;Check(Failed,'Corrupt secret accepted');
 S.Mode:=pmDirect;S.Authenticate:=False;SaveProxySettings(Path,S);InitializeProxySettings(Path);
 Check(SysUtils.GetEnvironmentVariable('LETSASSIST_PROXY_PASSWORD_PROTECTED')='','Direct retained credential');
 WriteLn('PASS auth settings, DPAPI, transport, invalid secret and direct cleanup');
end.
