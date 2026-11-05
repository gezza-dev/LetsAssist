unit LetsAssistProxySettings;
{$mode objfpc}{$H+}
interface
uses Classes, SysUtils, LetsAssistProxy;
type
 TProxyMode = (pmDirect, pmSystem, pmManual);
 TProxyType = (ptHttps, ptHttp, ptSocks5);
 TProxySettings = record Mode: TProxyMode; ProxyType:TProxyType; Host, Port, UserName, Password, PasswordProtected: string; Authenticate, SkipTLSVerify: Boolean;
   SystemCredentialProxy,SystemUserName,SystemPassword,SystemPasswordProtected:string;
 end;
function LoadProxySettings(const Path: string): TProxySettings;
function LoadManualProxySettings(const Path:string; Kind:TProxyType):TProxySettings;
procedure CopyManualProxy(var Target:TProxySettings;const Source:TProxySettings);
procedure SaveProxySettings(const Path: string; const Value: TProxySettings;
  PreserveManualSecret:Boolean=False; PreserveSystemSecret:Boolean=False);
function ManualProxyURL(const Host, Port: string; ProxyType:TProxyType=ptHttp): string;
function SystemProxyURL: string;
function SelectSystemProxy(AutoDetect: Boolean; const ConfigURL, Proxy, Bypass: string): string;
procedure InitializeProxySettings(const Path: string);
implementation
uses fpjson,jsonparser,LetsAssistProxyCredentials, LetsAssistSettingsStore {$IFDEF WINDOWS}, Windows{$ENDIF};
function ManualProxyURL(const Host, Port: string; ProxyType:TProxyType): string;
begin
 case ProxyType of ptHttps:Result:='https://';ptHttp:Result:='http://';ptSocks5:Result:='socks5://';end;
 Result:=Result+Trim(Host)+':'+Trim(Port);
 ProxyAuthority(Result);
end;
function LoadProxySettings(const Path: string): TProxySettings;
var L: TStringList;
begin
 Result:=Default(TProxySettings);Result.Mode:=pmDirect;Result.ProxyType:=ptHttps;Result.Port:='';
 if not SettingsExist(Path) then Exit;
 L:=TStringList.Create;
 try
  ReadSettings(Path,L);
  Result.ProxyType:=ptHttp; // Files written before proxy types always meant HTTP.
  if L.Count=0 then Exit;
  if L[0]='direct' then Result.Mode:=pmDirect
  else if L[0]='system' then Result.Mode:=pmSystem
  else if L[0]='manual' then Result.Mode:=pmManual
  else raise EConvertError.Create('Unknown proxy mode');
  if L.Count>1 then Result.Host:=L[1];if L.Count>2 then Result.Port:=L[2];
  if L.Count>3 then Result.Authenticate:=L[3]='1';
  if L.Count>4 then Result.UserName:=L[4];
  if L.Count>5 then Result.PasswordProtected:=L[5];
  if L.Count>6 then begin
    if L[6]='https' then Result.ProxyType:=ptHttps
    else if L[6]='socks5' then Result.ProxyType:=ptSocks5
    else if L[6]<>'http' then raise EConvertError.Create('Unknown proxy type');
  end;
  if L.Count>7 then begin
    if (L[7]<>'0') and (L[7]<>'1') then raise EConvertError.Create('Invalid proxy certificate verification setting');
    Result.SkipTLSVerify:=L[7]='0';
  end;
  if not Result.Authenticate then begin Result.UserName:='';Result.PasswordProtected:='';end;
  if L.Count>8 then Result.SystemCredentialProxy:=L[8];
  if L.Count>9 then Result.SystemUserName:=L[9];
  if L.Count>10 then Result.SystemPasswordProtected:=L[10];
  if Result.Mode=pmManual then ManualProxyURL(Result.Host,Result.Port,Result.ProxyType);
 finally L.Free;end;
