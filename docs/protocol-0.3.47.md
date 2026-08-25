# LetsAssist application protocol 0.3.47

Version `0.3.47` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.46](protocol-0.3.46.md). The negotiated patch byte is `47`, and the
QUIC ALPN is `letsassist-0.3.47`; peers continue to require an exact version match.

Hardware H.264 stream-readiness testing is local Windows capability inspection. It sends no data to
the peer and changes neither the wire format nor the production software-encoding path.
