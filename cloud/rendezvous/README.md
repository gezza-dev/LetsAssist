# LetsAssist rendezvous

The control plane: a Cloudflare Worker and one Durable Object per LetsAssist
identity. It introduces two peers and carries opaque envelopes between them.

It is deliberately not trusted. The password, the keys and the consent travel
inside envelopes it never opens, so a compromised rendezvous can see who talks
to whom and when, and can refuse to introduce them, but cannot impersonate
either side or learn a temporary password. It never touches the session
itself: that runs peer to peer over the NetBird overlay.

## The identity is the address

There is one Durable Object per nine-digit ID, named `endpoint-366193035`. An
assistant given nine digits reaches the same object the assisted machine
registered with, wherever either of them is, and no lookup table exists
anywhere.

Identities are assigned by `POST /identity` rather than generated on the
machine: two machines that chose the same nine digits would be
indistinguishable to anyone dialling them. A candidate is drawn at random and
offered to its own object, which accepts it only if unclaimed or already that
device's - so uniqueness needs no central register and no lock.

An identity belongs to the machine that first took it and to no other. That is
what makes a number read out over the telephone reach the machine the person
is sitting at, rather than whoever asked for it most recently.

## Sockets hibernate

An assisted machine holds its socket open from the moment the application
starts until it is closed, which is almost entirely idle time. Sockets are
accepted through the hibernation API, so the object is evicted from memory
while nothing is being said and no duration is billed for a machine that is
merely reachable.

## Commands

    npm install
    npm test        # runs inside workerd, the runtime Cloudflare deploys
    npm run dev     # local, no Cloudflare account needed
    npm run typecheck

Nothing here has been deployed. `wrangler dev` runs against a local emulator
and needs no account; publishing to rendezvous.letsassist.net touches DNS and
a real account and is a separate, deliberate step.

## Not yet done

- binding the device key to the peer's existing TLS credential, so that
  reclaiming an identity proves possession of a private key rather than
  knowledge of a string;
- expiring a registration, so an identity abandoned for good becomes free;
- rate limiting, which an unauthenticated endpoint that assigns identities
  will need before it is reachable from the internet;
- minting NetBird ephemeral keys, which belongs to the technician's own client
  and its personal access token, not here.
