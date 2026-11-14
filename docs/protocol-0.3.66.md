# LetsAssist application protocol 0.3.66

Peers require exact protocol version `0.3.66` and ALPN `letsassist-0.3.66`.

Message layouts, H.264 framing, authenticated direction rules, remote input, cursor state, and video
receiver feedback payloads are unchanged from `0.3.65`. The version advances to isolate the new
assistant D3D11 presentation behavior and the corrected interpretation of receiver display pressure.
H.265/HEVC is not advertised or sent in this version.
