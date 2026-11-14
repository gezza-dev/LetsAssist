# LetsAssist application protocol 0.3.60

Peers require exact protocol version `0.3.60` and ALPN `letsassist-0.3.60`.

Message layouts, H.264 video framing, cursor-state payloads, adaptive feedback, and authenticated
direction rules are unchanged from `0.3.59`. The version advances so physical tests cannot mix the
independent assistant cursor-overlay presentation with an older full-frame cursor-composition path.
H.265/HEVC is not advertised or sent in this version.
