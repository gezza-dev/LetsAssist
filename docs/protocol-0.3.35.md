# LetsAssist application protocol 0.3.35

Version `0.3.35` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.34](protocol-0.3.34.md). The negotiated patch byte is `35`, and the
QUIC ALPN is `letsassist-0.3.35`; peers continue to require an exact version match.

The corrected assistant session duration and single-emission guard affect local diagnostics only.
They do not add an application message, video payload field, control-stream data, or rendezvous
traffic.
