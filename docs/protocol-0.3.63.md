# LetsAssist application protocol 0.3.63

Peers require exact protocol version `0.3.63` and ALPN `letsassist-0.3.63`.

Message layouts, H.264 video framing, remote-input coordinates, cursor-state payloads, adaptive
feedback, and authenticated direction rules are unchanged from `0.3.62`. The version advances so the
native-local-cursor assistant cannot be mixed accidentally with the older overlay-position prediction
during physical latency tests. H.265/HEVC is not advertised or sent in this version.
