# LetsAssist application protocol 0.3.50

Version `0.3.50` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.49](protocol-0.3.49.md). The negotiated patch byte is `50`, and the
QUIC ALPN is `letsassist-0.3.50`; peers continue to require an exact version match.

Hardware-preferred H.264 encoding changes only the local Windows encoder implementation. Encoded
frames continue to use the existing H.264 framing, timestamps, key-frame flag, configuration message,
and reliable QUIC video stream. No hardware or driver identity is sent to the peer.
