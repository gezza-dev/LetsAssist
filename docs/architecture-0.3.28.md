# LetsAssist 0.3.28 architecture

Version `0.3.28` retains the receiver safety overlays from
[0.3.27](architecture-0.3.27.md) and begins phase-6 video optimization with activity-based capture
pacing.

The platform-neutral capture worker accepts an optional pacing policy from its frame sink. Without a
policy it preserves the configured fixed frame rate. The desktop-change video sink implements the
policy: it requests a 100 ms capture interval while content changes, switches to 500 ms after one
second without a changed frame, and returns to 100 ms when a changed capture is observed. Worker and
filter statistics expose interval changes for diagnostics.

Duplicate-frame filtering, the two-second periodic refresh, encoder configuration, QUIC
backpressure, and latest-frame display semantics are unchanged. An idle desktop can therefore take
up to approximately 500 ms to detect its first change; subsequent captures run at 10 FPS. The GUI
telemetry identifies the current interval as `active` or `idle` without logging screen content.

The policy is transport- and platform-independent. It introduces no Windows dependency into the
common capture or video units and makes no application-protocol framing change beyond exact patch
version negotiation.
