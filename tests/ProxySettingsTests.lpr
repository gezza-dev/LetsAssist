program ProxySettingsTests;
{$mode objfpc}{$H+}
uses SysUtils, LetsAssistProxy;
procedure Reject(const Value: string);
var Failed: Boolean;
begin
  Failed := False;
  try ProxyAuthority(Value); except on E: EConvertError do Failed := True; end;
  if not Failed then raise Exception.Create('Invalid proxy accepted');
end;
begin
  if ProxyAuthority('') <> '' then Halt(1);
  if ProxyAuthority('http://192.168.178.3:3128') <> '192.168.178.3:3128' then Halt(1);
  if ProxyAuthority('http://[::1]:3128') <> '[::1]:3128' then Halt(1);
  Reject('ftp://host:3128'); Reject('http://user:secret@host:3128');
  Reject('http://host'); Reject('http://host:0'); Reject('http://host:65536');
  Reject('http://host:3128/'); Reject('http://host:3128?x=1'); Reject('http://host:+80');
  WriteLn('Proxy configuration validation: OK');
end.
