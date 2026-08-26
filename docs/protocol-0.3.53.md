# LetsAssist application protocol 0.3.53

Version `0.3.53` retains every application message, capability, payload, heartbeat rule, video framing
rule, and authentication transcript field from [protocol 0.3.52](protocol-0.3.52.md). The negotiated
patch byte is `53`, and the QUIC ALPN is `letsassist-0.3.53`; peers continue to require an exact version
match.

The dedicated assistant window, full-screen state, local cursor suppression, and input-focus release
are local GUI behavior. They add no field to the authenticated application protocol and do not change
the receiver's capture, cursor publication, or input permission boundaries.
