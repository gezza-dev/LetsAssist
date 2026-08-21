# LetsAssist application protocol 0.3.25

Version `0.3.25` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.24](protocol-0.3.24.md). The assisted-screen cursor-visibility correction is local
Windows behavior and adds no wire message.

The negotiated patch byte is `25`, and the QUIC ALPN is `letsassist-0.3.25`. Peers continue to require
an exact version match.
