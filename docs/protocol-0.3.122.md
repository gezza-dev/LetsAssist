# LetsAssist application protocol 0.3.122

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.122`.

The session protocol is unchanged. What is new is a second, separate protocol:
the control plane, spoken to `wss://rendezvous.letsassist.net/session` and
`POST /identity`, before any session exists.

## Claiming an identity

`POST /identity` with a signed statement in the query string: `deviceKey`
(base64 raw Ed25519 public key), `issuedAt` (milliseconds), `nonce` (base64,
at least sixteen bytes), `signature` (base64), and `id` when reclaiming one
already held.

The signed text is

    letsassist|v1|identity|<deviceKey>|<subject>|<issuedAt>|<nonce>

where the subject is the identity being reclaimed, or `new` for a machine
asking for its first. Statements are good for two minutes either way, and each
identity refuses a nonce it has already answered to.

## Attaching

`GET /session?id=<nine digits>` upgraded to a WebSocket, then JSON messages.

From the peer: `hello` carrying a role of `receiver` or `assistant` and the
same shape of signed statement, whose subject is `<id>:<role>`; and `relay`
carrying an opaque `payload`.

From the rendezvous: `registered`, `session-request`, `peer-ready`,
`peer-gone`, `relay`, `error`.

## Envelopes

A `relay` payload is never read by the rendezvous. It presently carries one
message, sent by the assisted machine when an assistant asks for it:

    address <ipv4> <port>

That is a stepping stone. The overlay network will put its own address in the
same envelope, and nothing above it changes.
