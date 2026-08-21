# LetsAssist application protocol 0.3.20

Version `0.3.20` retains every message and wire layout from
[protocol 0.3.19](protocol-0.3.19.md). It tightens the existing ready-session heartbeat behavior:

- only one locally originated `PING` may be outstanding;
- its `PONG` must contain the exact 64-bit nonce;
- no response within 15 seconds closes the local transport;
- an unexpected `PONG` nonce is a protocol error.

The negotiated patch byte is `20`, and the QUIC ALPN is `letsassist-0.3.20`. Peers continue to require
an exact version match so both endpoints apply the same liveness rules.
