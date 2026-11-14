# LetsAssist application protocol 0.3.37

Version `0.3.37` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.36](protocol-0.3.36.md). The negotiated patch byte is `37`, and the
QUIC ALPN is `letsassist-0.3.37`; peers continue to require an exact version match.

Automatic recovery reuses the authenticated empty `VIDEO_KEYFRAME_REQUEST` message introduced in
`0.3.36`. Timeout, cooldown, and retry policy remain local assistant behavior and add no wire field.
