# LetsAssist application protocol 0.3.55

Version `0.3.55` retains every application message, capability, payload, heartbeat rule, video framing
rule, permission boundary, and authentication transcript field from
[protocol 0.3.54](protocol-0.3.54.md). The negotiated patch byte is `55`, and the QUIC ALPN is
`letsassist-0.3.55`; peers require an exact version match.

The latest-frame encoder worker, moving-window encoder health check, disabled periodic unchanged-frame
refresh, persistent GUI composition bitmap, and double-buffered remote window are local pipeline and
presentation policies. They do not add a message type or change a wire payload. Explicit and automatic
recovery continue to use the authenticated `VIDEO_KEYFRAME_REQUEST` message.
