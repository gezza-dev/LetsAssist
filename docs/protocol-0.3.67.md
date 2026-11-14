# LetsAssist application protocol 0.3.67

Peers require exact protocol version `0.3.67` and ALPN `letsassist-0.3.67`.

Message layouts, H.264 framing, authenticated direction rules, remote input, cursor state, and video
receiver feedback payloads are unchanged from `0.3.66`. The version advances to isolate cached-frame
DXGI resize presentation and non-disconnecting hardware-encoder startup recovery. H.265/HEVC is not
advertised or sent in this version.
