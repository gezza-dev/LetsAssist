# LetsAssist application protocol 0.3.9

Version `0.3.9` retains every application message and wire layout from
[protocol 0.3.8](protocol-0.3.8.md). The global emergency hotkey invokes the existing authenticated
`CONTROL_REVOKED` message and introduces no new payload.

The negotiated patch byte is `9`, and the QUIC ALPN is `letsassist-0.3.9`; peers require an exact
version match so the emergency-stop behavior is present at both endpoints.
