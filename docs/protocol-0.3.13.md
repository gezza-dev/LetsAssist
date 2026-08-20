# LetsAssist application protocol 0.3.13

Version `0.3.13` adds message type `21`, `SESSION_CAPABILITIES`, to
[protocol 0.3.12](protocol-0.3.12.md). Its payload is one unsigned 64-bit bitset in network byte order:

| Bit | Capability | Direction |
|---:|---|---|
| 0 | Screen capture | Receiver can produce screen video |
| 1 | Screen view | Assistant can receive and display screen video |
| 2 | Remote-input send | Assistant can produce normalized input events |
| 3 | Remote-input receive | Receiver can inject normalized input events |
| 4 | Clipboard text | Endpoint can send and receive bounded UTF-8 clipboard text |

Unknown bits are preserved for diagnostics but confer no permission. The message must occur exactly
once during negotiation. A missing message prevents authentication; a duplicate or malformed payload
fails the protocol.

The OPAQUE authentication transcript advances to version 3 and includes the receiver and assistant
capability sets after their respective nonce values. This authenticates negotiation and rejects a
capability downgrade. Capability advertisement never replaces OPAQUE authentication, local consent, or
the separate remote-control permission.

The negotiated patch byte is `13`, and the QUIC ALPN is `letsassist-0.3.13`; peers require an exact
version match.
