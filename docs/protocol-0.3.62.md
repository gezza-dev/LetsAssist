# LetsAssist application protocol 0.3.62

Peers require exact protocol version `0.3.62` and ALPN `letsassist-0.3.62`.

Message layouts, H.264 video framing, remote-input coordinates, cursor-state payloads, adaptive
feedback, and authenticated direction rules are unchanged from `0.3.61`. The version advances so a
physical cursor-latency test cannot mix the local-prediction assistant with an older round-trip-only
cursor presentation. H.265/HEVC is not advertised or sent in this version.
