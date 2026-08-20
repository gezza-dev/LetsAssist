# LetsAssist application protocol 0.3.11

Version `0.3.11` retains every application message and wire layout from
[protocol 0.3.10](protocol-0.3.10.md). Automatic certificate creation is a Windows platform and TLS
credential-management change; no certificate or private-key material is added to the application
protocol.

The receiver still exposes its SHA-256 certificate fingerprint for out-of-band pinning by the
assistant. The persistent device ID remains local metadata and the temporary eight-character password
remains the only OPAQUE credential.

The negotiated patch byte is `11`, and the QUIC ALPN is `letsassist-0.3.11`; peers require an exact
version match.
