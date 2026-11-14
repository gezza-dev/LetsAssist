# LetsAssist application protocol 0.3.34

Version `0.3.34` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.33](protocol-0.3.33.md). The negotiated patch byte is `34`, and the
QUIC ALPN is `letsassist-0.3.34`; peers continue to require an exact version match.

Session summaries are local diagnostics only. They do not add an application message, video payload
field, control-stream data, or rendezvous traffic.
