# LetsAssist application protocol 0.3.49

Version `0.3.49` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.48](protocol-0.3.48.md). The negotiated patch byte is `49`, and the
QUIC ALPN is `letsassist-0.3.49`; peers continue to require an exact version match.

Hardware H.264 decoder interoperability is verified locally with synthetic data and adds no wire
message, capability, or production encoder change.
