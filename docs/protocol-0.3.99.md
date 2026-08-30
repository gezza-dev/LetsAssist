# LetsAssist application protocol 0.3.99

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.99`.

No protocol change. This release restores the assistant's frame-latency wait
bound to its 0.3.92 value. Nothing crosses the wire that did not cross it in
0.3.98.
