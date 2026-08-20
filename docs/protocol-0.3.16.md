# LetsAssist application protocol 0.3.16

Version `0.3.16` retains every message and wire layout from
[protocol 0.3.15](protocol-0.3.15.md). Temporary-password rotation occurs before listening and does not
add a message or transmit either the old or new password.

The negotiated patch byte is `16`, and the QUIC ALPN is `letsassist-0.3.16`. Peers continue to require
an exact version match so the authenticated transcript and endpoint behavior remain unambiguous.
