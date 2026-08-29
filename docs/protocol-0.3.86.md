# LetsAssist application protocol 0.3.86

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.86`.

This is the first release in which the patch does not gate compatibility. Two
builds sharing the major and an acceptable minor negotiate, and the features
only one of them has are gated by `SESSION_CAPABILITIES`.

## Frame layout

Unchanged. The header still carries the magic, major, minor, message type and
payload length.

## Version negotiation

`PROTOCOL_VERSION` still carries major, minor and patch. The receiving peer now
accepts any version with the same major and a minor at or above its own
`LETSASSIST_PROTOCOL_MINIMUM_MINOR`, currently `3`.

The OPAQUE authentication transcript binds **both** peers' versions rather than
one, in receiver-then-assistant order alongside their names, nonces and
capabilities. Both sides therefore derive identical bytes across a patch
difference, and a peer misreporting the other side's version still produces a
different transcript. The transcript prefix is `LetsAssist OPAQUE transcript
v4`.

## Unknown messages

A message type outside the range this build implements is skipped using its
declared payload length, and the connection continues. The length bound is
enforced first, so an oversized frame is still rejected. A known message type
arriving out of sequence remains a protocol error.

## Capabilities

Two bits are added to `SESSION_CAPABILITIES`:

| Bit | Meaning |
|---|---|
| `0x200` | video codec H.264 |
| `0x400` | video codec H.265/HEVC, reserved and not advertised by this build |

`LETSASSIST_KNOWN_CAPABILITIES` becomes `0x7FF`, so a peer advertising the
reserved bit is not reported as using unknown capabilities.

Peers agree on the codec by intersecting these bits, preferring the denser one
when both are available. A session that shares no codec must not start video.

## Device identity

Not a wire change, but it affects what a peer presents. The TLS certificate is
now named by a local 32-character key identity rather than by the nine-digit
identifier, so a peer can hold a certificate and accept local connections
before any rendezvous server has assigned it a locator.
