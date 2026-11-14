# LetsAssist application protocol 0.3.17

Version `0.3.17` retains every message and wire layout from
[protocol 0.3.16](protocol-0.3.16.md). The local security audit is outside the application protocol and
does not add a message or transmit audit data.

The negotiated patch byte is `17`, and the QUIC ALPN is `letsassist-0.3.17`. Peers continue to require
an exact version match so the authenticated transcript and endpoint behavior remain unambiguous.
