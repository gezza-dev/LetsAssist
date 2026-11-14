# LetsAssist 0.3.122 architecture: the rendezvous

Two machines on the same network now find each other by nine digits. This
covers everything from 0.3.119 to 0.3.122, which built one thing across two
languages and three processes.

Per-version documents stopped at 0.3.118 and the reasoning went into commit
messages instead. That was a drift from how this project records itself, and
one document for the whole chain is more useful than five thin ones.

## What the chain is

    assisted machine                 rendezvous                assistant
    ────────────────                 ──────────                ─────────
    claim identity        ──────►  Worker + Durable Object
                          ◄──────  366 193 035
    hold socket open      ──────►  (hibernating; costs nothing)
                                            ◄──────  dial 366 193 035
                          ◄──────  session request
    offer address         ──────►  opaque envelope  ──────►
                                                     QUIC, directly
    ◄══════════════════════════════════════════════════════►

Cloudflare introduces the two peers and carries envelopes it cannot open. It
never touches the session, and it is never told where either peer lives - the
address travels inside an envelope, between the peers.

## What each piece is, and why

**The identity is the address.** One Durable Object per nine-digit ID, named
`endpoint-366193035`, so an assistant given nine digits reaches the object the
assisted machine registered with. No lookup table exists anywhere.

**Identities are assigned, not chosen.** Two machines that picked the same
digits would be indistinguishable to anyone dialling them. A candidate is
drawn at random and offered to its own object, which accepts it only when
unclaimed, already that device's, or abandoned for ninety days.

**An identity is held by a key.** A device presents an Ed25519 public key and
signs a statement naming its purpose and subject, so a signature authorising a
claim cannot be replayed to attach a socket, and one made to attach as the
assistant cannot be presented to attach as the assisted machine. Anyone may
open a socket to an identity - the digits are meant to be told to people -
but being seated as the assisted machine requires the key.

**Sockets hibernate.** An assisted machine holds its socket from launch, which
is almost entirely idle time. Cloudflare evicts the object from memory and
bills no duration for a machine that is merely reachable.

**The connection is kept during a session, and demoted.** Presence and
reconnection only; everything that decides anything stays on QUIC. A
rendezvous that turned hostile has no second way into a session already
running.

## The parts that had to be built

`client/embed` from NetBird proved the data plane is reachable from Pascal -
userspace, no daemon, no TUN adapter, no administrator - and datagrams crossed
an overlay between two real machines. That work is in
`docs/netbird-bridge-spike.md` and is not yet wired to anything.

WinHTTP carries the rendezvous conversation, so RFC 6455 framing, TLS with the
system's certificate store and proxy discovery all arrive without being
written or shipped. An assisted machine is exactly the kind that sits behind a
corporate proxy nobody remembers configuring.

Ed25519 joined the crypto library, and the check that mattered was the cross
one: a statement signed by the Rust library, from Pascal, verified by
WebCrypto in workerd. Both sides agree on the algorithm and, just as
important, on the canonical text - field for field and separator for
separator. Nothing short of running them against each other proves that.

## What this does not prove

The address exchanged is this machine's local one. Two peers on one network
find each other; two peers on different networks do not, and nothing here
changes that. Address translation is the whole reason the overlay network
exists, and it is the next thing to build.

The signing key is protected at rest with DPAPI and remains extractable by
anything running as that user. CNG would give a key that cannot be exported,
and has no dependable Ed25519 on the Windows versions this must run on.

## Verified

0.3.122, on two machines on one network: the assisted machine showed its nine
digits, the assistant typed them in place of an address, and the session
opened.
