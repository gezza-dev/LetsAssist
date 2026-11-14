# LetsAssist application protocol 0.3.40

Version `0.3.40` retains every application message, capability, payload, heartbeat rule, and video
framing rule from [protocol 0.3.39](protocol-0.3.39.md). The negotiated patch byte is `40`, and the
QUIC ALPN is `letsassist-0.3.40`; peers continue to require an exact version match.

DPI awareness is local Windows process policy. Transmitted video dimensions and normalized input and
cursor coordinates are unchanged, so no protocol field or capability is added.
