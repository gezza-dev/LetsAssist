# LetsAssist 0.3.79 architecture

Version `0.3.79` keeps the `0.3.78` direct decoder-to-presenter path and
changes sender-side flow control. MsQuic now exposes cumulative submitted and
completed byte/send counters in addition to current pending bytes.

The capture pacing policy calculates an exponentially weighted completion
throughput and estimates transport queue delay. Congestion transitions require
a short dwell period, and the active capture interval moves progressively
toward its target instead of alternating abruptly between fixed rates.

Bitrate reconfiguration has a 20-second cooldown. Recovery requires six
healthy telemetry samples, and isolated single-frame drops no longer force an
immediate encoder reset. A one-second `Video flow` diagnostic reports capture
and encoded FPS, submitted/completed KiB, pending bytes, completion throughput,
estimated queue delay, and current/target pacing.

The latest-frame encoder remains the bounded-latency safety mechanism: when
capture outruns encoding, only the newest pending frame is retained.