end;
const ProxyTypeNames:array[TProxyType] of string=('https','http','socks5');
procedure CopyManualProxy(var Target:TProxySettings;const Source:TProxySettings);
begin
 Target.ProxyType:=Source.ProxyType;Target.Host:=Source.Host;Target.Port:=Source.Port;
 Target.UserName:=Source.UserName;Target.Password:=Source.Password;
 Target.PasswordProtected:=Source.PasswordProtected;Target.Authenticate:=Source.Authenticate;
 Target.SkipTLSVerify:=Source.SkipTLSVerify;
end;
function ProfileJSON(const S:TProxySettings):TJSONObject;
begin Result:=TJSONObject.Create(['host',S.Host,'port',S.Port,'username',S.UserName,
 'passwordProtected',S.PasswordProtected,'verifyCertificate',not S.SkipTLSVerify]);end;
function LoadProfiles(const Path:string):TJSONObject;
var L:TStringList;D:TJSONData;Old:TProxySettings;
begin
 Result:=nil;L:=TStringList.Create;
 try
  ReadSettings(Path,L);
  if (L.Count>11) and (L[11]<>'') then begin
   D:=GetJSON(L[11]);if not(D is TJSONObject) then begin D.Free;raise EConvertError.Create('Invalid proxy profiles');end;
   Result:=TJSONObject(D);
  end else begin
   Result:=TJSONObject.Create;
   if L.Count>0 then begin Old:=LoadProxySettings(Path);Result.Add(ProxyTypeNames[Old.ProxyType],ProfileJSON(Old));end;
  end;
 finally L.Free;end;
end;
function LoadManualProxySettings(const Path:string; Kind:TProxyType):TProxySettings;
var Profiles:TJSONObject;D:TJSONData;O:TJSONObject;
begin
 Result:=LoadProxySettings(Path);
 if Result.ProxyType=Kind then Exit;
 Result.ProxyType:=Kind;Result.Host:='';Result.Port:='';Result.UserName:='';
 Result.Password:='';Result.PasswordProtected:='';Result.Authenticate:=False;Result.SkipTLSVerify:=False;
 Profiles:=LoadProfiles(Path);
 try
  D:=Profiles.Find(ProxyTypeNames[Kind]);if not(D is TJSONObject) then Exit;O:=TJSONObject(D);
  Result.Host:=O.Get('host','');Result.Port:=O.Get('port','');Result.UserName:=O.Get('username','');
  Result.PasswordProtected:=O.Get('passwordProtected','');Result.SkipTLSVerify:=not O.Get('verifyCertificate',True);
  Result.Authenticate:=(Result.UserName<>'') and (Result.PasswordProtected<>'');
 finally Profiles.Free;end;
end;
procedure SaveProxySettings(const Path: string; const Value: TProxySettings;
  PreserveManualSecret,PreserveSystemSecret:Boolean);
const Modes: array[TProxyMode] of string=('direct','system','manual');
 Types:array[TProxyType] of string=('https','http','socks5');
