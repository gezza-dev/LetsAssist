# Manual peer test status

This file records outcomes only. It must not contain support codes, certificate fingerprints, host
addresses, keys, tokens, or other sensitive test data.

| Date | Baseline | Result | Coverage |
|---|---|---|---|
| 2026-08-19 | 0.1 | Passed | Direct Windows LAN connection, PING/PONG, receiver and assistant disconnect |
| 2026-08-19 | 0.2 | Passed | Correct OPAQUE support code and negative wrong-code rejection |
| 2026-08-19 | 0.2.1 | Passed | Consent accepted, consent rejected, and automatic 60-second consent timeout |

Baseline `0.3.0` passes the automated capture, H.264 encode/decode, video framing, QUIC stream,
latest-frame handoff, and GUI startup gates. Its production lifecycle is now connected end to end.
The next required peer gate is manual confirmation that live primary-screen video appears and updates
correctly after consent, while heartbeat and disconnect remain functional.
