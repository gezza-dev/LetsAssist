# LetsAssist application protocol 0.3.8

Version `0.3.8` retains every application message and wire layout from
[protocol 0.3.7](protocol-0.3.7.md) and adds one control-stream message:

| Value | Name | Sender | Valid state | Payload |
|---:|---|---|---|---|
| 20 | `CLIPBOARD_TEXT` | Either peer | `Ready` | 0 to 16384 bytes of valid UTF-8 text |

`CLIPBOARD_TEXT` is carried on the reliable ordered application-control stream. It is rejected before
authentication and consent. The payload may be empty, but embedded NUL, malformed or overlong UTF-8,
UTF-16 surrogate code points, and code points above U+10FFFF are invalid. The message is independent
of remote-control permission and its content must not be logged.

The negotiated patch byte is `8`, and the QUIC ALPN is `letsassist-0.3.8`; peers require an exact
version match.
