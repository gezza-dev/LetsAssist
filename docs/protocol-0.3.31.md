# LetsAssist application protocol 0.3.31

Version `0.3.31` retains every message, capability, payload, heartbeat rule, and video framing rule
from [protocol 0.3.30](protocol-0.3.30.md). Video profile selection is local sender configuration;
the existing video configuration record communicates its resulting dimensions, FPS, and bitrate.

The negotiated patch byte is `31`, and the QUIC ALPN is `letsassist-0.3.31`. Peers continue to require
an exact version match.
