# LetsAssist application protocol 0.3.54

Version `0.3.54` retains every application message, capability, payload, heartbeat rule, video framing
rule, and authentication transcript field from [protocol 0.3.53](protocol-0.3.53.md). The negotiated
patch byte is `54`, and the QUIC ALPN is `letsassist-0.3.54`; peers require an exact version match.

Automatic test-mode control negotiation and the dedicated window's control button are local GUI
policy built from the existing `CONTROL_REQUEST`, `CONTROL_GRANTED`, `CONTROL_DENIED`, and
`CONTROL_REVOKED` messages. Higher profile ceilings alter only the values carried by the existing
video configuration frame. No message type, payload layout, permission boundary, or security rule is
added or weakened.
