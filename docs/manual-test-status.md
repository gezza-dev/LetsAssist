# Manual peer test status

This file records outcomes only. It must not contain support codes, certificate fingerprints, host
addresses, keys, tokens, or other sensitive test data.

| Date | Baseline | Result | Coverage |
|---|---|---|---|
| 2026-08-19 | 0.1 | Passed | Direct Windows LAN connection, PING/PONG, receiver and assistant disconnect |
| 2026-08-19 | 0.2 | Passed | Correct OPAQUE support code and negative wrong-code rejection |
| 2026-08-19 | 0.2.1 | Passed | Consent accepted, consent rejected, and automatic 60-second consent timeout |

The local Windows capture worker and Media Foundation H.264 prototype are validated automatically.
The next manual peer gate will be defined only after a consent-gated video channel and receiver-side
rendering exist. Baseline `0.2.8` validates a consent-gated framed video stream automatically, but the
application still does not connect capture or encoded frames to that stream.
