unit WindowsPACResolver;
{$mode objfpc}{$H+}
interface
uses SysUtils;
function ResolvePACProxy(Session: Pointer; const PACURL, TargetURL: string; const FallbackURL: string=''): string;
function DetectSystemProxy(const TargetURL:string):string;
implementation
uses Windows, LetsAssistProxy, LetsAssistProxySettings;
function WinHttpOpen(Agent:PWideChar;Access:DWORD;Proxy,Bypass:PWideChar;Flags:DWORD):Pointer;stdcall;external 'winhttp.dll';
function WinHttpCloseHandle(Handle:Pointer):BOOL;stdcall;external 'winhttp.dll';
function WinHttpSetTimeouts(Handle:Pointer;Resolve,Connect,Send,Receive:Integer):BOOL;stdcall;external 'winhttp.dll';
function DetectSystemProxy(const TargetURL:string):string;
var Raw,PAC,Fallback:string;Session:Pointer;
begin
 Raw:=SystemProxyURL;PAC:='';Fallback:='';
 if Copy(Raw,1,4)='pac+' then PAC:=Copy(Raw,5,MaxInt)
 else if Copy(Raw,1,5)='wpad+' then begin PAC:='wpad';Fallback:=Copy(Raw,6,MaxInt);end
 else Exit(Raw);
 Session:=WinHttpOpen('LetsAssist proxy detection',1,nil,nil,0);
 if Session=nil then raise EConvertError.Create('Could not start system proxy detection');
 try
   WinHttpSetTimeouts(Session,5000,5000,5000,5000);
   Result:=ResolvePACProxy(Session,PAC,TargetURL,Fallback);
 finally WinHttpCloseHandle(Session);end;
end;
{$push}{$packrecords c}
type
 TAutoOptions=record
  Flags,DetectFlags:DWORD;
  ConfigURL:PWideChar;
  Reserved:Pointer;
  ReservedFlags:DWORD;
  AutoLogon:BOOL;
 end;
 TProxyInfo=record AccessType:DWORD;Proxy,Bypass:PWideChar;end;
{$pop}
function WinHttpGetProxyForUrl(Session:Pointer;URL:PWideChar;
 var Options:TAutoOptions;var Info:TProxyInfo):BOOL;stdcall;external 'winhttp.dll';
function ResolvePACProxy(Session: Pointer; const PACURL, TargetURL: string; const FallbackURL: string): string;
var O:TAutoOptions;I:TProxyInfo;P,U:WideString;Target:string;Code:DWORD;
begin
 P:='';if PACURL<>'wpad' then P:=UTF8Decode(ValidatePACURL(PACURL));Target:=TargetURL;
 if Copy(Target,1,6)='wss://' then Target:='https://'+Copy(Target,7,MaxInt)
 else if Copy(Target,1,5)='ws://' then Target:='http://'+Copy(Target,6,MaxInt);
 U:=UTF8Decode(Target);
 FillChar(O,SizeOf(O),0);FillChar(I,SizeOf(I),0);
 if PACURL='wpad' then begin
  O.Flags:=1;O.DetectFlags:=3; // AUTO_DETECT, DHCP then DNS_A.
 end else begin
  O.Flags:=2;O.ConfigURL:=PWideChar(P); // Explicit PAC; no WPAD fallback.
 end; // AutoLogon stays false for both modes.
 try
  if not WinHttpGetProxyForUrl(Session,PWideChar(U),O,I) then begin
   Code:=GetLastError;
   Exit(ProxyResolutionFailure(PACURL,Code,FallbackURL));
  end;
  Result:=PACProxyURL(I.AccessType,UTF8Encode(WideString(I.Proxy)),UTF8Encode(WideString(I.Bypass)));
 finally
  if I.Proxy<>nil then GlobalFree(HGLOBAL(I.Proxy));
  if I.Bypass<>nil then GlobalFree(HGLOBAL(I.Bypass));
 end;
end;
end.
