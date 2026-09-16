unit WindowsProxyAdapter;
{$mode objfpc}{$H+}
interface
uses SysUtils;
type
 IWindowsProxyAdapter = interface
  ['{CD673C58-F72D-4519-8106-431CA07F31DF}']
  function Authority:string;
  function Token:string;
 end;
function OpenWindowsProxyAdapter:IWindowsProxyAdapter;
procedure ConfigureNativeProxy;
implementation
uses Dynlibs, fpjson, jsonparser;
type
 TOpenAdapter=function:PChar;cdecl;
 TCloseAdapter=procedure(ID:QWord);cdecl;
 TFreeString=procedure(P:PChar);cdecl;
 TConfigureProxy=function(P:PChar):PChar;cdecl;
 TAdapter=class(TInterfacedObject,IWindowsProxyAdapter)
 private
  FID:QWord;
  FAuthority,FToken:string;
  FClose:TCloseAdapter;
 public
  constructor Create;
  destructor Destroy;override;
  function Authority:string;
  function Token:string;
 end;
procedure ConfigureNativeProxy;
var Lib:TLibHandle;Configure:TConfigureProxy;FreeStr:TFreeString;
 J:TJSONObject;Payload,Failure:string;P:PChar;
begin
 Lib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll');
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
constructor TAdapter.Create;
var Lib:TLibHandle;Op:TOpenAdapter;FreeStr:TFreeString;P:PChar;J:TJSONData;O:TJSONObject;
begin
 inherited Create;
 Lib:=LoadLibrary(ExtractFilePath(ParamStr(0))+'LetsAssistNetBird.dll');
 if Lib=NilHandle then raise Exception.Create('Could not load the proxy transport library');
 // Keep the Go runtime loaded, as in LetsAssistNetBirdBridge.
 Op:=TOpenAdapter(GetProcedureAddress(Lib,'la_proxy_adapter_open'));
 FClose:=TCloseAdapter(GetProcedureAddress(Lib,'la_proxy_adapter_close'));
 FreeStr:=TFreeString(GetProcedureAddress(Lib,'la_netbird_string_free'));
 if not Assigned(Op) or not Assigned(FClose) or not Assigned(FreeStr) then
  raise Exception.Create('The NetBird library must be updated for HTTPS and SOCKS5 proxies');
 P:=Op();if P=nil then raise Exception.Create('Could not create proxy transport');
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
function OpenWindowsProxyAdapter:IWindowsProxyAdapter;begin Result:=TAdapter.Create;end;
end.
