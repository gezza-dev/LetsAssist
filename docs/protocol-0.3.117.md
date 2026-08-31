# LetsAssist application protocol 0.3.117

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.117`.

No protocol change. The assistant now actually sends its disconnect when the
operator asks for one, where before the session was only ended by the
assistant's process exiting. The message itself is unchanged.
