# LetsAssist application protocol 0.3.32

Version `0.3.32` retains every message, capability, payload, heartbeat rule, and video framing rule
from [protocol 0.3.31](protocol-0.3.31.md). Process resource telemetry is sampled and logged locally;
it is never sent over the application or video streams.

The negotiated patch byte is `32`, and the QUIC ALPN is `letsassist-0.3.32`. Peers continue to require
an exact version match.
