# LetsAssist application protocol 0.3.59

Peers require exact protocol version `0.3.59` and ALPN `letsassist-0.3.59`.

Message layouts, H.264 video framing, adaptive feedback, and authenticated direction rules are unchanged
from `0.3.58`. The version advances so physical tests cannot mix the deferred-GPU-readback sender with an
older capture pipeline. H.265/HEVC is not advertised or sent in this version.
