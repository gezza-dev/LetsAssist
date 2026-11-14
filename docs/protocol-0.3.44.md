# LetsAssist application protocol 0.3.44

Version `0.3.44` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.43](protocol-0.3.43.md). The negotiated patch byte is `44`, and the
QUIC ALPN is `letsassist-0.3.44`; peers continue to require an exact version match.

High-contrast assisted-screen I-beam rendering is local Windows behavior. Cursor shape identifiers,
normalized coordinates, visibility, capability negotiation, and all other wire fields remain
unchanged.
