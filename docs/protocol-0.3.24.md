# LetsAssist application protocol 0.3.24

Version `0.3.24` retains every message and heartbeat rule from
[protocol 0.3.23](protocol-0.3.23.md) and adds `REMOTE_CURSOR_STATE` (`22`).

The eight-byte cursor payload contains:

| Offset | Size | Meaning |
|---|---:|---|
| 0 | 1 | Cursor wire version (`1`) |
| 1 | 1 | Flags; bit 0 means visible |
| 2 | 1 | Transport-neutral system-cursor shape |
| 3 | 1 | Reserved, zero |
| 4 | 2 | Normalized X coordinate, unsigned big-endian |
| 6 | 2 | Normalized Y coordinate, unsigned big-endian |

The receiver advertises `remote-cursor-send`; the assistant advertises `remote-cursor-receive`. Both
capabilities are included in the authenticated OPAQUE context. The message is valid only in the ready
state and only in the receiver-to-assistant direction.

The negotiated patch byte is `24`, and the QUIC ALPN is `letsassist-0.3.24`. Peers continue to require
an exact version match.
