# Static desktop diagnostics at 0.3.184

Measured on 5 September 2026 against application source commit
`1c7682c8130bd67e2ef6dfdb6bfaeae4a93096b7`, with Free Pascal 3.2.2,
Windows x64. No production source or runtime binary was changed.

These probes investigate general pipeline behavior. They neither reproduce
nor explain the hardware-encoder stalls previously observed on Bootcamp.

## Reproduce

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-video-static.ps1
```

The script rebuilds every selected test into a separate directory under
`artifacts/video-static-diagnostics/`. It does not replace anything in
`artifacts/bin`, launch the GUI, capture the real desktop, or open a network
session. Each run retains build logs, test logs and `results.json`.

The new executable asserts the desired behavior, not the behavior known to
exist. Four assertions fail at this baseline, and both the executable and
runner return exit code 1. This is deliberately separate from `test.ps1`;
it must not be described as a passing acceptance run. An exception in the
new test harness returns exit code 2 instead.

## Results

All four existing suites passed after rebuilding:

- `VideoEncodingTests`
- `AsyncVideoDecoderTests`
- `LatestVideoFrameTests`
- `VideoProtocolTests`

`VideoStaticDesktopTests`: **6 passed, 4 failed**.

| Probe | Observed result | Assertion |
|---|---|---|
| Two identical captures | One input reached the encoder | Pass |
| Final changed image after backpressure clears | Pixel marker stayed at 1 instead of 2 after 20 repeated captures | Fail |
| Explicit refresh after that drop | Pixel marker 2 reached the encoder | Pass |
| Higher target scheduled while pixels stay unchanged | Encoder target stayed at 2 Mbit/s, with one input, despite an 8 Mbit/s request | Fail |
| Explicit refresh after the target request | Encoder received a second input at 8 Mbit/s | Pass |
| Key-frame request with no new capture available | Key-frame input count stayed at 1 after eight additional capture polls | Fail |
| A desktop change after that request | Count became 2 and the new pixel marker arrived | Pass |
| Healthy static desktop, six seconds without decoded progress | Recovery was requested | Fail |
| No first frame, six seconds without decoded progress | Recovery was requested | Pass |
| Bitrate controller explicitly allowed to recover | Target rose from 6 to 6.8 Mbit/s after six healthy samples | Pass |

The synthetic encoder records input delivery, target changes and key-frame
arming. It does not emit H.264: these counts prove scheduling behavior,
not successful compression, transmission, decoding or improved image quality.

## What the failures establish

### The last changed capture can disappear before encoding

The production order is change filter, backpressure gate, adaptive encoding
pipeline. `TDesktopChangeVideoFrameSink.ConsumeFrame` remembers a changed
capture before forwarding it. `TBackpressureVideoFrameSink.ConsumeFrame` can
then discard it without telling the filter.

The test sends image A, drops image B while pending bytes exceed the gate,
then clears pending bytes and repeatedly offers B. The filter treats B as
already seen and the encoder retains A. Explicitly requesting a refresh
allows B through, isolating the failed handoff between filtering and admission.

This directly exercises the repeated-capture behavior used with CPU/GDI
frames. The fixture does not emulate actual GPU surfaces.

### A requested improvement cannot pass an unchanged-image filter on its own

`RequestTargetBitrate` schedules a change; `TAdaptiveVideoEncodingPipeline`
applies it inside `ConsumeFrame`. No such call arrives when the upstream
filter suppresses every repeated image. An explicit refresh makes the same
request succeed, so the recorder's dynamic bitrate support is not the limit.

This test intentionally starts after the decision to increase the target. It
does not run the GUI's recovery decision. Source inspection identifies a
second limitation in `MainForm.TimerUiTimer`: recovery requires a positive
capture rate and encoded output at least 85 percent of capture input. With
no DXGI updates the capture rate can be zero; with repeated GDI captures,
encoded output can be zero while the filter correctly removes duplicates.
Both cases can prevent the GUI from allowing recovery. This GUI condition
has been inspected but has not been executed in the new harness.

### Arming a key frame does not cause a capture

The actual `TCaptureWorker` runs with a synthetic backend that produces one
image and then returns `False` until another desktop change is supplied.
The test calls the two operations used by the GUI on a key-frame request:
`RequestKeyFrame` on the adaptive pipeline and `RequestRefreshFrame` on the
change filter. Eight more capture polls produce no new encoder input. Once
the backend supplies a changed image, the pending key frame is applied.

That establishes the behavior when a backend supplies no new image. Actual
Desktop Duplication timing and driver behavior are outside this test. Source
inspection confirms that its capture method returns `False` on a timeout or
a pointer-only update. The startup recovery cache in
`TLatestFrameVideoEncoder` is released after the first output packet and is
not a persistent latest-image source for this request path.

### The watchdog cannot distinguish healthy silence from stalled video

`TVideoRecoveryController.Observe` receives a clock and a decoded-frame count.
It has no information about whether the sender had anything new to send.
One decoded image followed by six seconds of an unchanged count therefore
requests recovery even when the simulated desktop is healthy and static.

The passing no-first-frame control demonstrates why simply disabling the
watchdog is not a sufficient correction. Its input needs enough information
to distinguish intentional silence from missing progress.

## Why existing tests remained green

Existing filtering and backpressure tests exercise the individual components.
They do not test the final changed image passing through both together.
Existing refresh tests supply another capture after requesting a refresh,
which does not cover a change-driven backend returning no image. Existing
recovery tests validate the timeout rule without a separate sender-idle state.
The new cases complement those tests rather than contradicting their results.

## Recommended implementation sequence

Update: [0.3.185 implements item 1](video-static-delivery-0.3.185.md) and
[0.3.187 implements item 2](static-video-watchdog-0.3.187.md).
The results above remain the original 0.3.184 observations.
[0.3.192 adds bounded recovery of a reduced bitrate during healthy idle](static-quality-recovery-0.3.192.md),
with up to three static image updates and real encode/decode quality measurements.
Normal acceptance now runs all static behavioral cases. Recovery uses an explicit
quality refresh request; requesting a target on the pipeline alone still does not
instruct the upstream duplicate filter to retransmit an image.

1. Preserve the latest image still requiring delivery across backpressure and
   allow a pending refresh to use it without waiting for a desktop change.
   Bound retained CPU/GPU storage and make ownership and teardown explicit.
2. Distinguish sender inactivity from lost video progress before changing the
   watchdog. Keep first-frame and broken-decode-chain recovery available.
3. Add an explicit, bounded refinement after motion ends, applying a better
   target only when capacity permits. Make the idle recovery decision agree
   with duplicate suppression. A higher target alone is not proof of better
   pixels; real encode/decode and visual validation are necessary.
4. Afterwards assess dirty/move rectangles and encoder tuning independently.
   Do not change congestion or resolution thresholds to compensate for the
   Bootcamp results on the strength of these probes.

Before calling a fix complete, the four desired-behavior assertions should
pass along with the existing suites. Additional coverage should exercise
refresh under sustained backpressure, bounded retained surfaces, teardown
with a pending refresh, and the real GPU/encoder path. Physical peer tests
must then confirm recovery, final-image fidelity, latency and bandwidth.

B-frame output, text chroma fidelity, scrolling classification and actual
dirty-rectangle processing were not dynamically tested by this run.
