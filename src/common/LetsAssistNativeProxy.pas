unit LetsAssistNativeProxy;
{$mode objfpc}{$H+}
interface
uses SysUtils;
type
 INativeProxyAdapter = interface
  ['{CD673C58-F72D-4519-8106-431CA07F31DF}']
  function Authority:string;
  function Token:string;
 end;
function OpenNativeProxyAdapter(const TargetURL:string=''):INativeProxyAdapter;
procedure ConfigureNativeProxy;
procedure AuthorizeNativeProxy(const TargetURL:string);
{$IF defined(DARWIN) or defined(LINUX)}
function ProtectNativeProxyPassword(const Value:string):string;
function UnprotectNativeProxyPassword(const Value:string):string;
function DetectNativeSystemProxy(const TargetURL:string):string;
function ProtectMacProxyPassword(const Value:string):string;
function UnprotectMacProxyPassword(const Value:string):string;
function DetectMacSystemProxy(const TargetURL:string):string;
{$ENDIF}
implementation
uses Dynlibs, fpjson, jsonparser;
type
 TOpenAdapter=function:PChar;cdecl;
 TAdapterForURL=function(URL:PChar):PChar;cdecl;
 TCloseAdapter=procedure(ID:QWord);cdecl;
 TFreeString=procedure(P:PChar);cdecl;
 TConfigureProxy=function(P:PChar):PChar;cdecl;
 TAdapter=class(TInterfacedObject,INativeProxyAdapter)
 private
  FID:QWord;
  FAuthority,FToken:string;
  FClose:TCloseAdapter;
 public
  constructor Create(const TargetURL:string);
  destructor Destroy;override;
  function Authority:string;
  function Token:string;
 end;
function NativeProxyLibrary:string;
begin
 {$IFDEF DARWIN}
 Result:=GetEnvironmentVariable('LETSASSIST_NETBIRD_LIBRARY');
 if Result='' then Result:=ExpandFileName(ExtractFilePath(ParamStr(0))+'../Frameworks/libLetsAssistNetBird.dylib');
 {$ELSE}
 {$IFDEF LINUX}Result:=ExtractFilePath(ParamStr(0))+'libLetsAssistNetBird.so';
 {$ELSE}Result:=ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll';{$ENDIF}{$ENDIF}
end;
{$IF defined(DARWIN) or defined(LINUX)}
function CallNativeProxy(const Name,Value:string):string;
var Lib:TLibHandle;Call:TAdapterForURL;FreeStr:TFreeString;P:PChar;Raw:string;J:TJSONData;
begin
 Lib:=LoadLibrary(NativeProxyLibrary);
 if Lib=NilHandle then raise Exception.Create('Could not load the proxy transport library');
 Pointer(Call):=GetProcedureAddress(Lib,Name);
 Pointer(FreeStr):=GetProcedureAddress(Lib,'la_netbird_string_free');
 if not Assigned(Call) or not Assigned(FreeStr) then raise Exception.Create('The NetBird library must be updated to apply proxy changes');
 P:=Call(PChar(Value));if P=nil then raise Exception.Create('Proxy configuration returned no result');
 try Raw:=StrPas(P);finally FreeStr(P);end;
 try
  J:=GetJSON(Raw);
  try
   if TJSONObject(J).Get('error','')<>'' then raise Exception.Create(TJSONObject(J).Get('error',''));
   Result:=TJSONObject(J).Get('value','');
  finally J.Free;end;
 finally UniqueString(Raw);if Raw<>'' then FillChar(Raw[1],Length(Raw),0);end;
end;
function ProtectNativeProxyPassword(const Value:string):string;
begin Result:=CallNativeProxy('la_proxy_password_protect',Value);end;
function UnprotectNativeProxyPassword(const Value:string):string;
begin Result:=CallNativeProxy('la_proxy_password_unprotect',Value);end;
function DetectNativeSystemProxy(const TargetURL:string):string;
begin Result:=CallNativeProxy('la_proxy_resolve_system',TargetURL);end;
function ProtectMacProxyPassword(const Value:string):string;
begin Result:=CallNativeProxy('la_proxy_password_protect',Value);end;
function UnprotectMacProxyPassword(const Value:string):string;
begin Result:=CallNativeProxy('la_proxy_password_unprotect',Value);end;
function DetectMacSystemProxy(const TargetURL:string):string;
begin Result:=CallNativeProxy('la_proxy_resolve_system',TargetURL);end;
{$ENDIF}
procedure AuthorizeNativeProxy(const TargetURL:string);
begin
 {$IF defined(DARWIN) or defined(LINUX)}CallNativeProxy('la_proxy_authorize_url',TargetURL);{$ENDIF}
