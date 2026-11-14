# Experimental FFmpeg integration: 0.3.220

The 0.3.219 LAN measurements showed 26-28 ms per frame in NV12 staging readback,
including waiting for earlier GPU work. This release avoids that CPU readback
and the subsequent upload of CPU NV12 into QSV.

The Windows preparation object exposes a retained GPU NV12 surface. The native
bridge derives a QSV device from the capture D3D11 device rather than creating
an independent graphics device. It allocates a D3D11 NV12 pool aligned to 16
pixels, copies each converted texture into an owned pool surface on the GPU,
then maps that surface directly to QSV with AV_HWFRAME_MAP_DIRECT. No staging
Map, CPU pixel copy or av_hwframe_transfer_data is used in this path.
This is GPU-resident input, not a promise of zero copies: GPU conversion,
GPU-to-GPU copying, driver synchronization and compressed packet copies remain.

The exact shipped FFmpeg v6 source supports dynamic D3D11-to-QSV frame mapping.
The public device derivation and direct mapping contracts are documented in
[FFmpeg hardware contexts](https://ffmpeg.org/doxygen/trunk/hwcontext_8h.html).
The native library and bitrate readback patch are unchanged from the validated
codec diagnostic; only the small project bridge and Pascal adapter change.

ABI v3 adds Windows-specific borrowed ID3D11Device/ID3D11Texture2D opaque
pointers. No AV structures cross the boundary. The preparation surface retains
its device and texture during submission. The bridge retains the device and
copies input into an AVFrame-owned GPU pool resource; mapping retains that
resource while the encoder needs it. Submission validates texture format,
dimensions, array/mip/sample counts, device identity and timestamp order.
The native encoder rejects CPU input entry points when configured for GPU
surfaces. Initialization, mapping errors and native exceptions become failures
handled by the existing fallback wrapper.

The experimental application fallback chain is direct GPU FFmpeg -> the
0.3.219 FFmpeg memory-input path (GPU NV12 readback, or CPU BGRA preparation)
-> existing Media Foundation hardware/software encoders. Each accepted bitrate
change propagates through the wrappers, so fallback retains the current network
budget. A replacement encoder starts with an IDR. Once fallback occurs, it
stays active until reconfiguration. Standard startup remains unchanged.

Logs distinguish `direct GPU True` from `False`, including readback byte/time
counters. Successful direct input should report zero readback. Native bridge
preparation now includes GPU pool allocation/copy submission and mapping;
avcodec send can include GPU synchronization formerly charged to readback.
Compare total latency and CPU/FPS, not just the removal of one timing column.
The adapter logs direct-path exceptions before fallback. No new timer, idle
frame submission, bitrate policy or FPS ceiling is introduced.

Tests cover 90 frames each at 1920x1080, 3840x2160 and 1918x1078 in direct GPU
mode, with per-frame changing markers, cropped dimensions, border colors,
red/blue and black/white samples, timestamps, dynamic 2->1->4 Mbps, immediate
requested IDR and fresh decoder recovery. They also retain CPU and NV12
readback coverage, invalid input and missing optional-library checks. A
mid-session device replacement verifies 12-frame continuity, an IDR on fallback
and preservation of the previously accepted 1 Mbps budget. Three direct GPU
worker lifecycles exercise drain/reset/reconnect and idle duplicate checks.

Build/check: scripts/build-ffmpeg-integration.ps1; -DirectOnly selects the direct
GPU, device replacement and worker cases. Package the isolated app with
scripts/package-ffmpeg-integration.ps1 under artifacts/ffmpeg-integration-220.
The archive includes matching sources and licenses. Preserve earlier releases.

Physical validation remains necessary on GEEKOM: use the FFmpeg launcher there
and the Standard launcher on the assistant. Repeat the usual short LAN drag,
pause/resume and reconnect test, then compare the merged logs with 0.3.219.
An FPS improvement is not assumed, and 24 FPS remains a profile ceiling.
