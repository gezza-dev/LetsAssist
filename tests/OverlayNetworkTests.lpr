program OverlayNetworkTests;

{$mode objfpc}{$H+}

{ What can be checked about the overlay without an account and without the
  library: the reading of the bridge's status line.

  It is a small thing to test and the reason it is tested is not small. The
  address in that line is what the assisted machine offers as its own, and
  what the technician's relay is then pointed at. Reading it wrong does not
  fail loudly - it produces a connection that is attempted, times out, and
  falls back to the local network, which is exactly what it would look like
  if the overlay had never come up at all. }

uses
  LetsAssistOverlayNetwork,
  SysUtils;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure CheckAddress(const AStatus, AExpected: string);
var
  Found: string;
begin
  Found := OverlayAddressFromStatus(AStatus);
  Check(Found = AExpected, Format('Status "%s" gave "%s", expected "%s"',
    [AStatus, Found, AExpected]));
end;

procedure RunStatusReading;
begin
  CheckAddress('ip=100.72.0.5 fqdn=peer.netbird.selfhosted peers=1 ' +
    'management=true signal=true', '100.72.0.5');

  { The prefix length is part of what NetBird reports about an interface and
    is no part of an address a socket can be given. }
  CheckAddress('ip=100.72.0.5/16 fqdn=peer.netbird.selfhosted peers=1 ' +
    'management=true signal=true', '100.72.0.5');

  { The first seconds after a join, before the management server has assigned
    anything: no address, and the caller must go on waiting rather than
    offering something unusable. }
  CheckAddress('ip= fqdn= peers=0 management=false signal=false', '');
  CheckAddress('ip=<nil> fqdn= peers=0 management=true signal=false', '');
  CheckAddress('', '');
  CheckAddress('peers=0 management=false signal=false', '');

  { Last field rather than first, which is the shape the line would take if
    the bridge's format were ever reordered. }
  CheckAddress('peers=2 management=true signal=true ip=100.72.0.9',
    '100.72.0.9');
  WriteLn('Overlay status reading: OK');
end;

begin
  try
    RunStatusReading;
    WriteLn('LetsAssist overlay network tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
