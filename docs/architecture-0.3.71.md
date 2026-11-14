# LetsAssist 0.3.71 architecture

Version `0.3.71` gates adaptive bitrate recovery on observed encoder health. A recovery step is now
allowed only after three consecutive healthy telemetry samples with adequate encoded FPS, no replaced
or backpressured frames, and clear network, receiver, and sender pressure. Congestion reductions remain
immediate so the sender can shed load promptly.

Latest-frame encoder statistics now expose cumulative queue, replacement, encoded, and GPU-surface
counters across encoder generations. This keeps rate telemetry monotonic when a bitrate or resolution
change rebuilds the worker, while the per-generation counters remain available for diagnostics.
