# LetsAssist application protocol 0.3.93

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.93`.

No protocol change. This release alters when the assistant presents frames it
has already received and decoded. Nothing crosses the wire that did not cross
it in 0.3.92.
