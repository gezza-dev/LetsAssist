# macOS hardware codec recovery

## Shared encoder policy and catalog

Windows and macOS use the same `BuildCodecFallbackChain` and adaptive capture
pipeline. The order is H.265 hardware -> H.264 hardware -> H.264/x264 software.
Unavailable hardware stages are skipped. H.264 software is the only software
encoder; x265 is neither built nor linked. Native capture and hardware APIs stay
platform-specific. A ScreenCaptureKit failure is not an encoder failure.

The wrapper handles configuration, submission, output and startup no-output
failures. It closes failed hardware without draining stale output into the live
stream. A replacement is held behind `IVideoEncoderRecoveryState`; the pipeline
queries `IVideoEncoderCodecState` and sends the new configuration before any
SPS/PPS + IDR from H.264. Every codec/backend change receives a fresh configuration,
including H.264 hardware -> x264. Callback notification, completion and native
drop counters are forwarded so wrapping the encoder preserves the successful
Surface/Callback path. The chosen fallback survives resolution/rate changes;
a new session or explicit menu selection can retry hardware.

Cross-codec recovery requires negotiated codec selection/extended video framing
and H.264 support. A legacy HEVC-only stream fails explicitly rather than sending
H.264 packets under an HEVC configuration. Sink/transport errors and errors in
the final software encoder remain fatal; there is no unbounded retry cycle.

The codec menu offers H.264 hardware, H.265 hardware and H.264 software according
to encoder availability. The old HEVC-software profile wire value is retained
for protocol compatibility and decoder capability, but cannot be selected as an
encoder. CPU HEVC decoding does not require an HEVC software encoder.
The Session monitor's Encoder/Decoder hw/sw rows remain independent. The shared
controller accepts ordered backend reports only along this fallback sequence;
reports cannot commit a pending manual selection or undo a fallback. Both hosts
report the actual active encoder rather than the initial negotiated choice.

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

`scripts/build-macos-software-codecs.sh` builds private static x264 at pin
0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee, matching the Windows source pin.
FFmpeg 7.1.1 and its VT adaptations stay pinned, with `--enable-gpl
--enable-libx264`, both native H.264/HEVC decoders, and the two VT hardware encoders.
No Homebrew runtime is required. Obsolete private x265 build products are removed
from the codec prefix; FFmpeg is reconfigured through its build-context hash.
x264/FFmpeg notices and corresponding sources accompany the bundle.

`CodecFallbackChainTests` exercises startup, submission and output failures,
missing hardware, codec/configuration ordering, async latest-frame ownership,
resolution changes, legacy rejection and fatal software errors. It runs on both
platforms. Existing bitrate and session/protocol tests remain in use.
`scripts/test-macos-video-fallback.sh` injects real native open/submit/output and
no-progress failures in a separate runtime, verifies H.264 headers/IDR and decode,
and verifies FFmpeg software decoding for H.264 and HEVC. Fault symbols never
appear in the production bundle. Rosetta tests are not physical Intel GPU/OCLP
validation. Windows compilation/regression remains a separate required check.

`MacHevcSoftwareDecoderTests` also decodes a synthetic HEVC IDR using the
production FFmpeg runtime with hardware disabled. The ARM64 fallback test exports
this fixture; set `LETSASSIST_HEVC_TEST_FIXTURE` to its path when running the Intel
test without a hardware HEVC encoder. CPU decoding passes on both architectures
without an x265 encoder dependency.

The software-rate benchmark now covers x264 only. Earlier x265 measurements are
historical and no longer describe a supported encoding path.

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
