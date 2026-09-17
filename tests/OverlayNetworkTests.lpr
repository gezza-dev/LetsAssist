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

{ A private network held open for a session that never came costs a WireGuard
  client running for nothing, a peer registered in somebody's account, and a
  pair of setup keys that nobody will withdraw. Nothing else notices: there is
  no connection to fail, because none was ever attempted. }
procedure RunIdleGiveUp;
begin
  { Nothing is being waited for. Read the wrong way round, this is a moment
    long past and every session would lose its network the instant it had
    one. }
  Check(not OverlayHasBeenIdleTooLong(0, 5000000, False),
    'A network nobody was waiting on was taken down');
  Check(not OverlayHasBeenIdleTooLong(0, 5000000, True),
    'A network nobody was waiting on was taken down during a session');

  Check(not OverlayHasBeenIdleTooLong(60000, 59999, False),
    'The network was taken down a millisecond early');
  Check(OverlayHasBeenIdleTooLong(60000, 60000, False),
    'The network was not taken down on the deadline');
  Check(OverlayHasBeenIdleTooLong(60000, 120000, False),
    'The network was not taken down after the deadline');

  { The one that matters most: a session is under way, so nobody is waiting,
    whatever the clock says. }
  Check(not OverlayHasBeenIdleTooLong(60000, 120000, True),
    'A running session had its network taken away');
  WriteLn('Idle give-up: OK');
end;

{ Whether a path report is worth writing down as the answer.

  Every line below was taken out of the logs of 2 September 2026, which is
  where this question came from. Two of them were written into the log as
  facts about a session and were facts about a moment: one path read before
  ICE had finished, and three read after the far peer had gone. }
procedure RunPathSettling;
const
  Direct = 'ip=100.71.69.254 status=Connected path=direct ' +
    'candidates=host/host latency-ms=26 ' +
    'standby-relay=rels://streamline-de-fra1-2.relay.netbird.io:443 ' +
    'tx=116360 rx=9261532';
  Traversed = 'ip=100.71.131.237 status=Connected path=direct ' +
    'candidates=srflx/prflx latency-ms=75 ' +
    'standby-relay=rels://streamline-de-fra1-8.relay.netbird.io:443 ' +
    'tx=8105184 rx=8105036';
  TooEarly = 'ip=100.71.199.87 status=Connected path=relayed ' +
    'candidates=none latency-ms=0 ' +
    'via=rels://streamline-de-fra1-5.relay.netbird.io:443 ' +
    'tx=5136 rx=6372';
  Departed = 'ip=100.71.199.87 status=Connecting path=direct ' +
    'candidates=none latency-ms=15 standby-relay=none tx=0 rx=0';
  Relayed = 'ip=100.71.199.87 status=Connected path=relayed ' +
    'candidates=relay/relay latency-ms=98 ' +
    'via=rels://streamline-de-fra1-5.relay.netbird.io:443 ' +
    'tx=5136 rx=6372';
begin
  Check(OverlayPathHasSettled(Direct),
    'A direct path on one network was not recognised as settled');
  Check(OverlayPathHasSettled(Traversed),
    'A path through address translation was not recognised as settled');

  { The one that mattered. This is the only path=relayed the project has
    recorded, and it is not a relayed session: it is a session three seconds
    old, before the hole punch had been attempted. Its own closing line said
    direct. }
  Check(not OverlayPathHasSettled(TooEarly),
    'A path read before ICE had finished was taken for the answer');

  { And a session that really does go through the relay must still be
    recognised, or the fallback becomes unreportable in the one case where it
    matters most. }
  Check(OverlayPathHasSettled(Relayed),
    'A genuinely relayed path was not recognised as settled');

  { Read at teardown, seconds after the assisted machine's ephemeral peer has
    left the account. `Connecting` must not be mistaken for `Connected`, and
    the zeroed counters must never be written down as what the session
    carried. }
  Check(not OverlayPathHasSettled(Departed),
    'A peer that had already gone was read as the end of the session');

  Check(OverlayPathsHaveSettled(Direct + LineEnding + Traversed),
    'Two settled peers were not recognised together');
  Check(not OverlayPathsHaveSettled(Direct + LineEnding + TooEarly),
    'A report was called settled while one peer was still coming up');

  { Nothing to report is not the same as a settled report, and reading it as
    one would make the closing line prefer an empty live answer over what was
    actually observed. }
  Check(not OverlayPathsHaveSettled(''),
    'An empty report was called settled');
  Check(not OverlayPathsHaveSettled(LineEnding + '  ' + LineEnding),
    'A report of blank lines was called settled');
  WriteLn('Overlay path settling: OK');
end;

{ What counts as the same path.

  The lines below are three consecutive readings from the session of
  3 September 2026, in which the path never changed once. Compared whole they
  differ every time, and the log said so forty-two times. }
procedure RunPathDescription;
const
  First = 'ip=100.71.141.17 status=Connected path=direct ' +
    'candidates=host/host latency-ms=18 ' +
    'standby-relay=rels://streamline-de-fra1-3.relay.netbird.io:443 ' +
    'tx=45640 rx=3573212';
  Second = 'ip=100.71.141.17 status=Connected path=direct ' +
    'candidates=host/host latency-ms=18 ' +
    'standby-relay=rels://streamline-de-fra1-3.relay.netbird.io:443 ' +
    'tx=51640 rx=4409308';
  Wandered = 'ip=100.71.141.17 status=Connected path=direct ' +
    'candidates=host/host latency-ms=64 ' +
    'standby-relay=rels://streamline-de-fra1-3.relay.netbird.io:443 ' +
    'tx=60248 rx=5298252';
  Relayed = 'ip=100.71.141.17 status=Connected path=relayed ' +
    'candidates=relay/relay latency-ms=18 ' +
    'via=rels://streamline-de-fra1-3.relay.netbird.io:443 ' +
    'tx=45640 rx=3573212';
  Moved = 'ip=100.71.141.17 status=Connected path=direct ' +
    'candidates=srflx/prflx latency-ms=18 ' +
    'standby-relay=rels://streamline-de-fra1-3.relay.netbird.io:443 ' +
    'tx=45640 rx=3573212';
