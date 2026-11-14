# LetsAssist application protocol 0.3.68

Peers require exact protocol version `0.3.68` and ALPN `letsassist-0.3.68`.

Message layouts, H.264 framing, authenticated direction rules, remote input, cursor state, and video
receiver feedback payloads are unchanged from `0.3.67`. The version advances to isolate direct D3D11
decoded-surface presentation on the assistant. H.265/HEVC is not advertised or sent in this version.
