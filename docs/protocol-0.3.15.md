# LetsAssist application protocol 0.3.15

Version `0.3.15` retains every message and wire layout from
[protocol 0.3.14](protocol-0.3.14.md). Authentication retry throttling is receiver-local state and does
not add a message or expose attempt counters to the peer.

The negotiated patch byte is `15`, and the QUIC ALPN is `letsassist-0.3.15`. Peers continue to require
an exact version match so the authenticated transcript and endpoint behavior remain unambiguous.