begin
  Check(OverlayPathsDescription(First) = OverlayPathsDescription(Second),
    'Two readings of one unchanged path were called different');

  { Latency wanders by itself and says nothing about which way the traffic
    goes. It is in the line because it is worth reading, not because it is
    worth reacting to. }
  Check(OverlayPathsDescription(First) = OverlayPathsDescription(Wandered),
    'A change in latency alone was reported as a change of path');

  { And the changes that are changes. These are the whole reason the line
    exists, and a comparison that missed them would be worse than the noise
    it replaced. }
  Check(OverlayPathsDescription(First) <> OverlayPathsDescription(Relayed),
    'A fall back to the relay was not noticed');
  Check(OverlayPathsDescription(First) <> OverlayPathsDescription(Moved),
    'A change of ICE candidates was not noticed');

  { What is kept has to still describe the path, or two different paths could
    compare equal. }
  Check(Pos('status=Connected', OverlayPathsDescription(First)) > 0,
    'The description dropped the connection status');
  Check(Pos('path=direct', OverlayPathsDescription(First)) > 0,
    'The description dropped the path');
  Check(Pos('candidates=host/host', OverlayPathsDescription(First)) > 0,
    'The description dropped the candidates');
  Check(Pos('ip=100.71.141.17', OverlayPathsDescription(First)) > 0,
    'The description dropped the peer');
  Check(Pos('tx=', OverlayPathsDescription(First)) = 0,
    'The description kept a byte counter');
  Check(Pos('rx=', OverlayPathsDescription(First)) = 0,
    'The description kept a byte counter');
  Check(Pos('latency', OverlayPathsDescription(First)) = 0,
    'The description kept the latency');

  { A report of two peers is described line by line, and a change in either
    of them is a change. }
  Check(OverlayPathsDescription(First + LineEnding + Second) <>
    OverlayPathsDescription(First + LineEnding + Relayed),
    'A change in the second peer of a report was not noticed');
  Check(OverlayPathsDescription('') = '',
    'An empty report described something');
  WriteLn('Overlay path description: OK');
end;

procedure RunProxyReadiness;
var Description: string;
const Ready = 'ip=100.1.2.3 status=Connected path=relayed candidates=none via=rels://relay:443 tx=0 rx=0';
begin
  Check(OverlayPeerPathReady(Ready, '100.1.2.3', Description), 'WebSocket relay without ICE was rejected');
  Check(not OverlayPeerPathReady(Ready, '100.1.2.30', Description), 'Different peer satisfied readiness');
  Check(not OverlayPeerPathReady(Ready, '', Description), 'Empty target accepted');
  Check(not OverlayPeerPathReady('', '100.1.2.3', Description), 'Empty snapshot accepted');
  Check(not OverlayPeerPathReady(StringReplace(Ready, 'Connected', 'Connecting', []), '100.1.2.3', Description), 'Connecting peer accepted');
  Check(not OverlayPeerPathReady(StringReplace(Ready, 'rels://relay:443', 'none', []), '100.1.2.3', Description), 'Missing relay accepted');
  Check(not OverlayPeerPathReady(StringReplace(Ready, 'path=relayed', 'path=direct', []), '100.1.2.3', Description), 'Direct path accepted in proxy mode');
  Check(not OverlayPeerPathReady(Ready + LineEnding + 'ip=100.1.2.30 status=Connecting path=direct', '100.1.2.30', Description), 'Old connected peer masked current connecting peer');
  WriteLn('Proxy peer readiness: target-specific relay status, no ICE requirement, disconnected and missing states: OK');
end;

begin
  try
    Check(OverlayPeerConnectionLabel('ip=100.1.2.3 status=Connected path=relayed candidates=none', '100.1.2.3') = 'Relayed', 'Relay without ICE must be reported');
    Check(OverlayPeerConnectionLabel('ip=100.1.2.3 status=Connected path=direct standby-relay=active', '100.1.2.3') = 'Direct', 'Standby relay is not the active path');
    Check(OverlayPeerConnectionLabel('ip=100.1.2.3 status=Connecting path=direct', '100.1.2.3') = 'Connecting', 'Connecting is not Direct');
    Check(OverlayPeerConnectionLabel('ip=100.1.2.3 status=Idle path=relayed', '100.1.2.3') = 'Disconnected', 'Idle is not Relayed');
    Check(OverlayPeerConnectionLabel('ip=100.1.2.30 status=Connected path=direct', '100.1.2.3') = 'Unknown', 'Unrelated peer must not be used');
    Check(OverlayPeerConnectionLabel('', '100.1.2.3') = 'Unknown', 'Missing snapshot must be unknown');
    RunProxyReadiness;
    RunStatusReading;
    RunIdleGiveUp;
    RunPathSettling;
    RunPathDescription;
    WriteLn('LetsAssist overlay network tests: OK');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
