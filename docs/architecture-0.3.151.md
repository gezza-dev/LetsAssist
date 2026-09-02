# LetsAssist 0.3.151 architecture: the private network

Two machines that share no network now hold a session. This covers everything
from 0.3.123 to 0.3.151, which finished what 0.3.122 could only introduce.

0.3.122 left the two peers finding each other by nine digits and exchanging a
local address - which works on one network and nowhere else. Address
translation was the whole reason the overlay existed on paper. It now exists in
the product.

## What the chain is

    assisted machine                rendezvous               technician
    ────────────────                ──────────               ──────────
    hold socket open      ──────►  Worker + Durable Object
                                            ◄──────  dial 395 901 108
                          ◄──────  session request
    ask for the password  ──────►  opaque envelopes ──────►
    ◄─── OPAQUE over the relay: the password is proved ────►
                                                     mint a session key
                          ◄──────  network (sealed)  ◄──────
    offer local address   ──────►                    ──────►  (held, not dialled)
    join the overlay                                          join the overlay
    offer overlay address ──────►                    ──────►
                                                     start the loopback relay
    ◄══════════ QUIC, over the overlay, or the LAN if not ══════════►

The rendezvous introduces the two peers and carries envelopes it cannot open.
It still never touches a session, and it is still never told where either peer
lives.

## The password comes first

An assistant that has typed nine digits has proved nothing. In 0.3.122 it was
told an address in return; from 0.3.128 it is answered with a challenge.

The exchange is OPAQUE, over the relay, before anything else - and it is the
same protocol the session on QUIC runs a moment later, so a person is asked for
the password once and it is used twice. The transcript binds both machines'
names and nonces, and where the session on QUIC binds the certificate
fingerprint there is a fixed label saying there is no channel to bind to.

This is what made everything after it possible. What is given out next is not
an address but a way into a private network, and that is not something to hand
to whoever dialled a number.

## Everything after it is sealed

The admission leaves both ends holding a session key, and that key seals what
crosses the relay: XChaCha20-Poly1305, a subkey per purpose, and associated
data naming the identity it is for and the direction it travels. An envelope
replayed at the wrong end, or in the wrong direction, does not open.

The crypto library grew three entry points for this - derive, seal, open - and
nothing else changed in it. The nonce is twenty-four bytes because a session
seals more than one envelope and a repeated nonce would be worse than no
sealing at all.

## The overlay, and the socket in front of it

NetBird's embedded client runs in userspace: no TUN device, no administrator,
no daemon, no installed client. That is not only convenient, it is required -
the embedded client offers a socket at all only in that mode.

MsQuic cannot be handed a socket it did not open. Its public interface in 2.5.8
has no pluggable datapath, and no amount of arranging on the Pascal side
changes that. So the overlay is put **in front** of MsQuic rather than
underneath it: a socket on the loopback interface, which MsQuic talks to as if
it were the peer, joined inside the Go bridge to a socket on the overlay, which
is the peer.

Both hops live in Go, so a datagram never crosses the language boundary on its
way through. Each direction has one end that is known and one that is learned
from the first datagram seen, which is what lets a single relay serve both
roles: the technician knows the assisted machine's overlay address and learns
where its own MsQuic calls from; the assisted machine knows its own listener
and learns who reached it. Datagrams too large for WireGuard are dropped and
counted at the relay, where they can be seen, rather than out on the overlay
where they cannot.

The measured cost of the hop is three dropped datagrams per session - MsQuic's
MTU probes, which stop after three losses - and, in the sessions run so far, no
other loss the relay caused. Counters at both ends mirror each other.

## Credentials, and what the technician keeps

The technician's machine stores a NetBird setup key or a personal access token,
chosen from a list, each wrapped with DPAPI under the logged-on user with its
own entropy. Only the chosen one is used.

A setup key is sent to the assisted machine, sealed, for the session it is
needed in. It is a long-lived, reusable way into a private network, and sending
it was always the weak point of the arrangement.

