# LetsAssist 0.6.3

FFmpeg is upgraded to the official stable 9.0.2 release on both native build
paths. The source archive is pinned by SHA256; its published PGP signature
was verified during integration. macOS packages contain libavcodec 63.1.102,
libavutil 61.1.102 and libswscale 10.1.102. Windows recipes build avcodec-63.dll
and avutil-61.dll from the same release rather than the old diagnostic archive.

Preserved: native GPU Surface capture, Callback/Notify output, Metal viewer,
adaptive FPS/bitrate, startup quality, codec choice and encoder fallback
H.265 hardware -> H.264 hardware -> H.264 x264 software. Software H.264 and
H.265 decoding uses native FFmpeg; no x265 dependency is added. Native bridge
ABI, shared session protocol and Lazarus form resources are unchanged.

The macOS VT adaptation is pinned to the exact upstream source. FFmpeg 9
already selects low-latency HEVC on ARM; the existing acceptance statistics
and optional retry are retained. Queue ownership, null/drop completion,
rate readback, submission timestamps and notification remain instrumented.
Windows QSV/x264 and AMF/NVENC rate patches are retained.

## Validation

Run scripts/test-macos-video-fallback.sh for both architectures and
scripts/test-macos-universal-native.sh for synthetic Surface/Callback/Metal,
color, static quality, dynamic rate and reconnect checks. HEVC CPU decode on
Intel can use the ARM-generated fixture via LETSASSIST_HEVC_TEST_FIXTURE.
Rosetta is a CPU compatibility check, not a physical Intel GPU test.

Windows: scripts/build-ffmpeg-integration.ps1 rebuilds the pinned dependencies,
bridge and integration tests; scripts/package-ffmpeg-integration.ps1 packages
matching sources and DLLs. Windows compilation and physical Mac/Windows peer
regression must still be performed before declaring this upgrade validated.
macOS remains Universal ARM64+x86_64, with deployment target 12.3.
