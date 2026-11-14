# LetsAssist application protocol 0.3.21

Version `0.3.21` retains every message, wire layout, and heartbeat rule from
[protocol 0.3.20](protocol-0.3.20.md). IPv4, IPv6, and hostname selection are transport concerns and do
not appear in protocol messages or the OPAQUE authentication transcript.

The negotiated patch byte is `21`, and the QUIC ALPN is `letsassist-0.3.21`. Peers continue to require
an exact version match.
