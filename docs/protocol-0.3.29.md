# LetsAssist application protocol 0.3.29

Version `0.3.29` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.28](protocol-0.3.28.md). Measured video-rate telemetry is local aggregate state and adds
no wire message or field.

The negotiated patch byte is `29`, and the QUIC ALPN is `letsassist-0.3.29`. Peers continue to require
an exact version match.
