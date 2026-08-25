# LetsAssist application protocol 0.3.48

Version `0.3.48` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.47](protocol-0.3.47.md). The negotiated patch byte is `48`, and the
QUIC ALPN is `letsassist-0.3.48`; peers continue to require an exact version match.

The synthetic hardware H.264 input/output/drain test is strictly local. It changes no wire message,
capability, or production encoder selection.
