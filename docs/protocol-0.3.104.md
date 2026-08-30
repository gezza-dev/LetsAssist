# LetsAssist application protocol 0.3.104

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.104`.

No protocol change. This release adds crash-surviving logging and stops a
presentation failure from ending the process. Nothing crosses the wire that
did not cross it in 0.3.103.
