# LetsAssist application protocol 0.3.33

Version `0.3.33` retains every application message, capability, payload, and heartbeat rule from
[protocol 0.3.32](protocol-0.3.32.md). The negotiated patch byte is `33`, and the QUIC ALPN is
`letsassist-0.3.33`; peers continue to require an exact version match.

The `LAV1` video stream now permits additional ordered configuration messages after the initial
configuration and before end of stream. Each configuration still consumes the next monotonic video
sequence number and must precede any frame encoded with its parameters. This allows an authenticated
receiver to change H.264 target bitrate without opening a new stream or changing the application
control protocol. Frames before the new configuration remain governed by the previous configuration;
messages after end of stream remain invalid.
