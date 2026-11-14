# LetsAssist application protocol 0.3.5

Version `0.3.5` retains every application message and wire layout from
[protocol 0.3.4](protocol-0.3.4.md). No payload or framing layout changes.

The negotiated patch byte is `5`, and the QUIC ALPN is `letsassist-0.3.5`; peers require an exact
version match. The version boundary keeps the 10 FPS test baseline distinguishable from the 5 FPS
baseline in diagnostics and prevents accidental mixed-version test sessions.
