# Phase 0a: the NetBird bridge spike

Two questions had to be answered before the rest of the rendezvous design
could depend on the answers, and neither needed a NetBird account.

## Do the Go and Free Pascal runtimes coexist?

Yes. Loading the library starts the Go runtime - its scheduler and its own
threads - inside a process whose main thread belongs to the FPC runtime. The
first call across the boundary is where a collision would show, and it does
not happen: the bridge reports its identity, refusals come back as values with
readable reasons, and NetBird's own validation arrives intact:

    Go and FPC runtimes coexist: OK (letsassist-netbird-bridge/0.1)
    Refusal crosses the boundary: OK (device name is required)
    Open without credentials: open failed
        (one of SetupKey, JWTToken, or PrivateKey must be provided)

That last line is NetBird's, not ours, which also confirms the API this design
was read off.

This was the larger of the two risks. Had it failed, the bridge would have had
to become a separate helper process, and the loopback relay the design needs
anyway would have carried the control channel too.

## How large is the library?

62 MB as built, **31.7 MB** with `-s -w`, which drops the symbol table and
DWARF - debugging information of no use in a shipped build. `client/embed`
pulls in most of NetBird, including gVisor's network stack, WireGuard, gRPC
and the pion ICE fork, so this is close to the floor.

For comparison the application itself is about 3 MB. The bridge will be the
largest thing LetsAssist ships. That is a real cost of the embedded design and
worth weighing against the alternative - requiring an installed NetBird client
- but it buys the thing that matters most for the assisted person: no
installer, no driver, no administrator rights.

## What the bridge is

A C ABI in the same shape as `native/crypto`: entry points resolved by name at
run time, handles as opaque integers rather than pointers, and every string
freed by the runtime that allocated it. The library is loaded on demand rather
than linked, so an installation without it still starts.

`Open` stops short of `Start` when no credential is given. `Start` is the first
call that needs a real setup key and therefore a real account, which is what
phase 0b used.

## Phase 0b: does anything actually cross the overlay?

Yes. Two Windows machines, each running the Pascal test through the bridge:

    Start: OK - joined the overlay in userspace, no TUN, no admin
    Status: ip=100.71.112.113/16
            fqdn=letsassist-assistant-112-113.netbird.cloud
            management=true signal=true
    ListenUDP on 0.0.0.0:51830: OK
    Received over the overlay: 100.71.227.211:51830|letsassist-ping-assisted
    Replied to 100.71.227.211:51830: OK
    LetsAssist NetBird overlay datagram test: OK

Each peer was given a `100.71.x.x` address, opened a UDP socket on it, and
exchanged datagrams with the other. That is the property the whole data plane
rests on: QUIC needs somewhere to send UDP, and this is it.

The sender retries every three seconds rather than sending once. UDP drops
whatever arrives before the other end is listening, and requiring two people
to start two programs within the same second is a way to fail a test for a
reason that has nothing to do with what it is testing.

### Enrolment has to be persisted deliberately

The first attempts registered a **new peer on every launch**, each spending
another use of the setup key and taking a different overlay address. The cause
is in NetBird's own comment on `Options.ConfigPath`: *"If empty, the config
will be stored in memory and not persisted"* - and the config is where the
WireGuard identity lives. Only `StatePath` had been set.

With `ConfigPath` set, a later launch reported zero new registrations and the
same address, even when handed a different setup key. That matters well beyond
the spike: the technician's persistent enrolment - the thing that avoids
paying for a network join at the start of every session, in front of a waiting
user - is impossible unless this is set.

### Noted for later: the exchange went through the relay

Errors of the form `failed to open connection via Relay` and `failed
signaling candidate to the remote peer` appeared during shutdown, after the
exchange had already succeeded: NetBird was still negotiating a direct path
when the test tore itself down. Nothing was prevented, but it means these
datagrams travelled through NetBird's relay rather than peer to peer.

Worth confirming later that a direct path establishes, because that is what
decides the real latency of a session rather than whether one is possible at
all.

## Build

`scripts\build-netbird.ps1`, deliberately not part of `scripts\build.ps1`. Go
and a gcc-compatible C compiler are needed only for this bridge, and an
application built without them is a LetsAssist that cannot reach an overlay -
reduced, not broken. Requiring Go in order to build the video encoder would be
the wrong trade.

NetBird's own `go.mod` carries replace directives that do not apply when it is
imported as a dependency; they are copied into `native/netbird/go.mod` and
must be reviewed whenever the NetBird version is raised. Without them the
build fails on the pion ICE fork and on the circl KEM that Rosenpass needs.
