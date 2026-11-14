# LetsAssist application protocol 0.3.61

Peers require exact protocol version `0.3.61` and ALPN `letsassist-0.3.61`.

Message layouts, H.264 video framing, cursor-state payloads, adaptive feedback, and authenticated
direction rules are unchanged from `0.3.60`. The version advances so physical tests cannot mix the
D3D11 NV12/DXGI encoder-input sender with an older CPU color-conversion sender. H.265/HEVC is not
advertised or sent in this version.
