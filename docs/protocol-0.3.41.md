# LetsAssist application protocol 0.3.41

Version `0.3.41` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.40](protocol-0.3.40.md). The negotiated patch byte is `41`, and the
QUIC ALPN is `letsassist-0.3.41`; peers continue to require an exact version match.

Media Foundation hardware-encoder discovery is local Windows capability inspection. It adds no wire
field or capability and does not disclose encoder names or device details to the peer.
