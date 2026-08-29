# LetsAssist application protocol 0.3.78

Peers require exact protocol version `0.3.78` and ALPN `letsassist-0.3.78`.

The authenticated frame layouts and video feedback message are unchanged from
`0.3.77`. The version increment prevents mixed test binaries while version
`0.3.78` changes assistant-side decoded-frame scheduling, presenter target
rebinding, and receiver-feedback accounting only.
