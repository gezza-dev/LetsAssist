# LetsAssist application protocol 0.3.36

Version `0.3.36` retains all messages, capabilities, payloads, heartbeat rules, and video framing
rules from [protocol 0.3.35](protocol-0.3.35.md). The negotiated patch byte is `36`, and the QUIC ALPN
is `letsassist-0.3.36`; peers continue to require an exact version match.

## New control message

| ID | Name | Direction | Payload |
|---:|---|---|---|
| 23 | `VIDEO_KEYFRAME_REQUEST` | Assistant to receiver | Empty |

The message is valid only after authentication, consent, negotiated screen-view/screen-capture
capabilities, and `VIDEO_RECEIVE_READY`. The receiver treats an early, reversed, unsupported, or
non-empty request as a protocol error.

Recovery reuses the existing video wire protocol: a normal configuration message precedes the fresh
key frame. No new video payload field or transport stream is introduced.
