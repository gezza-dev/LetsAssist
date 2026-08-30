# LetsAssist application protocol 0.3.87

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.87`.

No protocol change. The control and video wire formats, the version
negotiation, the capability bits and the codec negotiation are all unchanged
from 0.3.86.

This release fixes assistant-side presentation: a DXGI frame-latency wait that
could park the presenter worker permanently, leaving the remote desktop frozen
while decoding, input and the session itself continued normally.
