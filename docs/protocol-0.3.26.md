# LetsAssist application protocol 0.3.26

Version `0.3.26` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.25](protocol-0.3.25.md). The assisted-screen cursor overlay is local Windows behavior and
adds no wire message.

The negotiated patch byte is `26`, and the QUIC ALPN is `letsassist-0.3.26`. Peers continue to require
an exact version match.
