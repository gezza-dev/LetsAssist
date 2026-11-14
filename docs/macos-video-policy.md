# Production video policy — 0.6.0

| Profile | Active FPS ceiling | Idle FPS | Bitrate ceiling | Progressive starting target | Maximum video dimensions |
| --- | ---: | ---: | ---: | ---: | --- |
| Quality | 60 | 10 | 8 Mbps | 6 Mbps | 2560×1440 |
| Balanced | 30 | 8 | 5 Mbps | 5 Mbps | 1920×1200 |
| Data saver | 12 | 5 | 2 Mbps | 2 Mbps | 1280×720 |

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
The initial session target is 6 Mbps, clamped to the selected profile ceiling;
congestion floors remain 2 / 1.25 / 0.5 Mbps. Local encoder service cost controls
capture pacing separately from bitrate reduction. Measured encoder capacity
supports recovery when native frames are dropped; encoder replacement alone
is not evidence of network congestion.

macOS uses ScreenCaptureKit NV12/IOSurface → VideoToolbox/FFmpeg → ordered QUIC →
VideoToolbox retained decode surfaces → Metal. Native capture, encoder output and
transport callbacks wake their existing owner/worker; they do not invoke the GUI
or session controllers on native callback threads. Bounded initial frame feeding
stops after the first encoded packet. Shared idle pacing and static refresh then ensure the final desktop update reaches the viewer.
Sparse HEVC output is completed on the native encoder owner after an idle grace
period, without flushing or ending the stream. At session startup a bounded
three-input refinement train may follow two distinct healthy receiver reports;
completed native drops release its input guard without counting as decoded pictures.

FFmpeg's native DataRateLimits setter stays disabled, preserving the validated
Surface/Callback path. AverageBitRate changes are verified by readback; the shared
ABR/backpressure controller supplies transport limits. No fixed-rate, 30/60 selector,
BGRA/Surface selector, timer/Notify selector or bitmap/Metal comparison launcher
remains in the production application. CPU materialization and timer pumping survive only as
required compatibility/error recovery paths.

Codec preference and the live Codec menu are described in
[macos-session-codec-selection.md](macos-session-codec-selection.md).

## Validation and remaining checks

The user validated the adaptive-rate fixes through Phase 4-r1 on the physical
Apple Silicon Mac and Intel MacBook, and authorized promotion of that exact
0.6.0 build on 6 October 2026. `macos-apple-universal` is the macOS reference;
the earlier `macos-apple-silicon` source branch remains available unchanged.

Windows compilation/regression and the final Phase 5 cross-platform LAN
matrix remain pending. Use the same 0.6.0 source commit on Windows; exercise
both directions and codecs, 20 seconds of motion, 15 seconds of pause,
20 seconds of resumed motion and five immediate reconnects. Compare measured
payload, capture/encode/display pacing, initial/final static quality and queue
latency. This remaining validation is not certified by the Mac promotion.


Metal presentation counters use actual drawable presentation, not command submission
or GPU completion. Apple documents a zero `presentedTime` for a drawable not presented
or a dropped frame: [MTLDrawable.presentedTime](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime).
A retained static image has bounded, paced retries across layer attachment/reset.
