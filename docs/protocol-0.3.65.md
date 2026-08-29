# LetsAssist application protocol 0.3.65

Peers require exact protocol version `0.3.65` and ALPN `letsassist-0.3.65`.

Message layouts, H.264 video framing, remote input, cursor-state payloads, and authenticated direction
rules are unchanged from `0.3.64`. The version advances to isolate the corrected asynchronous QUIC
video-send ownership and adaptive-pacing recovery behavior during physical two-peer tests. H.265/HEVC
is not advertised or sent in this version.
