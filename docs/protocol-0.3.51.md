# LetsAssist application protocol 0.3.51

Version `0.3.51` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.50](protocol-0.3.50.md). The negotiated patch byte is `51`, and the
QUIC ALPN is `letsassist-0.3.51`; peers continue to require an exact version match.

The `ICodecAPI` low-latency configuration and latency-triggered software fallback are local Windows
encoder behavior. Encoded frames continue to use the existing H.264 configuration, timestamp,
key-frame, sequence, and reliable QUIC video-stream framing. Encoder properties, timing thresholds,
hardware identity, and fallback state are never transmitted to the peer.
