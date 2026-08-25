# LetsAssist application protocol 0.3.38

Version `0.3.38` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.37](protocol-0.3.37.md). The negotiated patch byte is `38`, and the
QUIC ALPN is `letsassist-0.3.38`; peers continue to require an exact version match.

Resolution adaptation reuses the existing video configuration message. A changed configuration is
sent before the first H.264 key frame at the new dimensions. Congestion thresholds and hysteresis are
local sender policy and add no application-protocol field.
