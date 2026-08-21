program EndpointTests;

{$mode objfpc}{$H+}

uses
  LetsAssistEndpoint,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckRejected(const AValue: string);
var
  Rejected: Boolean;
begin
  Rejected := False;
  try
    NormalizeRemoteHost(AValue);
  except
    on E: EEndpointError do
      Rejected := True;
  end;
  Check(Rejected, 'Invalid remote host was accepted: ' + AValue);
end;

begin
  Check(NormalizeRemoteHost(' 192.168.1.10 ') = '192.168.1.10',
    'IPv4 host normalization failed');
  Check(NormalizeRemoteHost('pc-office.local') = 'pc-office.local',
    'Hostname normalization failed');
  Check(NormalizeRemoteHost('::1') = '::1',
    'Bare IPv6 host normalization failed');
  Check(NormalizeRemoteHost('[fe80::1234%7]') = 'fe80::1234%7',
    'Bracketed scoped IPv6 host normalization failed');
  Check(FormatRemoteEndpoint('192.168.1.10', 45820) =
    '192.168.1.10:45820', 'IPv4 endpoint formatting failed');
  Check(FormatRemoteEndpoint('::1', 45820) = '[::1]:45820',
    'IPv6 endpoint formatting failed');
  CheckRejected('');
  CheckRejected('[::1');
  CheckRejected('::1]');
  CheckRejected('[::1]:45820');
  CheckRejected('host name');
  WriteLn('LetsAssist endpoint normalization tests: OK');
end.
