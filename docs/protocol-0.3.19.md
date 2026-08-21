# LetsAssist application protocol 0.3.19

Version `0.3.19` retains every message and wire layout from
[protocol 0.3.18](protocol-0.3.18.md). The correction is confined to local Windows clipboard handling
and does not add a message or transmit clipboard data.

The negotiated patch byte is `19`, and the QUIC ALPN is `letsassist-0.3.19`. Peers continue to require
an exact version match so the authenticated transcript and endpoint behavior remain unambiguous.
