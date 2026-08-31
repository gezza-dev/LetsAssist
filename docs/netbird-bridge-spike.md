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

`Open` stops short of `Start`. `Start` is the first call that needs a real
setup key and therefore a real account, which is where phase 0b begins.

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
