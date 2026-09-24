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

procedure CheckEndpointRejected(const AValue: string; ADefaultPort: Word);
var
  Rejected: Boolean;
begin
  Rejected := False;
  try
    ParseRemoteEndpoint(AValue, ADefaultPort);
  except
    on E: EEndpointError do
      Rejected := True;
  end;
  Check(Rejected, 'Invalid remote endpoint was accepted: ' + AValue);
end;

procedure CheckEndpoint(const AValue, AExpectedHost: string;
  ADefaultPort, AExpectedPort: Word);
var
  Endpoint: TRemoteEndpoint;
begin
  Endpoint := ParseRemoteEndpoint(AValue, ADefaultPort);
  Check(Endpoint.Host = AExpectedHost, 'Unexpected endpoint host for ' + AValue);
  Check(Endpoint.Port = AExpectedPort, 'Unexpected endpoint port for ' + AValue);
end;

begin
  Check(ClassifyRemoteTarget('  '+#9)=rtkEmpty,'Blank target classification');
  Check(ClassifyRemoteTarget('123456789')=rtkLegacyIdentity,'Legacy ID rejection');
  Check(ClassifyRemoteTarget('123 456 789')=rtkLegacyIdentity,'Spaced legacy ID');
  Check(ClassifyRemoteTarget('012 345 678 901')=rtkIdentity,'Spaced current ID');
  Check(ClassifyRemoteTarget(' 000000000001 ')=rtkIdentity,'Leading zero ID');
  Check(ClassifyRemoteTarget('1234567890123')=rtkAddress,'Other numeric host');
  Check(ClassifyRemoteTarget('192.0.2.54:45820')=rtkAddress,'IPv4 endpoint');
  Check(ClassifyRemoteTarget('[::1]:45820')=rtkAddress,'IPv6 endpoint');
  Check(ClassifyRemoteTarget('123456789012.local')=rtkAddress,'Numeric hostname');
  Check(ClassifyRemoteTarget('123456'+#9+'789012')=rtkAddress,'Embedded tab is not ID spacing');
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
  CheckEndpoint('192.168.1.10', '192.168.1.10', 45820, 45820);
  CheckEndpoint('192.168.1.10:4433', '192.168.1.10', 45820, 4433);
  CheckEndpoint('pc-office.local:4433', 'pc-office.local', 45820, 4433);
  CheckEndpoint('::1', '::1', 45820, 45820);
  CheckEndpoint('[::1]', '::1', 45820, 45820);
  CheckEndpoint('[fe80::1234%7]:4433', 'fe80::1234%7', 45820, 4433);
  CheckRejected('');
  CheckRejected('[::1');
  CheckRejected('::1]');
  CheckRejected('[::1]:45820');
  CheckRejected('host name');
  CheckEndpointRejected('', 45820);
  CheckEndpointRejected('host:', 45820);
  CheckEndpointRejected('host:0', 45820);
  CheckEndpointRejected('host:65536', 45820);
  CheckEndpointRejected('host:not-a-port', 45820);
  CheckEndpointRejected('[::1]:', 45820);
  CheckEndpointRejected('[::1]extra', 45820);
  CheckEndpointRejected('[::1]:45820:1', 45820);
  CheckEndpointRejected('host', 0);
  WriteLn('LetsAssist endpoint normalization tests: OK');
end.