A personal access token is never sent anywhere. It stays on the technician's
machine and mints, through NetBird's REST API, a key for that session alone:
one use, ephemeral, expiring in fifteen minutes, belonging to a group that
exists for assisted machines. NetBird removes the peer it registered once the
peer goes away; the key is withdrawn from the account when the session ends.
A session leaves nothing behind.

Two groups and one rule carry that arrangement: `letsassist-technicians`,
`letsassist-assisted`, and a policy allowing the first to reach the second and
not the reverse. The direction is the direction the session is opened in - the
technician dials - and the video returns on the flow it opened, because
NetBird's userspace filter keeps connection state. A rule the other way round
allows the wrong thing and forbids the only connection a session makes; it was
written that way in 0.3.146 and could not show, because the account-wide rule
NetBird installs in every new account was still permitting everything. An
existing rule of this name is now turned round when it runs backwards between
these two groups, and left alone when it runs between others.

That account-wide rule is reported once a session and never changed. While it
is enabled it, and not the group a peer was put in, decides who may reach whom.
Turning it off changes every other peer in somebody's account, which is the
account owner's decision and not the application's.

## What is taken down, and when

A session ends: the relay stops, the client leaves the network, the keys are
withdrawn - in that order, because withdrawing a key while the machine is still
on the network would be asking NetBird to take away what it is standing on.

A session that never begins is the harder case, and it has no natural end. The
technician proves the password, sends the credential and joins; if the other
machine is switched off at that moment, the address it would have offered never
comes, and there is no dial to time out because no dial was made. The assisted
machine can be left the same way, having said where it is to somebody who never
calls. Each end therefore starts a clock when it has done its part and takes
the network down after a minute with no session, by the same path an ordinary
ending takes.

## The rest of what changed

The window has two pages and one status line. The settings were a second
window and are now a page, because a window has to be placed, raised and
closed, and while it was up there were two LetsAssist windows on screen for
somebody who had opened one. The controls that were once on the main window
moved to a diagnostics page rather than being rebuilt.

Every string a person can see is a `resourcestring` in one unit, extracted at
build time into `languages/letsassist.po`. The project's language is American
English throughout - documentation, identifiers, comments, interface - and
other languages will arrive as `.po` files without a line of the program
changing.

An access violation at the end of an assistant session was fixed twice. The
first attempt gave the decoder a lifetime that readbacks enter and leave, and
retired it - after flushing the transform, which is exactly what releases the
textures a readback is copying from. Retiring first fixed it.

## What this does not prove

Every session so far has been between two machines on one network, which then
met over the overlay rather than over the wire between them. The overlay is
doing real work - the addresses are NetBird's, the relay counters move, and
turning off the account-wide rule changed nothing - but a peer behind carrier
address translation has not been tested, and that is the case the whole design
exists for.

The relay adds a copy per datagram in each direction. At the rates measured -
around 7,000 datagrams a session, 17 frames a second - it is invisible. It has
not been measured against a link where it would not be.

Setup keys are still bounded by their fifteen-minute expiry when a session
ends abnormally: an application that is killed withdraws nothing. The keys
expire and the ephemeral peers are removed by NetBird, so the exposure is
bounded rather than absent.

## Verified

Between two machines, on 2 September 2026:

- **0.3.144** - the first session over the overlay. 3.66 s from the credential
  to the dial; 1,026 datagrams out and 12,949 in; a clean teardown.
- **0.3.146** - the token method. A key minted in 549 ms, one use, ephemeral,
  in the right group; both keys withdrawn at the end; both ephemeral peers gone
  from the account ten minutes later.
- **0.3.148** - the backwards rule found and turned round in place, on the real
  account, in 300 ms of the minting.
- **0.3.148, with the account-wide rule disabled** - the session ran under the
  one-way `letsassist` rule alone, and the QUIC handshake completed in 532 ms.
  The line that had warned the network was wider than the session needed was
  absent, which is what proved the restriction was in force.