var L:TStringList; Blob,UserName,SystemBlob:string;Auth:Boolean;Profiles:TJSONObject;Saved:TProxySettings;
begin
 if Value.Mode=pmManual then ManualProxyURL(Value.Host,Value.Port,Value.ProxyType);
 if Value.Mode=pmSystem then SystemProxyURL;
 // Retain the manual configuration independently of the active routing mode.
 Blob:='';UserName:='';Auth:=(Value.UserName<>'') or (Value.Password<>'');
 if PreserveManualSecret then begin
   Blob:=Value.PasswordProtected;UserName:=Value.UserName;Auth:=Value.Authenticate;
 end else if Auth then begin
   UserName:=Value.UserName;
   ValidateProxyCredentials(Value.UserName,Value.Password);
   if (Value.ProxyType=ptSocks5) and ((Length(Value.UserName)>255) or (Length(Value.Password)>255)) then raise EConvertError.Create('SOCKS5 usernames and passwords cannot exceed 255 bytes.');
   Blob:=ProtectProxyPassword(Value.Password);
 end;
 SystemBlob:='';
 if PreserveSystemSecret then SystemBlob:=Value.SystemPasswordProtected
 else if (Value.SystemUserName<>'') or (Value.SystemPassword<>'') then begin
   ValidateProxyCredentials(Value.SystemUserName,Value.SystemPassword);
   if Value.SystemCredentialProxy='' then raise EConvertError.Create('Detect a system proxy before saving credentials.');
   ProxyAuthority(Value.SystemCredentialProxy);
   SystemBlob:=ProtectProxyPassword(Value.SystemPassword);
 end;
 L:=TStringList.Create;
 try L.Add(Modes[Value.Mode]);L.Add(Trim(Value.Host));L.Add(Trim(Value.Port));if Auth then L.Add('1') else L.Add('0');L.Add(UserName);L.Add(Blob);L.Add(Types[Value.ProxyType]);if Value.SkipTLSVerify then L.Add('0') else L.Add('1');
 L.Add(Value.SystemCredentialProxy);L.Add(Value.SystemUserName);L.Add(SystemBlob);
 Profiles:=LoadProfiles(Path);
 try
  Saved:=Value;Saved.UserName:=UserName;Saved.PasswordProtected:=Blob;
  Profiles.Delete(ProxyTypeNames[Value.ProxyType]);Profiles.Add(ProxyTypeNames[Value.ProxyType],ProfileJSON(Saved));
  L.Add(Profiles.AsJSON);WriteSettings(Path,L);
 finally Profiles.Free;end;
 finally L.Free;end;
end;
{$IFDEF WINDOWS}
{$push}{$packrecords c}
type TUserProxy = record AutoDetect: BOOL; ConfigURL, Proxy, Bypass: PWideChar; end;
{$pop}
function WinHttpGetIEProxyConfigForCurrentUser(var Config:TUserProxy):BOOL;stdcall;external 'winhttp.dll';
{$ENDIF}
function SelectSystemProxy(AutoDetect: Boolean; const ConfigURL, Proxy, Bypass: string): string;
var Raw: string;
begin
 Result := '';
 if Trim(ConfigURL)<>'' then Exit('pac+'+ValidatePACURL(ConfigURL));
 Raw := Trim(Proxy);
 if Raw = '' then begin
  if AutoDetect then Result:='wpad+';
  Exit;
 end;
 if (Pos('=',Raw)>0) or (Pos(';',Raw)>0) or (Trim(Bypass)<>'') then
  raise EConvertError.Create('Windows proxy lists and bypass rules are not supported yet. Select Manual HTTP proxy.');
 if Copy(Raw,1,7)<>'http://' then Raw:='http://'+Raw;
 ProxyAuthority(Raw); Result:=Raw;
 if AutoDetect then Result:='wpad+'+Raw;
end;
function SystemProxyURL:string;
{$IFDEF WINDOWS}
var C:TUserProxy;
{$ENDIF}
begin
 Result:='';
 {$IFDEF WINDOWS}
 FillChar(C,SizeOf(C),0);
 if not WinHttpGetIEProxyConfigForCurrentUser(C) then begin
  if GetLastError=ERROR_FILE_NOT_FOUND then Exit;
  raise EConvertError.Create('Could not read Windows proxy settings');
 end;
 try
  Result:=SelectSystemProxy(C.AutoDetect, UTF8Encode(WideString(C.ConfigURL)),
    UTF8Encode(WideString(C.Proxy)), UTF8Encode(WideString(C.Bypass)));
 finally
  if C.ConfigURL<>nil then GlobalFree(HGLOBAL(C.ConfigURL));
  if C.Proxy<>nil then GlobalFree(HGLOBAL(C.Proxy));
  if C.Bypass<>nil then GlobalFree(HGLOBAL(C.Bypass));
 end;
 {$ELSE}
 {$IF defined(DARWIN) or defined(LINUX)}Result:='wpad+';{$ELSE}
 raise EConvertError.Create('System proxy discovery is not available on this platform yet');
 {$ENDIF}{$ENDIF}
