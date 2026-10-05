# Production video policy — 0.6.0 candidate

| Profile | Active FPS ceiling | Idle FPS | Bitrate ceiling | Progressive starting target | Maximum video dimensions |
| --- | ---: | ---: | ---: | ---: | --- |
| Quality | 60 | 10 | 8 Mbps | 2 Mbps | 2560×1440 |
| Balanced | 30 | 8 | 5 Mbps | 1.25 Mbps | 1920×1200 |
| Data saver | 12 | 5 | 2 Mbps | 0.5 Mbps | 1280×720 |

The profile values are defined once in the shared video pipeline and apply to
Windows and macOS, LAN and Internet. They are ceilings/targets, not guaranteed
throughput or displayed FPS. Idle pacing, capture availability, native encoding,
congestion, viewer feedback and resource pressure can reduce the actual rate.
The integer millisecond capture scheduler uses a 17 ms minimum interval at the
60 FPS ceiling; real presentation can be lower.

The shared controller progressively explores bitrate, backs off under pressure
and adapts video output resolution. Resolution scaling preserves aspect ratio
and does not change the physical/logical desktop resolution or enlarge its text.
Profile changes and receiver feedback follow the existing shared session policy.

macOS uses ScreenCaptureKit NV12/IOSurface → VideoToolbox/FFmpeg → ordered QUIC →
VideoToolbox retained decode surfaces → Metal. Native capture, encoder output and
transport callbacks wake their existing owner/worker; they do not invoke the GUI
or session controllers on native callback threads. Bounded initial frame feeding
stops after the first encoded packet. Shared idle pacing and static refresh then ensure the final desktop update reaches the viewer.

FFmpeg's native DataRateLimits setter stays disabled, preserving the validated
Surface/Callback path. AverageBitRate changes are verified by readback; the shared
ABR/backpressure controller supplies transport limits. No fixed-rate, 30/60 selector,
BGRA/Surface selector, timer/Notify selector or bitmap/Metal comparison launcher
remains in the candidate. CPU materialization and timer pumping survive only as
required compatibility/error recovery paths.

Codec preference and the live Codec menu are described in
[macos-session-codec-selection.md](macos-session-codec-selection.md).

## Candidate acceptance

Build/test Windows from the same source commit. Exercise LAN and Internet,
both directions, all video profiles, codec changes, idle final updates,
fullscreen/restore, mouse/keyboard, five immediate reconnects and graceful exit.
Confirm rate growth/backoff, readable text and stable low-latency dragging on
ARM64 and physical Intel. Passing earlier experimental tests does not certify
the reinstated adaptive policy. Keep `macos-apple-silicon` as the reference until
the user explicitly validates and promotes this candidate.

Metal presentation counters use actual drawable presentation, not command submission
or GPU completion. Apple documents a zero `presentedTime` for a drawable not presented
or a dropped frame: [MTLDrawable.presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime).
A retained static image has bounded, paced retries across layer attachment/reset.
