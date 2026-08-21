# LetsAssist application protocol 0.3.22

Version `0.3.22` retains every message, wire layout, and heartbeat rule from
[protocol 0.3.21](protocol-0.3.21.md). Flexible destination parsing is a local GUI-boundary concern
and does not appear in protocol messages or the OPAQUE authentication transcript.

The negotiated patch byte is `22`, and the QUIC ALPN is `letsassist-0.3.22`. Peers continue to require
an exact version match.
