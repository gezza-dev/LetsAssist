unit LetsAssistProxyCredentials;
{$mode objfpc}{$H+}
interface
uses SysUtils;
procedure ValidateProxyCredentials(const UserName, Password: string);
function ProtectProxyPassword(const Password: string): string;
function UnprotectProxyPassword(const Value: string): string;
procedure LoadRuntimeProxyCredentials(out UserName, Password: string);
{$IFDEF LETSASSIST_TEST_ACCESS}
var ProxyUnprotectTestHook:function(const Value:string):string;
{$ENDIF}
implementation
uses Base64 {$IFDEF WINDOWS}, WindowsProtectedSecret{$ENDIF}{$IF defined(DARWIN) or defined(LINUX)}, LetsAssistNativeProxy{$ENDIF};

procedure ValidateProxyCredentials(const UserName, Password: string);
var I: Integer;
begin
  if (UserName='') or (Password='') then
    raise EConvertError.Create('Enter a proxy username and password.');
  if (Length(UserName)>1024) or (Length(Password)>4096) then
    raise EConvertError.Create('Proxy credentials exceed the size limit.');
  // Basic usernames cannot contain a colon. Use ASCII for consistent WinHTTP/Go encoding.
  for I:=1 to Length(UserName) do
    if (Ord(UserName[I])<32) or (Ord(UserName[I])>126) or (UserName[I]=':') then
      raise EConvertError.Create('Proxy usernames must use ASCII characters and cannot contain a colon.');
  for I:=1 to Length(Password) do
    if (Ord(Password[I])<32) or (Ord(Password[I])>126) then
      raise EConvertError.Create('Proxy passwords must use printable ASCII characters.');
end;

function ProtectProxyPassword(const Password: string): string;
{$IFDEF WINDOWS}var B: TBytes; Raw: RawByteString;{$ENDIF}
begin
  Result:=''; if Password='' then Exit;
  {$IFDEF WINDOWS}
  SetLength(B,Length(Password)); Move(Password[1],B[0],Length(B));
  try B:=ProtectSecret(B); except raise EConvertError.Create('Could not protect the proxy password.'); end;
  SetLength(Raw,Length(B)); Move(B[0],Raw[1],Length(B));
  Result:=EncodeStringBase64(Raw);
  {$ELSE}
  {$IF defined(DARWIN) or defined(LINUX)}Result:=ProtectNativeProxyPassword(Password);{$ELSE}
  raise EConvertError.Create('Protected proxy passwords are not supported on this platform yet.');
  {$ENDIF}{$ENDIF}
end;

function UnprotectProxyPassword(const Value: string): string;
{$IFDEF WINDOWS}var B: TBytes; Raw: RawByteString;{$ENDIF}
begin
  Result:=''; if Value='' then Exit;
  {$IFDEF LETSASSIST_TEST_ACCESS}if Assigned(ProxyUnprotectTestHook) then Exit(ProxyUnprotectTestHook(Value));{$ENDIF}
  {$IFDEF WINDOWS}
  try
    Raw:=DecodeStringBase64(Value); SetLength(B,Length(Raw));
    if Length(B)>0 then Move(Raw[1],B[0],Length(B));
    B:=UnprotectSecret(B); SetLength(Result,Length(B));
    if Length(B)>0 then begin Move(B[0],Result[1],Length(B)); FillChar(B[0],Length(B),0); end;
  except raise EConvertError.Create('The saved proxy password could not be read. Enter it again and save.'); end;
  {$ELSE}
  {$IF defined(DARWIN) or defined(LINUX)}Result:=UnprotectNativeProxyPassword(Value);{$ELSE}
  raise EConvertError.Create('Protected proxy passwords are not supported on this platform yet.');
  {$ENDIF}{$ENDIF}
end;

procedure LoadRuntimeProxyCredentials(out UserName, Password: string);
var Blob: string;
begin
  UserName:=GetEnvironmentVariable('LETSASSIST_PROXY_USERNAME');
  Blob:=GetEnvironmentVariable('LETSASSIST_PROXY_PASSWORD_PROTECTED'); Password:='';
  if (UserName='') and (Blob='') then Exit;
  if (GetEnvironmentVariable('LETSASSIST_PROXY_CREDENTIAL_SCOPE')='') and
     ((GetEnvironmentVariable('LETSASSIST_HTTP_PROXY')='') or
     (GetEnvironmentVariable('LETSASSIST_PAC_URL')<>'')) then
    raise EConvertError.Create('Proxy authentication requires a manual proxy.');
  Password:=UnprotectProxyPassword(Blob); ValidateProxyCredentials(UserName,Password);
  if (Copy(GetEnvironmentVariable('LETSASSIST_HTTP_PROXY'),1,9)='socks5://') and ((Length(UserName)>255) or (Length(Password)>255)) then
    raise EConvertError.Create('SOCKS5 usernames and passwords cannot exceed 255 bytes.');
end;
end.
