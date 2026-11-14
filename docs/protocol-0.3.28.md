# LetsAssist application protocol 0.3.28

Version `0.3.28` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.27](protocol-0.3.27.md). Activity-based capture pacing is local sender behavior and adds
no wire message or field.

The negotiated patch byte is `28`, and the QUIC ALPN is `letsassist-0.3.28`. Peers continue to require
an exact version match.
