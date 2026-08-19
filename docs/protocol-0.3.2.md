# LetsAssist application protocol 0.3.2

Version `0.3.2` retains all `0.3.1` control messages, consent/readiness rules, `LAS1` framing, and the
separate `LAV1` video stream. The negotiated patch byte is `2`, and the QUIC ALPN is
`letsassist-0.3.2`; peers require an exact version match.

The nine-digit temporary support ID and visible automatic-consent test policy are unchanged. Video
still cannot start until the receiver has authenticated the peer and received `VIDEO_RECEIVE_READY`.
No diagnostic message contains video data; new runtime logs expose only chunk sequence numbers,
dimensions, and byte counts.

See [protocol 0.3.1](protocol-0.3.1.md) for the complete authentication and test-policy delta from
`0.3.0`.
