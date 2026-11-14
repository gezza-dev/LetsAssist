# LetsAssist 0.3.5 architecture

Version `0.3.5` retains the bounded low-latency pipeline from
[0.3.4](architecture-0.3.4.md). The successful two-peer `0.3.4` comparison reported encoding normally
between 15 and 32 ms with a 47 ms maximum, almost no unacknowledged QUIC data, no stale captures, and
no replaced decoded frames.

The receiver therefore raises its primary-screen capture target from 5 to 10 FPS. The 2 Mbit/s bitrate,
1280x720 maximum frame size, Media Foundation low-latency mode, 128 KiB pre-encode backpressure limit,
and latest-decoded-frame display slot remain unchanged. This isolates frame cadence as the only video
behavior change and preserves the existing safeguards if a slower link cannot sustain the higher rate.

Automated real-screen encoding now runs at the same 10 FPS target and requires at least eight captures
in its 1.5-second window. A two-peer LAN test must verify perceived responsiveness, image readability,
encoding time, pending QUIC bytes, display-queue latency, and stale-frame counters before any adaptive
quality work begins.
