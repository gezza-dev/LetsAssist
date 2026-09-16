unit LetsAssistProxy;
{$mode objfpc}{$H+}
interface
uses SysUtils;
{ Proxy configuration inherited at startup and shared with Go.
  Credentials are protected separately; URLs cannot contain credentials. }
function ProxyAuthority(const Value: string): string;
function ProxyConfigured: Boolean;
function ValidatePACURL(const Value: string): string;
function PACProxyURL(AccessType: Cardinal; const Proxy, Bypass: string): string;
function ProxyResolutionFailure(const Mode: string; Code: Cardinal; const Fallback: string): string;
implementation
function ProxyResolutionFailure(const Mode: string; Code: Cardinal; const Fallback: string): string;
begin
  // Only absence of a discovered configuration permits the system fallback.
  // A discovered but invalid/unreachable script must not silently bypass it.
  if (Mode='wpad') and (Code=12180) then begin
    ProxyAuthority(Fallback);Exit(Fallback);
  end;
  raise EConvertError.CreateFmt('PAC/WPAD resolution failed (WinHTTP %d); connection not attempted',[Code]);
end;
function ProxyConfigured: Boolean;
begin
  Result := (GetEnvironmentVariable('LETSASSIST_HTTP_PROXY') <> '') or
    (GetEnvironmentVariable('LETSASSIST_PAC_URL') <> '');
end;
function ValidatePACURL(const Value: string): string;
var I, P: Integer; Authority: string;
begin
  Result := Trim(Value);
  if Copy(Result,1,7)='http://' then P:=8
  else if Copy(Result,1,8)='https://' then P:=9
  else raise EConvertError.Create('PAC address must use HTTP or HTTPS');
  Authority:=Copy(Result,P,MaxInt);
  I:=Pos('/',Authority);if I>0 then Authority:=Copy(Authority,1,I-1);
  if Authority='' then raise EConvertError.Create('PAC address requires a host');
  for I:=1 to Length(Result) do
    if (Ord(Result[I])<=32) or (Result[I] in ['@','#','\']) then
      raise EConvertError.Create('Invalid PAC address');
end;
function PACProxyURL(AccessType: Cardinal; const Proxy, Bypass: string): string;
begin
  Result:='';
  if (AccessType=1) and (Trim(Proxy)='') and (Trim(Bypass)='') then Exit;
  if (AccessType<>3) or (Trim(Proxy)='') or (Trim(Bypass)<>'') or
    (Pos(';',Proxy)>0) or (Pos('=',Proxy)>0) then
    raise EConvertError.Create('PAC must select one HTTP proxy or DIRECT; proxy lists are not supported yet');
  Result:=Trim(Proxy);
  if Copy(Result,1,7)<>'http://' then Result:='http://'+Result;
  ProxyAuthority(Result);
end;
function ProxyAuthority(const Value: string): string;
var I, P, Port: Integer; Host, PortText: string;
begin
  Result := '';
  if Value = '' then Exit;
  if (Value='invalid-proxy-configuration') and (GetEnvironmentVariable('LETSASSIST_PROXY_ERROR')<>'') then
    raise EConvertError.Create('Proxy settings require attention: '+GetEnvironmentVariable('LETSASSIST_PROXY_ERROR'));
  if Copy(Value,1,7)='http://' then Result:=Copy(Value,8,MaxInt)
  else if Copy(Value,1,8)='https://' then Result:=Copy(Value,9,MaxInt)
  else if Copy(Value,1,9)='socks5://' then Result:=Copy(Value,10,MaxInt)
  else raise EConvertError.Create('Proxy must use http://, https:// or socks5://host:port');
  for I := 1 to Length(Result) do
    if (Ord(Result[I]) <= 32) or (Result[I] in ['/', '\', '@', '?', '#', '%']) then
      raise EConvertError.Create('Proxy credentials, paths and special characters are not supported');
  P := LastDelimiter(':', Result);
  Host := Copy(Result, 1, P - 1);
  PortText := Copy(Result, P + 1, MaxInt);
  if (P = 0) or (Host = '') or (PortText = '') then
    raise EConvertError.Create('Proxy requires a host and port');
  for I := 1 to Length(PortText) do
    if not (PortText[I] in ['0'..'9']) then raise EConvertError.Create('Invalid proxy port');
  if not TryStrToInt(PortText, Port) or (Port < 1) or (Port > 65535) then
    raise EConvertError.Create('Proxy port must be in range 1..65535');
  if Pos(':', Host) > 0 then
  begin
    if (Host[1] <> '[') or (Host[Length(Host)] <> ']') then
      raise EConvertError.Create('IPv6 proxy addresses require brackets');
  end
  else if (Pos('[', Host) > 0) or (Pos(']', Host) > 0) then
    raise EConvertError.Create('Invalid proxy host');
end;
end.
