# LetsAssist 0.3.72 architecture

Version `0.3.72` keeps sender and receiver/encoder pressure on the capture pacing
path, but prevents local encoder pressure from triggering synchronous bitrate
reconfiguration. Bitrate adaptation is driven by transport congestion only;
slow hardware encoder calls are handled by the latest-frame worker and pacing.

This avoids repeated Reset/Configure stalls while a window is moving. Encoder
health remains visible in telemetry and continues to gate upward bitrate recovery.
