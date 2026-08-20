# LetsAssist application protocol 0.3.7

Version `0.3.7` retains every application message and wire layout from
[protocol 0.3.6](protocol-0.3.6.md). Caps Lock uses the existing `REMOTE_INPUT_EVENT` keyboard record
with HID usage page 7 and usage ID 57.

The negotiated patch byte is `7`, and the QUIC ALPN is `letsassist-0.3.7`; peers require an exact
version match so the complete sender and receiver key mappings are always tested together.
