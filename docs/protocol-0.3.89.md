# LetsAssist application protocol 0.3.89

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.89`.

No protocol change. The control and video wire formats, the version
negotiation, the capability bits and the codec negotiation are all unchanged
from 0.3.88. `VIDEO_RECEIVER_FEEDBACK` carries the same fields it always has:
what changed is how the sender interprets them.
