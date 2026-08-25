# LetsAssist application protocol 0.3.42

Version `0.3.42` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.41](protocol-0.3.41.md). The negotiated patch byte is `42`, and the
QUIC ALPN is `letsassist-0.3.42`; peers continue to require an exact version match.

Opaque cursor composition is local assistant GUI behavior. Cursor shape identifiers, normalized
coordinates, visibility, capability negotiation, and all other wire fields remain unchanged.
