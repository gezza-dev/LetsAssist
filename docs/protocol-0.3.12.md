# LetsAssist application protocol 0.3.12

Version `0.3.12` retains every application message and wire layout from
[protocol 0.3.11](protocol-0.3.11.md). The authentication transcript changes from version 1 to version
2 and now includes the receiver TLS certificate SHA-256 fingerprint immediately after the negotiated
protocol version.

The fingerprint is obtained locally from the TLS endpoints and is never added as a new application
message. Both roles must construct the same transcript. A certificate substitution or unavailable
binding causes OPAQUE authentication to fail before consent and session readiness.

The negotiated patch byte is `12`, and the QUIC ALPN is `letsassist-0.3.12`; peers require an exact
version match.
