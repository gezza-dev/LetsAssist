# LetsAssist application protocol 0.3.18

Version `0.3.18` retains every message and wire layout from
[protocol 0.3.17](protocol-0.3.17.md). Copying the local ID or temporary password is a GUI-only action
and does not add a message or transmit clipboard data.

The negotiated patch byte is `18`, and the QUIC ALPN is `letsassist-0.3.18`. Peers continue to require
an exact version match so the authenticated transcript and endpoint behavior remain unambiguous.
