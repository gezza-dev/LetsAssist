# LetsAssist 0.3.50 architecture

Version `0.3.50` retains the verified collaboration behavior from
[0.3.49](architecture-0.3.49.md) and introduces the first production-eligible Windows hardware H.264
sender with automatic software fallback.

`TWindowsMediaFoundationHardwareH264Encoder` implements the transport-neutral `IVideoEncoder`
contract. It activates the first hardware transform, unlocks asynchronous operation, configures the
existing NV12/H.264 media types, and consumes `NeedInput`, `HaveOutput`, and `DrainComplete` with
bounded waits. It supports repeated BGRA frames, output stream-change renegotiation, timestamps,
key-frame metadata, drain, reset, and capture-worker COM ownership.

`TFallbackVideoEncoder` is platform-neutral composition over two `IVideoEncoder` implementations.
The Windows GUI supplies the hardware encoder as primary and the established synchronous Media
Foundation encoder as fallback. Only `EVideoEncoder` failures trigger a switch, so transport or output
sink exceptions are not mistaken for hardware failures. The failed frame is retried with software;
subsequent frames remain on software until the next configuration/reset cycle.

Automated gates cover six hardware frames decoded end to end, hardware encoding on the real capture
worker thread, a deterministic primary failure followed by a complete software H.264 stream, and a
real-screen adaptive pipeline. The selected encoder and fallback transition are visible in local
content-free diagnostics.

This version now requires a manual two-peer LAN test before hardware preference is considered
validated for interactive use. Software fallback remains mandatory and is not removed.
