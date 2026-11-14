# LetsAssist application protocol 0.3.46

Version `0.3.46` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.45](protocol-0.3.45.md). The negotiated patch byte is `46`, and the
QUIC ALPN is `letsassist-0.3.46`; peers continue to require an exact version match.

Hardware H.264 asynchronous-event probing is local Windows capability inspection. It adds no
protocol field, message, capability, or diagnostic content sent to the peer. The production session
continues to use the verified software encoder.