end;
{$IF defined(DARWIN) or defined(LINUX)}
function setenv(Name,Value:PChar;Overwrite:LongInt):LongInt;cdecl;external 'c';
{$ENDIF}
function SetProxyEnvironment(const Name,Value:string):Boolean;
begin
 {$IFDEF WINDOWS}Result:=SetEnvironmentVariableW(PWideChar(UTF8Decode(Name)),PWideChar(UTF8Decode(Value)));
 {$ELSE}{$IF defined(DARWIN) or defined(LINUX)}Result:=setenv(PChar(Name),PChar(Value),1)=0;
 {$ELSE}Result:=False;{$ENDIF}{$ENDIF}
end;
procedure InitializeProxySettings(const Path:string);
var S:TProxySettings; URL,PAC:string;
begin
 SetProxyEnvironment('LETSASSIST_PROXY_ERROR','');
 SetProxyEnvironment('LETSASSIST_PROXY_SKIP_TLS_VERIFY','');
 SetProxyEnvironment('LETSASSIST_PROXY_CREDENTIAL_SCOPE','');
 if SettingsExist(Path) then begin
 SetProxyEnvironment('LETSASSIST_PROXY_USERNAME','');
 SetProxyEnvironment('LETSASSIST_PROXY_PASSWORD_PROTECTED','');end;
 // Legacy launchers apply only until an explicit preference has been saved.
 if not SettingsExist(Path) and ProxyConfigured then begin
  if SysUtils.GetEnvironmentVariable('LETSASSIST_PAC_URL')='wpad' then
   ProxyAuthority(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'))
  else if SysUtils.GetEnvironmentVariable('LETSASSIST_PAC_URL')<>'' then ValidatePACURL(SysUtils.GetEnvironmentVariable('LETSASSIST_PAC_URL')) else ProxyAuthority(SysUtils.GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'));Exit;
 end;
 S:=LoadProxySettings(Path);URL:='';
 case S.Mode of pmManual:URL:=ManualProxyURL(S.Host,S.Port,S.ProxyType);pmSystem:URL:=SystemProxyURL;end;
 if (S.Mode=pmManual) and S.Authenticate then begin
   { Decryption is deferred until a destination actually selects this proxy. }
   if not SetProxyEnvironment('LETSASSIST_PROXY_USERNAME',S.UserName) then RaiseLastOSError;
   if not SetProxyEnvironment('LETSASSIST_PROXY_PASSWORD_PROTECTED',S.PasswordProtected) then RaiseLastOSError;
 end;
 if (S.Mode=pmSystem) and (S.SystemUserName<>'') then begin
   ProxyAuthority(S.SystemCredentialProxy);
   if S.SystemCredentialProxy='' then raise EConvertError.Create('Missing system proxy credential scope');
   { PAC may return DIRECT or a different proxy: do not read its secret here. }
   SetProxyEnvironment('LETSASSIST_PROXY_CREDENTIAL_SCOPE',S.SystemCredentialProxy);
   SetProxyEnvironment('LETSASSIST_PROXY_USERNAME',S.SystemUserName);
   SetProxyEnvironment('LETSASSIST_PROXY_PASSWORD_PROTECTED',S.SystemPasswordProtected);
 end;
 PAC:='';if Copy(URL,1,4)='pac+' then begin PAC:=Copy(URL,5,MaxInt);URL:='';end;
 if Copy(URL,1,5)='wpad+' then begin PAC:='wpad';URL:=Copy(URL,6,MaxInt);end;
 if (S.Mode=pmManual) and (S.ProxyType=ptHttps) and S.SkipTLSVerify then
   if not SetProxyEnvironment('LETSASSIST_PROXY_SKIP_TLS_VERIFY','1') then RaiseLastOSError;
 if not SetProxyEnvironment('LETSASSIST_PAC_URL',PAC) then RaiseLastOSError;
 if not SetProxyEnvironment('LETSASSIST_HTTP_PROXY',URL) then RaiseLastOSError;
 if not SetProxyEnvironment('LETSASSIST_PROXY_RESOLVED','1') then RaiseLastOSError;
end;
end.
