# LetsAssist application protocol 0.3.79

Peers require exact protocol version `0.3.79` and ALPN
`letsassist-0.3.79`.

The wire message formats are unchanged from `0.3.78`. The exact-version bump
prevents mixing peers whose sender flow-control and bitrate adaptation behavior
differs during the manual validation cycle.
