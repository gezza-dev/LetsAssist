# LetsAssist application protocol 0.3.23

Version `0.3.23` retains every message, wire layout, and heartbeat rule from
[protocol 0.3.22](protocol-0.3.22.md). Desktop-change filtering is local sender behavior and adds no
message type, content hash, or pixel data to the application control protocol.

The negotiated patch byte is `23`, and the QUIC ALPN is `letsassist-0.3.23`. Peers continue to require
an exact version match.
