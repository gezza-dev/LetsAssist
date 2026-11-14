# LetsAssist application protocol 0.3.52

Version `0.3.52` retains every application message, capability, payload, heartbeat rule, video framing
rule, and authentication transcript field from [protocol 0.3.51](protocol-0.3.51.md). The negotiated
patch byte is `52`, and the QUIC ALPN is `letsassist-0.3.52`; peers continue to require an exact version
match.

Windows build detection, selection between the MsQuic Schannel and OpenSSL TLS providers, PKCS#12
credential creation, and portable peer-certificate conversion are isolated local platform behavior.
They add no message or credential material to the wire. Both providers continue to feed the receiver
leaf-certificate SHA-256 fingerprint into the existing OPAQUE authentication transcript.
