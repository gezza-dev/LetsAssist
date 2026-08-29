# LetsAssist application protocol 0.3.75

Peers require exact protocol version `0.3.75` and ALPN `letsassist-0.3.75`.

The authenticated frame layouts and video feedback message are unchanged from
`0.3.74`. Version `0.3.75` only exposes the local Windows display-session
classification in diagnostics; it is not sent over the wire.
