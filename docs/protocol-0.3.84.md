# LetsAssist application protocol 0.3.84

Peers require exact protocol version `0.3.84` and ALPN
`letsassist-0.3.84`.

The control and video wire formats are unchanged from 0.3.80. Versions 0.3.81
to 0.3.84 changed only local behaviour on each side: asynchronous decoding,
time-based queue budgets, in-place key-frame and bitrate control through
`ICodecAPI`, hardware DXVA decoding, and decoded-timestamp handling.

Two existing messages are used differently, without any format change:

- `VIDEO_RECEIVER_FEEDBACK` is now sent once per second instead of once per
  five seconds, because the Assistito uses it as a control signal rather than
  as telemetry. `DisplayQueueMilliseconds` carries the highest receiver
  backlog observed since the previous report, including the decode queue,
  instead of an instantaneous sample; `StaleFramesReplacedSinceLastReport`
  additionally counts frames the decoder had to discard.
- `VIDEO_KEYFRAME_REQUEST` is unchanged on the wire, but the Assistito now
  satisfies it by arming a key frame on the running encoder rather than
  rebuilding it.

A peer running 0.3.80 through 0.3.83 will refuse to negotiate, so the two
sides cannot mix an asynchronous decoder with a sender that assumes the older
feedback cadence.
