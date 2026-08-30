# LetsAssist application protocol 0.3.88

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.88`.

No protocol change. The control and video wire formats, the version
negotiation, the capability bits and the codec negotiation are all unchanged
from 0.3.87.

This release changes how the sender reacts to its own video stream closing
underneath it during teardown, and raises the picture-rate floor the assistant
falls back to when a swap chain stalls. Both are local behaviour; nothing on
the wire moves.