end;
procedure ConfigureNativeProxy;
var Lib:TLibHandle;Configure:TConfigureProxy;FreeStr:TFreeString;
 J:TJSONObject;Payload,Failure:string;P:PChar;
begin
 Lib:=LoadLibrary(NativeProxyLibrary);
 if Lib=NilHandle then raise Exception.Create('Could not load the proxy transport library');
 Configure:=TConfigureProxy(GetProcedureAddress(Lib,'la_proxy_configure'));
 FreeStr:=TFreeString(GetProcedureAddress(Lib,'la_netbird_string_free'));
 if not Assigned(Configure) or not Assigned(FreeStr) then
  raise Exception.Create('The NetBird library must be updated to apply proxy changes');
 J:=TJSONObject.Create;
 try
  J.Add('URL',GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'));
  J.Add('PAC',GetEnvironmentVariable('LETSASSIST_PAC_URL'));
  J.Add('Error',GetEnvironmentVariable('LETSASSIST_PROXY_ERROR'));
  J.Add('User',GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME'));
  J.Add('CredentialScope',GetEnvironmentVariable('LETSASSIST_PROXY_CREDENTIAL_SCOPE'));
  J.Add('PasswordProtected',GetEnvironmentVariable('LETSASSIST_PROXY_PASSWORD_PROTECTED'));
  J.Add('SkipTLSVerify',GetEnvironmentVariable('LETSASSIST_PROXY_SKIP_TLS_VERIFY')='1');
  Payload:=J.AsJSON;
 finally J.Free;end;
 P:=Configure(PChar(Payload));
 if P=nil then raise Exception.Create('Proxy configuration returned no result');
 try Failure:=StrPas(P);finally FreeStr(P);end;
 if Failure<>'' then raise Exception.Create(Failure);
end;
constructor TAdapter.Create(const TargetURL:string);
var Lib:TLibHandle;Op:TOpenAdapter;ForURL:TAdapterForURL;FreeStr:TFreeString;P:PChar;J:TJSONData;O:TJSONObject;
begin
 inherited Create;
 Lib:=LoadLibrary(NativeProxyLibrary);
 if Lib=NilHandle then raise Exception.Create('Could not load the proxy transport library');
 // Keep the Go runtime loaded, as in LetsAssistNetBirdBridge.
 Op:=TOpenAdapter(GetProcedureAddress(Lib,'la_proxy_adapter_open'));
 FClose:=TCloseAdapter(GetProcedureAddress(Lib,'la_proxy_adapter_close'));
 FreeStr:=TFreeString(GetProcedureAddress(Lib,'la_netbird_string_free'));
 if not Assigned(Op) or not Assigned(FClose) or not Assigned(FreeStr) then
  raise Exception.Create('The NetBird library must be updated for HTTPS and SOCKS5 proxies');
 {$IF defined(DARWIN) or defined(LINUX)}
 ForURL:=TAdapterForURL(GetProcedureAddress(Lib,'la_proxy_adapter_open_url'));
 if not Assigned(ForURL) then raise Exception.Create('The NetBird library must be updated to apply proxy changes');
 P:=ForURL(PChar(TargetURL));
 {$ELSE}P:=Op();{$ENDIF}
 if P=nil then raise Exception.Create('Could not create proxy transport');
 try J:=GetJSON(StrPas(P));finally FreeStr(P);end;
 try
  O:=J as TJSONObject;
  if O.Get('error','')<>'' then raise Exception.Create(O.Get('error',''));
  FID:=O.Get('id',Int64(0));
  FAuthority:='127.0.0.1:'+IntToStr(O.Get('port',0));
  FToken:=O.Get('token','');
 finally J.Free;end;
end;
destructor TAdapter.Destroy;
begin
 if (FID<>0) and Assigned(FClose) then FClose(FID);
 inherited Destroy;
end;
function TAdapter.Authority:string;begin Result:=FAuthority;end;
function TAdapter.Token:string;begin Result:=FToken;end;
function OpenNativeProxyAdapter(const TargetURL:string):INativeProxyAdapter;begin Result:=TAdapter.Create(TargetURL);end;
end.
