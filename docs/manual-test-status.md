# Manual peer test status

This file records outcomes only. It must not contain support codes, certificate fingerprints, host
addresses, keys, tokens, or other sensitive test data.

| Date | Baseline | Result | Coverage |
|---|---|---|---|
| 2026-08-19 | 0.1 | Passed | Direct Windows LAN connection, PING/PONG, receiver and assistant disconnect |
| 2026-08-19 | 0.2 | Passed | Correct OPAQUE support code and negative wrong-code rejection |
| 2026-08-19 | 0.2.1 | Passed | Consent accepted, consent rejected, and automatic 60-second consent timeout |

The local Windows capture worker and Media Foundation H.264 prototype are validated automatically.
The next manual peer gate will be defined after production lifecycle wiring exists. Baseline `0.2.10`
validates the consent-gated channel, framing, H.264 decoding, latest-frame handoff, and GUI renderer
startup automatically, but the application still does not connect capture or encoded frames to that
stream.
