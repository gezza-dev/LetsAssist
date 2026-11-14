# LetsAssist application protocol 0.3.39

Version `0.3.39` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.38](protocol-0.3.38.md). The negotiated patch byte is `39`, and the
QUIC ALPN is `letsassist-0.3.39`; peers continue to require an exact version match.

Monitor selection is local receiver policy. Video configuration already carries the dimensions of the
selected and scaled source. Cursor and input coordinates remain normalized 16-bit values relative to
the transmitted frame, so no new wire field or capability is required.
