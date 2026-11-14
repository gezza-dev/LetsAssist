# LetsAssist application protocol 0.3.27

Version `0.3.27` retains every message, capability, payload, and heartbeat rule from
[protocol 0.3.26](protocol-0.3.26.md). The always-visible receiver session indicator is local Windows
behavior and adds no wire message.

The negotiated patch byte is `27`, and the QUIC ALPN is `letsassist-0.3.27`. Peers continue to require
an exact version match.
