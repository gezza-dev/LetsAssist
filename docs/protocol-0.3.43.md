# LetsAssist application protocol 0.3.43

Version `0.3.43` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.42](protocol-0.3.42.md). The negotiated patch byte is `43`, and the
QUIC ALPN is `letsassist-0.3.43`; peers continue to require an exact version match.

Durable assisted-screen cursor painting is local Windows behavior. Cursor shape identifiers,
normalized coordinates, visibility, capability negotiation, and all other wire fields remain
unchanged.
