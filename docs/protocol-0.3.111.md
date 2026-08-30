# LetsAssist application protocol 0.3.111

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.111`.

No protocol change. An MsQuic event handler that fails now returns
`QUIC_STATUS_INTERNAL_ERROR` instead of letting an exception escape into the
library, which ends the connection rather than the process. Nothing else
crosses the wire that did not cross it in 0.3.110.
