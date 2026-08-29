# LetsAssist application protocol 0.3.71

Peers require exact protocol version `0.3.71` and ALPN `letsassist-0.3.71`.

Message layouts and authenticated video feedback are unchanged from `0.3.70`. The version advances
to identify encoder-health-gated bitrate recovery and monotonic sender telemetry. H.265/HEVC is not
advertised or sent in this version.
