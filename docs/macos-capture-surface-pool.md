# ScreenCaptureKit surface pool

The Surface sender retains capture buffers across the latest-frame refresh sink,
asynchronous admission and VideoToolbox submission. ScreenCaptureKit's default
three-buffer pool can therefore run out of reusable surfaces. In the real capture
regression with the excluded session indicator, callbacks stop without a capture
error; input injection and QUIC remain responsive while the remote picture freezes.

The macOS backend configures five capture buffers. This enlarges the native surface
pool, not the application's video work queue: capture and encoding admission still
replace pending work with the latest frame. No pixel copy, codec or bitrate change
is introduced. See Apple's [queueDepth documentation](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/queuedepth)
and [ScreenCaptureKit session](https://developer.apple.com/videos/play/wwdc2022/10155/).

The opt-in regression uses the real capture backend, an excluded session indicator,
a temporary moving window, idle/resume cycles and the shared asynchronous encoder
pipeline. It checks packet progress during both resumed motion periods. It saves
only counters, not captured images. Run it against an already authorized, signed
test bundle; it does not request or reset privacy grants:

```sh
bash scripts/test-macos-capture-live.sh /absolute/path/to/LetsAssist.app both
```

Select `h264` or `hevc` to test one available hardware codec. ARM64 and Intel builds
use `LETSASSIST_MACOS_ARCH=arm64` and `x86_64` respectively. A translated Intel
process cannot certify Intel hardware behavior or Monterey compatibility.

The original 0.6.0 candidate fails this regression: only two H.264 packets in ten
seconds and no progress in either resumed motion period. With five buffers the
same ARM64 test produces over 470 H.264 packets and over 540 HEVC packets, with
progress in both motion periods. The user subsequently validated the adaptive-rate corrections on the physical
MacBook and Mac mini through Phase 4-r1. Windows and the final cross-platform
Phase 5 regression matrix remain pending.
