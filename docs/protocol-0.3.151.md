# LetsAssist application protocol 0.3.151

Peers require major `0` and a minor at or above `3`; ALPN
`letsassist-0.3.151`.

The session protocol over QUIC is unchanged since 0.3.122. What has grown is
the control plane: the envelopes carried by the rendezvous, which now prove a
password and hand over a key into a private network before any address is
given out.

One correction belongs here. Until 0.3.145 the version announced in
`PROTOCOL_VERSION` was written by hand alongside the version in the ALPN, and
the two had drifted: 0.3.144 agreed an ALPN of `letsassist-0.3.144` and told
its peer it was 0.3.143. The ALPN is what has to match and it did, so nothing
failed - but the field a person reads when diagnosing a mismatched pair was
wrong. The two forms are now checked against each other by a test.

## Claiming an identity

Unchanged. `POST /identity` with a signed statement in the query string:
`deviceKey` (base64 raw Ed25519 public key), `issuedAt` (milliseconds), `nonce`
(base64, at least sixteen bytes), `signature` (base64), and `id` when
reclaiming one already held.

The signed text is

    letsassist|v1|identity|<deviceKey>|<subject>|<issuedAt>|<nonce>

where the subject is the identity being reclaimed, or `new` for a machine
asking for its first. Statements are good for two minutes either way, and each
identity refuses a nonce it has already answered to.

A refusal is now distinguished from a failure. `429` is a rate limit, `5xx` and
an unanswered request are the rendezvous being unreachable, and only a plain
refusal means the identity belongs to somebody else. A machine that cannot ask
keeps the number it has rather than coming back with one nobody was told.

## Attaching

Unchanged. `GET /session?id=<nine digits>` upgraded to a WebSocket, then JSON
messages.

From the peer: `hello` carrying a role of `receiver` or `assistant` and the
same shape of signed statement, whose subject is `<id>:<role>`; and `relay`
carrying an opaque `payload`.

From the rendezvous: `registered`, `session-request`, `peer-ready`,
`peer-gone`, `relay`, `error`.

## Envelopes

A `relay` payload is still never read by the rendezvous. Where 0.3.122 carried
one message, there are now three groups of them, and the order they travel in
is the point: nothing that identifies or admits anybody is sent before the
password has been proved.

Every envelope is a single line of text whose first word says what it is.
Binary values are base64 of the bytes themselves, never of a string built from
them.

### Admission

An OPAQUE exchange (RFC 9807), run over the relay before an address exists.
The assisted machine is the server and the technician is the client, which is
the same way round as the session on QUIC.

    admit-offer    <version> <name-b64> <nonce-b64>
    admit-request  <version> <name-b64> <nonce-b64> <ke1-b64>
    admit-response <ke2-b64>
    admit-proof    <ke3-b64>
    admit-ok
    admit-no

`<version>` is the protocol version as `major.minor.patch`. The names and
nonces of both ends enter the authentication transcript, together with the
label `LetsAssist admission: no channel` in place of a certificate
fingerprint - there is no TLS here to bind to, and saying so explicitly is
better than binding to nothing.

The exchange leaves both ends holding the same session key. It is that key,
and not the password, that everything after this is sealed under.

### The network credential

    network <sealed-b64>

Sealed with XChaCha20-Poly1305 under a subkey derived from the admission
session key with the label `LetsAssist network credential v1`, and
authenticated with the associated data

    technician to assisted <nine digits>

so that an envelope meant for one machine does not open at another, and one
travelling from technician to assisted machine cannot be replayed in the other
direction. The plaintext is one line:

    setup-key <key> <management-url-or-dash>

A dash means the NetBird cloud. The technician's personal access token never
appears here or anywhere else on the wire; where the token is the chosen
method, the key in this envelope was minted for this session alone.

### Addresses

    address <ipv4> <port>
    overlay <address> <port>

Both are sent by the assisted machine, and only after the password has been
proved. The first is the local address, which is reachable by a peer on the
same network and by nobody behind address translation. The second is where the
machine can be found on the private network, and it is sent when - and only
when - that network has come up.

The technician holds the first rather than dialling it whenever it has reason
to expect the second, and falls back to it when the private network does not
arrive. Which of the two a session used is not visible to anything above the
transport.
