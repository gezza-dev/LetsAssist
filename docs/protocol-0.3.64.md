# LetsAssist application protocol 0.3.64

Peers require exact protocol version `0.3.64` and ALPN `letsassist-0.3.64`.

Message layouts, H.264 video framing, remote input, cursor-state payloads, and authenticated direction
rules are unchanged from `0.3.63`. Existing `VIDEO_RECEIVER_FEEDBACK` samples now also control the
sender's adaptive frame pacing, so the version advances to keep the new high-FPS behavior isolated
during two-peer tests. H.265/HEVC is not advertised or sent in this version.
