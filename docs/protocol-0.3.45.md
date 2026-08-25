# LetsAssist application protocol 0.3.45

Version `0.3.45` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.44](protocol-0.3.44.md). The negotiated patch byte is `45`, and the
QUIC ALPN is `letsassist-0.3.45`; peers continue to require an exact version match.

Hardware H.264 activation probing is local Windows capability inspection. It adds no protocol field,
message, capability, or diagnostic content sent to the peer.
