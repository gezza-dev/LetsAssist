# LetsAssist application protocol 0.3.114

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.114`.

No protocol change. A temporary password refused before it is sent is now
shown to the operator and asked again instead of being written only to the
log. Nothing crosses the wire that did not cross it in 0.3.113.
