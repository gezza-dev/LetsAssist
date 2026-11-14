# LetsAssist 0.3.23 architecture

Version `0.3.23` retains flexible dual-stack destinations from
[0.3.22](architecture-0.3.22.md) and adds a transport-neutral desktop-change filter before video
encoding and QUIC backpressure.

The filter keeps one byte-exact copy of the last forwarded BGRA frame. Identical captures are dropped
without entering the scaler or H.264 encoder. A duplicate is nevertheless forwarded after at most two
seconds of unchanged captured content, providing a periodic refresh while still reducing steady-state
GDI bandwidth and CPU work. Geometry or pixel-format changes always force a new frame.

Windows Desktop Duplication commonly reports an unchanged desktop as no available frame, so it can
quiesce before reaching this filter. GDI always returns a complete capture and therefore benefits
directly. Telemetry distinguishes duplicate-frame drops from QUIC-backpressure drops. Pixels remain
in memory only and are never logged or saved.

