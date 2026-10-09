# macOS hardware codec recovery

## Encoder and catalog

Hardware remains preferred. The Darwin FFmpeg adapter reuses the shared
IVideoEncoderRecoveryState and adaptive pipeline: H.264/HEVC native open, submit,
output or initial no-progress failure closes the failed backend without draining
stale packets. The next capture orders a new configuration, SPS/PPS and IDR from
libx264/libx265. Software stays selected across reconfiguration of that instance; a new
session or explicit selection may try hardware again. Sink/transport errors and
subsequent software failures remain fatal. There are no endless retries.

The CPU encoders are H.264 libx264 and H.265 libx265, ultrafast + zerolatency,
without B frames or lookahead, with repeated Annex-B headers and forced IDR.
x265 uses one frame thread (no queued-frame latency) and a four-worker WPP pool.
Its pinned build recognizes AppleClang and enables SIMD/assembly: SSE/AVX with
runtime feature detection on Intel, baseline NEON on ARM64; SVE/SVE2, DotProd
and I8MM are not required. The previous software candidate disabled assembly.
The retained SCK surface is materialized using CPU Core Image only for software
encoding; the successful hardware Surface path remains unchanged. This is a
conversion of an existing captured surface, **not a BGRA capture retry**.
BT.601 limited range / sRGB are preserved. Rate changes reopen through the
shared pipeline. Software HEVC is again compiled and offered for same-codec
fallback; no cross-codec protocol transition is needed.

The shared menu orders hardware profiles before software, preserving all wire
profile numbers. Its HEVC hardware caption is H.265 hardware. The Session monitor
has independent Encoder and Decoder rows, with lowercase hw/sw suffixes.
Encoder describes the assisted peer; Decoder describes the assistant's local
decoder, independently of whether presentation uses Metal or a CPU bitmap.
The shared codec controller accepts an optional sender-only backend status with
monotonic revisions, without changing the selected codec or committing a pending
request. macOS reports its actual owner-thread-published encoder name, including
automatic H.264/HEVC fallback; old peers ignore the additional status command.
The menu checkmark also follows the actual backend; explicit hardware retry
reopens instead of acknowledging the formerly requested, failed backend.
Without a status report the confirmed negotiated profile is displayed. Legacy
peers without profile negotiation cannot reliably supply that suffix.

## Decoder

FFmpeg's H.264 and HEVC CPU decoders remain included. Native hardware open,
packet submission or retrieval failure reopens the same codec in software. A
keyframe is retried once only if no frame was delivered; otherwise the existing
EVideoDecoderRecoveryNeeded / async backlog discard and IDR recovery applies.
There is no unbounded GOP cache or repeated software retry. Surface ownership
and received color metadata remain intact. The decoder publishes typed backend
state from its owner thread; the GUI reads a locked async statistics snapshot.
The actual CPU fallback appears as sw, even when the encoder remains hw.
When the public physical-acceleration property is unavailable, a VideoToolbox
output is reported as hw (the active backend); physical verification remains
explicitly unknown in the log. No decoder preference or renderer name is used
to infer a software fallback.

## Dependencies and verification

scripts/build-macos-software-codecs.sh builds private static x264 at pin
0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee (the Windows source pin) and x265 4.1
at 1d117bed4747758b51bd2c124d738527e30392cb. Its CMake adaptations recognize
AppleClang and update removed OLD policies; they do not alter codec algorithms.
FFmpeg 7.1.1 and its VT adaptations stay pinned, enabled with --enable-gpl
--enable-libx264 --enable-libx265. No Homebrew runtime is required. Bundle audit
checks deployment 12.3, ARM64/x86_64, dependency closure and code signatures.
x264/x265/FFmpeg notices and pinned sources accompany the candidate.

scripts/test-macos-video-fallback.sh injects native open/submit/output/initial
no-progress errors in a separate runtime. It verifies both same-codec encoder
fallbacks, configuration/headers/IDR order, resize, async recovery, notification/
completion, fatal sink/software errors and both CPU decoder recoveries. Fault
symbols never appear in production. Hardware tests skipped under Rosetta are
reported explicitly; Rosetta is not a physical Intel GPU/OCLP validation.
Windows compilation/regression remains pending for shared changes.

scripts/test-macos-software-codec-rate.sh measures the production software
encoder with a synthetic moving desktop at 1280x720/2560x1440 and targets of
2/6 Mbps. It records startup, average/max encoding time, codec capacity, total
capacity (including synthetic image preparation), throughput and the stream's
bitrate normalized to 30 FPS. It verifies immediate output/IDR with no queued
frames. These are CPU capacity measurements, not end-to-end session FPS or a
quality comparison. A static/easily compressed desktop need not fill its target
bitrate. Compare physical iMac logs for encode cost, local encoder pacing,
activity, transport pressure, requested/accepted bitrate and delivered FPS.

The earlier iMac log at 15:08:48 UTC on 8 October accepted an 8 Mbps target;
its first x265 send cost about 386 ms, subsequently about 166 ms average.
It did not show a configured 2 Mbps cap. SIMD build correction and WPP can
reduce CPU work, but the exact physical-iMac improvement must still be tested.

## Separate ScreenCaptureKit limitation

An SCStream.startCapture failure happens before any encoder receives an image;
codec fallback cannot fix it. The iMac Late 2013 / GT 755M test configuration is
macOS 15.4.1, OCLP 2.5.1 **without Kepler Post-Install Root Patches**, as clarified
by the tester. Successful sender sessions with the temporarily patched system
are excluded from validation of this configuration. In the unpatched test,
Start stream failed persists; the native diagnostic now includes NSError domain,
code and underlying error when present. ScreenCaptureKit is the only capture backend. There is no BGRA capture retry,
AVFoundation fallback or obsolete CoreGraphics capture API. Codec fallback
cannot repair a failed capture or missing graphics root patches.

## Display and overlay presentation

The Mac resolution catalog uses the public standard desktop mode list as its
set of logical choices, consulting expanded modes only for matching Retina
variants. Never-show/non-graphics driver modes and choices above a known native
panel size are excluded; the actual current mode is preserved. The shared menu
groups equal logical dimensions, keeps the original default pinned, sorts
others descending and maps requests to the original validated native indices.
Driver/OCLP-provided legitimate choices can still produce a long list; there
is no arbitrary resolution whitelist or private System Settings API.

The Mac monitor's displayed/drag bounds intersect video bounds with the LCL
monitor work area, in logical coordinates, to avoid the menu bar and Dock.
