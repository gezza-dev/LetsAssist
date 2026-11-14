# LetsAssist 0.3.4 architecture

Version `0.3.4` retains the authenticated screen and input architecture from
[0.3.3](architecture-0.3.3.md) and adds a bounded low-latency video path.

The Windows Media Foundation H.264 encoder and decoder set `MF_LOW_LATENCY` before media-type
negotiation. MsQuic internal send buffering is disabled, so the application's pending-video byte
counter tracks buffers retained until acknowledgment instead of only until an internal copy.

Before encoding a captured frame, a platform-neutral backpressure sink checks the acknowledged-send
backlog. When more than 128 KiB remains outstanding, the new raw capture is discarded before it enters
the encoder. Already encoded H.264 packets are never selectively discarded because later inter-frames
may depend on them. The assistant continues to use a single latest-decoded-frame slot, replacing a
decoded frame if the GUI has not displayed it yet.

Every five seconds the receiver reports capture-to-encoded latency, maximum latency, unacknowledged
QUIC bytes, and discarded stale captures. The assistant reports decoded-to-GUI queue latency and
replaced decoded frames. These diagnostics contain counts and timings only, never pixels or input.

The initial target remains 5 FPS, 2 Mbit/s, primary monitor, and at most 1280x720. Frame-rate or bitrate
changes will be based on two-peer telemetry rather than assumptions.
