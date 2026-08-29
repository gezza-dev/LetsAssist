# LetsAssist application protocol 0.3.85

Peers require exact protocol version `0.3.85` and ALPN
`letsassist-0.3.85`.

The control and video wire formats are unchanged from 0.3.84, and so is the
one-second cadence of `VIDEO_RECEIVER_FEEDBACK`. This release only changes when
the sender acts on that message: receiver pressure is applied as each report
arrives instead of once per five-second telemetry sample.
