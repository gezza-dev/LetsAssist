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

## An identity is held by a key, not by a name

A peer presents an Ed25519 public key and a signature over a fresh statement,
so what carries a claim is possession of the private key. The rendezvous never
sees a private key, and the public key it does see authorises nothing except
being the same machine as last time.

The statement names its purpose and its subject, so a signature that
authorises claiming an identity cannot be replayed to attach a socket to it,
and one made to attach as the assistant cannot be presented to attach as the
assisted machine. Statements are good for two minutes either way - a peer
whose clock runs fast is as much a problem as a captured statement presented
later - and each identity refuses a nonce it has already answered to, because
a signature is a bearer token for as long as it is fresh and so must work
exactly once.

Anyone may open a socket to an identity: the digits are meant to be told to
people. Being *seated as the assisted machine* is what requires the key.

One statement is not bound to an identity: the first request a machine ever
makes, which signs for `new` because it cannot yet name what it will be given.
A captured one could be presented again inside its two minutes to draw another
identity. That is squatting rather than impersonation - the identities drawn
belong to the same key - and the rate limit is what bounds it.

## Identities come back

A claim records when its owner was last seen, and an identity untouched for
ninety days can be taken by another machine. Long enough that a machine
switched off for a holiday keeps the number written on the note beside the
screen; short enough that identities abandoned for good return to the pool
rather than shrinking it for ever.

## Rate limiting is counted globally

Cloudflare's rate limiting binding is cheaper, but its counters are local to
the location the Worker runs in, so anyone spread across locations gets the
allowance many times over. That is the wrong property for the endpoint that
hands out identities, so this uses a Durable Object per caller: one of it
exists, so it counts once. Assignment happens once in a machine's life, so
being correct here costs almost nothing.

Keyed by the address the request came from, which is not an identity -
addresses are shared and easily changed. It bounds abuse; it is not what keeps
an identity safe. The signature is.

## Not yet done

- carrying the device key in the peer's existing TLS credential rather than
  beside it, so a machine has one identity and not two;
- the NetBird ephemeral key, which the technician's own client mints from a
  personal access token and never travels through here;
- deployment. Nothing here has been published.

## Deployment

Live at `https://rendezvous.letsassist.net`, as a Cloudflare Worker with two
SQLite-backed Durable Object namespaces.

The hostname is configured as a custom domain rather than a route, so
Cloudflare creates the DNS record and issues the certificate itself: the zone
carries no hand-made entry that could drift from what the Worker expects. A
custom domain points every path of the hostname at the Worker, which is what a
rendezvous wants, because it has exactly two and nothing else should answer
there.

    npm run deploy      # wrangler deploy

Deploying needs an authenticated wrangler (`npx wrangler login`) on an account
that holds the `letsassist.net` zone. Nothing secret lives in this repository:
the credential is wrangler's own, stored outside it.

`observability` is on, so a service whose failures happen on other people's
machines leaves something to read.
