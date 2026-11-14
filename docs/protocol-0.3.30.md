# LetsAssist application protocol 0.3.30

Version `0.3.30` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.29](protocol-0.3.29.md). Congestion-aware capture pacing is local sender behavior and
adds no wire message or field.

The negotiated patch byte is `30`, and the QUIC ALPN is `letsassist-0.3.30`. Peers continue to require
an exact version match.
