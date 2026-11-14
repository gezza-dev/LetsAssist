# LetsAssist application protocol 0.3.6

Version `0.3.6` retains every application message and wire layout from
[protocol 0.3.5](protocol-0.3.5.md). No payload or framing layout changes.

The negotiated patch byte is `6`, and the QUIC ALPN is `letsassist-0.3.6`; peers require an exact
version match. The version boundary identifies the disconnect-race and 20 Hz display-sampling baseline
in diagnostics.
