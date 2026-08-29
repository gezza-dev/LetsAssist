# LetsAssist 0.3.64 architecture

Version `0.3.64` retains the native assistant cursor from `0.3.63` and raises the useful video ceiling
without turning the stream into a fixed-rate producer. The Quality, Balanced, and Data saver profiles
now advertise peak capture rates of 24, 20, and 12 FPS. After one second without a changed desktop
image, their DXGI polling rates fall to 10, 8, and 5 FPS; unchanged images are still not encoded or
sent.

The sender combines three pacing signals: sustained unacknowledged QUIC bytes, local encoder/CPU
pressure, and authenticated receiver feedback describing decode rate, display rate, stale-frame
replacement, queue latency, and CPU. Clear conditions permit the selected peak. Elevated pressure
caps active capture at approximately 15 FPS and severe pressure at 10 FPS. The latest-frame encoder
continues to replace stale work rather than accumulate latency.

Normal H.264 frames at 2304x1440 can exceed the former 128 KiB queue threshold, so the backpressure
window is now 512 KiB and congestion pacing begins only after sustained queued data exceeds the normal
single-frame range. Bitrate and emergency resolution adaptation remain available after pacing.

The D3D11 Desktop Duplication, GPU BGRA-to-NV12 conversion, DXGI Media Foundation input, H.264 framing,
and proportional assistant presentation paths are unchanged. H.265/HEVC negotiation remains a later
protocol capability.
