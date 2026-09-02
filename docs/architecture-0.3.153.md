# LetsAssist 0.3.153 architecture: which way the two machines met

A small addition, 0.3.152 and 0.3.153 together, and the answer it produced on
the first evening it existed.

The application protocol is unchanged from 0.3.151; only the ALPN moves with
the version. There is no separate protocol document for these two.

## The question nothing could answer

Until 0.3.152 the log said that a session was running over the private
network, and not how. Those are different questions. A session carried through
NetBird's relay server and one carried through a hole punched in two address
translators are the same session from above and are nothing alike to sit in
front of, and the difference is the first thing worth knowing when one is
slow.

Worse, the log looked as though it answered. It carried a line reading

    Private network relay: to-overlay=1005 from-overlay=6999 dropped=3

which is the loopback hop in front of MsQuic - present whichever way the two
machines met, and saying only that datagrams crossed it. It is now called
`Loopback relay`, which is what it is.

## What was already there

NetBird's `Status` returns a `State` for every peer, carrying `Relayed`, the
ICE candidate type at each end, the connection status, the latency and the
byte counts. The bridge was reducing all of it to five fields and throwing the
rest away. It now exposes them, and the session writes one line when it becomes
ready and another when it ends.

Asked when the session is ready rather than when the network is joined,
because until traffic flows there is no path to report.

0.3.153 corrected the line it had just added. It printed the relay server's
address beside `path=direct`, which invites exactly the reading the rename set
out to prevent: NetBird keeps a relay connection alive next to a direct path,
as the way back if the direct one fails, and that address is the standby, not
the route. It now reads `standby-relay=` when the traffic is going direct and
`via=` when it is not. The two ends disagreeing about it - one reporting an
address at the end of a session and the other reporting none - is what a
standby connection does and what a path in use could not.

## What it answered

0.3.151 said, in the section on what had not been shown, that every session so
far had been between two machines on one network, and that a peer behind
carrier address translation was the case the whole design exists for and had
not been tested.

It has now. On 2 September 2026 the assisted machine was on a cellular
network, sharing a telephone's connection, and the technician was on a
domestic line.

    technician   path=direct  candidates=host/srflx   latency-ms=66
    assisted     path=direct  candidates=srflx/prflx  latency-ms=75
                 standby-relay=rels://streamline-de-fra1-8.relay.netbird.io:443

**Direct, through carrier address translation, with the relay connected and
unused.** Each end describes its own candidate and the other's: the technician
is `host` on its own network and sees the assisted machine as `srflx`,
discovered through STUN from behind the carrier's translation; the assisted
machine sees itself as `srflx` and the technician as `prflx`, the address that
appeared during the hole punch. That is a textbook successful traversal.

It was also the first session in which falling back to the local network would
have saved nothing. The address the assisted machine offered was
`172.20.10.3` - the subnet a telephone hands out to what it is sharing its
connection with, reachable from nowhere else. Had the overlay not come up, the
technician would have waited thirty seconds and then dialled an address that
does not exist for it. On a LAN the overlay was a better path than one that
already worked; here it was the session.

## What the link did to the video

The uplink could not carry what a local network carries, and the congestion
controller said so five times in a row, always with the same diagnosis:

    8,000,000 → 6,000,000 → 4,500,000 → 3,375,000 → 2,531,250 → 2,000,000 bit/s
    (network severe, receiver clear, sender elevated)

While the bitrate fell, the frame rate rose: 4.3, 8.7, 11.2, 13.4, 14.6 frames
a second decoded. That is the trade the design asks for - give up detail, keep
continuity - and it is the first time it has been made against a link that
genuinely could not keep up, rather than against a simulation of one.

The costs are visible and are the link's, not the code's: 167 frames dropped
to backpressure where a LAN session drops six, two decode-queue overflows in
the first twenty seconds, and one 1,422 ms spike from capture to output.

## Verified

0.3.153, technician on a domestic line, assisted machine on a cellular
network, 2 September 2026:

- key minted in 777 ms; `Ready` 8.2 s after the minting began; the QUIC
  handshake 1.8 s, against 0.5 s on a LAN, which is what 66 ms of round trip
  buys;
- 8,105,184 bytes sent by the assisted machine and 8,105,036 received by the
  technician, over 40 s;
- 456 frames decoded and 449 displayed;
- loopback relay counters mirrored, 6,900 and 1,860, with the usual three MTU
  probes dropped at each end;
- both session keys withdrawn from the account; no unhandled exception at
  either end.

## What this still does not prove

One carrier, one direction, one evening. The assisted machine was behind the
translation and the technician was not; two peers both behind carrier
translation have not been tried, and neither has a network that refuses to be
traversed at all.

`path=relayed` has never appeared. The fallback to NetBird's relay is written
and has never run, which means it is untested in the only way that counts -
and a relayed session is the one where the latency figure in this line will
matter most.

The loopback relay's copy per datagram is no longer only a local-network
measurement, but 1.2 Mbit/s is not a demanding one either.
