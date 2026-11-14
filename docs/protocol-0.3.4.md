# LetsAssist application protocol 0.3.4

Version `0.3.4` retains all application and video wire messages from
[protocol 0.3.3](protocol-0.3.3.md). No payload or framing layout changes.

The negotiated patch byte is `4`, and the QUIC ALPN is `letsassist-0.3.4`; peers require an exact
version match. The version boundary prevents mixing the default-buffered video transport with the new
acknowledgment-aware low-latency behavior during testing.

Video remains encrypted on a dedicated reliable ordered QUIC stream. Backpressure drops a raw capture
before H.264 encoding; it never creates a sequence gap in the `LAV1` stream.
