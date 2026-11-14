# LetsAssist 0.3.86 architecture

Version `0.3.86` prepares the protocol and the device identity for peers that
update independently. Until now both assumed a single development pair
upgrading in lockstep, which is workable while nothing is distributed and
untenable once it is. All four changes are cheap now and expensive later, which
is why they precede the remaining features rather than following them.

## Compatibility is a range, not an equality

The negotiated version previously had to match exactly on major, minor and
patch. It now requires the same major and a minor at or above
`LETSASSIST_PROTOCOL_MINIMUM_MINOR`; the patch never gates compatibility. A
newer peer is accepted and is responsible for speaking a subset this build
understands, which the two changes below make possible.

Relaxing the check alone would not have worked. The OPAQUE authentication
transcript binds the protocol version, and each peer built it from its own
`LETSASSIST_PROTOCOL_PATCH` constant: two builds differing by a patch would
have derived different transcripts and failed authentication with an opaque
cryptographic error, after the version check had already passed. The transcript
now binds both versions, in the same canonical role order already used for
names, nonces and capabilities. Two peers on different patches therefore derive
identical bytes, while a peer misreporting the other side still changes the
transcript, so a version downgrade stays detectable. The transcript prefix
moves from `v3` to `v4`.

## Unknown messages are skipped, not fatal

An unrecognised message type used to abort the connection, so no message could
ever be added without breaking every peer already in the field. Unknown frames
are now stepped over.

The validation order had to change for that to be safe. Skipping a frame means
trusting its declared length to find the next one, so the length is now bounded
and the frame fully buffered before the message type is examined. An oversized
length remains fatal, and a *known* message arriving out of order remains an
error: that is a protocol violation, not a version difference. Skipped frames
are counted and the last skipped type recorded, and the session reports them,
because silently dropping traffic would be worse than the defect being fixed.

## The codec is negotiated

Video codecs are advertised as session capabilities and the peers agree on one
rather than assuming it. This build advertises H.264 only; the capability bit
for HEVC is reserved so a later build can advertise it and older peers simply
will not match. `NegotiateVideoCodec` takes the intersection and prefers the
codec that costs fewer bits for equal quality, because the constrained side of
a remote assistance session is normally the assisted peer's uplink.

An agreed codec is now a precondition for sending video, alongside the roles
and the screen capabilities: streaming something the peer cannot decode is a
case to prevent, not to handle. The wire check that hard-coded H.264 now
accepts any codec this build's enumeration knows, matching how the message type
is already validated.

## The device identity is split in two

The nine-digit identifier was both the value the user reads out and the name of
the TLS certificate's key material. That conflation breaks under the planned
rendezvous, which assigns the identifier centrally: a machine that had never
reached the server would have no certificate, and therefore no listener, and
could not be assisted even over the local network — which the project requires
to work without any server at all.

They are now separate. The key identity is a local, stable 32-character value
that names the certificate and never leaves the machine. The rendezvous locator
remains the nine-digit value, still generated locally only because the
rendezvous does not exist yet. The identity file moves to a three-line v2
format; an installation predating the split keeps the identifier its user
already knows and gains a key identity, and the previous file is left in place
because it is the only record of that identifier.

A new certificate is created on first start after this change, named by the key
identity. The previous one is not removed: deleting certificates is
irreversible and is left to the operator.

## Wire format

No frame layout changed. The version negotiation, the capability bits and the
skipping rule all use fields that already existed, so this is a behavioural
release; peers still require the same negotiated patch until a build with a
different one exists to negotiate with.
