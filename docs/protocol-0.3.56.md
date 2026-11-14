# LetsAssist application protocol 0.3.56

Peers require exact protocol version `0.3.56` and ALPN `letsassist-0.3.56`.

`VIDEO_RECEIVER_FEEDBACK` (type 24) is an authenticated assistant-to-receiver control message. Its
ten-byte big-endian payload contains five unsigned 16-bit values: display queue milliseconds, decoded
FPS times ten, displayed FPS times ten, stale decoded frames replaced since the previous feedback, and
receiver CPU percent times ten. CPU values above 1000 are rejected.

The receiver advertises `video-feedback-receive`; the assistant advertises `video-feedback-send`.
The message is accepted only after video receive readiness and only with both negotiated capabilities.
