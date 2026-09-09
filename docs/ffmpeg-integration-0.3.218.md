# Experimental FFmpeg integration: 0.3.218

The GEEKOM v6 result established that H.264 QSV can change bitrate below the
4265 kbps floor when BitrateLimit is explicitly OFF. This change connects that
encoder to the real application's existing video interfaces.

The application selects the new encoder only when LETSASSIST_VIDEO_BACKEND
equals ffmpeg-qsv. The launchers set this for their child process only.
Normal startup retains the previous Media Foundation path. FFmpeg failure
falls back through the existing hardware/software encoders. The fallback
configuration now retains successful bitrate changes so a later switch does
not restore an obsolete initial network budget.

The ABI v1 header exposes opaque handles, fixed-width scalars, caller-owned
error buffers and borrowed packet bytes. No AV structures, STL types, Windows
interfaces or callbacks cross the C/Pascal boundary. Native C++ exceptions
become error results. Handles belong to one encoder worker thread.
Pascal copies each packet before the next receive; the native side owns its
AVFrame, packet, device and context. Reset/close release them on the owner thread.
Configuration is lazy: absent optional DLLs are detected inside EncodeFrame,
where the existing fallback machinery can handle them.

Native settings: h264_qsv, low_power1, veryfast, async_depth1, zero B frames,
bitrate_limit0, 250 KB BRC/125 KB initial occupancy and independent 8 MiB packet
allocation. Keyframe requests set both I picture type and AV_FRAME_FLAG_KEY.
Time base is milliseconds to preserve the capture timestamps through VFR/idle
periods. Bitrate changes update libavcodec without replacing the context.
There is no periodic submission of unchanged frames.

This experimental bridge requires the exact v6 FFmpeg patch. Accepted rate and
BitrateLimit are read from its independent GetVideoParam trace through a
thread-local log collector. This is an internal pinned-build contract, not a
public FFmpeg API; opening fails safely if OFF is not confirmed. App logs emit
requested/accepted rates only when they change. A future upstream/minimal
production patch should expose structured readback rather than relying on
these internal trace records.

BGRA input uses a CPU conversion matching the existing limited-range BT.601
compatibility path, with caller/plane stride handling and 2x2 chroma averaging.
GPU captures are materialized. This is a correctness-first integration and does
not yet preserve the accelerated capture/conversion path's CPU performance.
Receiving still uses the existing decoder/presenter. HEVC, zero-copy and a
hardware-independent FFmpeg software fallback remain separate follow-up steps.
Only the Windows QSV device selection is implemented; the ABI supports later
platform implementations without changing Pascal's access to FFmpeg internals.

Build/check bridge: scripts/build-ffmpeg-integration.ps1.
Package isolated app: scripts/package-ffmpeg-integration.ps1.
No approved artifacts/bin runtime is overwritten by these scripts.
The package includes the optional GPL FFmpeg/x264 build, its matching sources,
the cumulative native patch, project source and third-party notices.
Do not distribute the experimental DLL alone without its corresponding sources.

Tests: 1080p/4K BGRA with padded stride and red/blue regions, exact input/packet
timestamps, Media Foundation decoding and color channel checks, bitrate down/up,
immediate IDR and fresh decoder recovery, reset/reopen, invalid stride,
missing-library fallback, and repeated latest-frame worker lifecycle with idle
output checks. FallbackBitrateTests covers accepted/rejected rate changes followed
by a primary failure. Existing video/protocol regression tests also run locally.
Physical desktop/LAN/mobile validation is pending; synthetic tests do not establish
end-to-end latency, visual quality or 4K capture CPU cost.
