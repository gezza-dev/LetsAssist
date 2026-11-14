# Software H.264 encoding with x264: 0.3.225

This increment adds FFmpeg libx264 encoding to the application. The dedicated
Start-LetsAssist-x264.cmd launcher forces software H.264 encoding so testing
does not depend on QSV failing. The assistant can use the existing FFmpeg
launcher and its GPU H.264 decoder. Using x264 on both peers is also supported;
only the assisted role encodes the desktop. H.264 negotiation is unchanged.

The normal FFmpeg H.264 fallback chain becomes QSV direct GPU -> QSV memory
input -> x264 -> existing MFT compatibility alternatives. Forced x264 has no
silent encoder fallback. HEVC retains its own existing chain: x264 cannot
encode HEVC and cannot replace it without a new codec agreement.

x264 uses the veryfast preset, zerolatency tune, four requested threads,
slice threading, no B-frames or lookahead, disabled scenecut, repeated headers
and forced IDR for requested recovery. Main desktop color handling remains
8-bit limited-range NV12. GPU capture can prepare NV12 before a readback into
the CPU encoder; BGRA CPU input is also supported. This is software encoding,
not a zero-readback video path.

VBV is 250 KB and maximum bitrate equals target from initialization onward.
Earlier diagnostics showed that ABR with a higher maximum did not provide the
same supported dynamic average-rate behavior. No HRD filler is requested;
idle suppression still avoids unnecessary frames or mandatory bitrate traffic.
The pinned FFmpeg patch supplies post-encode x264 parameter readback. The bridge
requires the applied target, maximum, B-frame and lookahead settings to match
the intended low-latency configuration. Readback does not prove that every
short payload interval equals its target bitrate.

Encoder ABI 3 remains compatible; a new open_x264 export selects the backend.
The codec DLLs and their licensed source/patch versions remain unchanged;
the application bridge is rebuilt. The current shared avcodec/avutil package
still imports system libvpl.dll, even for software encoding. It can use x264
without a QSV encoder/device, but this is not yet a distribution independent
of the VPL dispatcher. Packaging without that dependency and builds for other
platforms remain separate work. The GPL x264 license and sources are included.

Tests cover real encode/decode at 1080p, 4K and padded dimensions, colors,
timestamps, bitrate changes, immediate IDR recovery, unavailable primary encoder,
device-change fallback, worker reset and static-idle suppression. GPU and
software decoder modes are checked. CPU/frame-rate behavior on the GEEKOM
requires the physical test; hardware-codec performance must not be assumed.

Physical test: start x264 on the assisted computer and FFmpeg H.264 on the
assistant. Begin at 1080p on LAN, then test the normal desktop resolution and
mobile. Drag immediately and continuously, pause at least 90 seconds, resume,
disconnect and reconnect. Inspect x264 selection/applied rates, CPU usage,
encoder pressure, requested IDRs, resolution adaptation and complete merged
logs. Keep the validated 0.3.224 package available for rollback.
