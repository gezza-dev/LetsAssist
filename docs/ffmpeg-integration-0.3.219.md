# Experimental FFmpeg integration: 0.3.219

This release converts captured BGRA textures to NV12 with the existing Windows
D3D11 video processor before CPU readback. Packed NV12 uses 1.5 bytes per pixel
instead of BGRA's 4: 62.5% fewer image bytes are copied into CPU memory.
This is not zero-copy: staging Map waits for the GPU, Pascal copies the NV12
planes into memory, the bridge copies them into an AVFrame, and QSV can upload
them internally. Driver row-pitch padding can increase the physical transfer.

The preparation object caches the converter and staging texture by capture
device, context, dimensions and frame rate. It requires a multithread-protected
capture device and serializes the video-context setup/blit. Pending capture
copies are explicitly flushed before the blit: synthetic CopyResource tests on
the development Intel driver otherwise exposed partial first-frame images.
Flush submits work; staging Map supplies the completion wait. No sleeps or
extra video frames are introduced. COM/MF and GPU objects are released on the
encoder worker thread, including drain/reset/reconnect.

GPU preparation failures are logged once and disable this optimization until
reconfiguration, while retaining the previous CPU BGRA conversion. The optional
FFmpeg backend and existing outer Media Foundation fallback are unchanged.
Normal startup still selects the standard encoder. BitrateLimit remains OFF,
with the same low-latency H.264/QSV configuration, dynamic rates and keyframes.
The decoder remains Media Foundation. See the 0.3.218 architecture document
for the pinned native build contract and licensing constraints.

The C bridge ABI is now v2 and adds packed NV12 input and cumulative timings.
No platform or libavcodec structures cross the ABI. Use the matching DLL and
application from the package. The NV12 entry point validates geometry-derived
storage, stride, timestamps and encoder state before accessing either plane.

Logs distinguish CPU and GPU input, fallback count and logical readback bytes.
They report open time and average GPU setup, submission and readback time,
CPU materialization, bridge preparation, avcodec send and receive time, in
microseconds. These are wall-clock stages, not isolated hardware encoding time.
Reports are cumulative, on first input, at most every five seconds of input,
and at reset; no idle timer generates frames or diagnostic traffic.

Tests cover 90 frames per CPU 1080p/4K and GPU 1080p/4K/1918x1078 case,
GPU capture copies, padded rows, red/blue and black/white decoded samples,
exact timestamps, rate decreases/increases, immediate IDR, fresh decoder
recovery, reset, invalid stride, forced GPU failure, missing-library fallback,
and three GPU worker lifecycles with idle duplicate checks.
Synthetic timings are not proof of GEEKOM session performance. The 24 FPS
profile is a ceiling; the 0.3.218 observations do not establish a regression.

Build: scripts/build-ffmpeg-integration.ps1.
Package: scripts/package-ffmpeg-integration.ps1, isolated under
artifacts/ffmpeg-integration-219; approved 0.3.217 and prior 0.3.218 artifacts
are preserved. The archive includes corresponding sources and licenses.

Physical check: run Start-LetsAssist-FFmpeg.cmd on the assisted Intel computer
and Start-LetsAssist-Standard.cmd on the assistant. Repeat the usual short LAN
drag, pause/resume and reconnect checks; inspect merged logs for GPU NV12 usage,
preparation/codec timing, capture-to-output latency, stale replacements and idle
consumption. Mobile testing can wait until this comparison is reviewed.
