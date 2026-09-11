# AMD AMF and NVIDIA NVENC encoding — 0.3.229

The Windows libavcodec build includes h264_amf, hevc_amf, h264_nvenc and
hevc_nvenc alongside QSV and x264. Codec discovery alone is not a hardware test:
the HEVC capability probe actually opens an encoder before advertising support.
The validated reference remains 0.3.228 until physical tests approve this release.

GPU input selects the backend matching the capture D3D11 adapter vendor:
Intel QSV, AMD AMF or NVIDIA NVENC. It retains/copies NV12 surfaces in a private
D3D11 frame pool; QSV uses its existing direct mapping, AMF/NVENC consume D3D11
frames. A different adapter or a failed direct path falls back to memory input.
Memory input tries QSV, AMF then NVENC, opening each candidate rather than relying
on its wrapper being compiled. Hybrid systems may therefore use another GPU in
memory mode. Both hardware attempts remain inside the negotiated codec.
H.264 retains x264 and then the existing MFT compatibility fallbacks. HEVC has
no software encoder or mid-stream H.264 fallback.

Optional diagnostic overrides LETSASSIST_VIDEO_ENCODER=ffmpeg-amf or
ffmpeg-nvenc select a backend for both HEVC probing and live hardware opens.
ffmpeg-qsv now explicitly restricts the new automatic bridge entry point to QSV.
Normal launching needs no override. Drivers are supplied by the machine, not
bundled as vendor runtime DLLs; the portable payload still has nine files.

AMF uses ultralowlatency, speed, CBR, forced IDR, no preanalysis or frame skipping,
and explicitly disables H.264 B-frames/preencode. NVENC uses p1, ull, CBR,
zerolatency, zero lookahead/output delay and forced IDR. Both use the existing
250 KB VBV and zero AVCodecContext B-frames. Intel settings are unchanged.

The pinned FFmpeg AMF wrapper needs dynamic bitrate handling: the small source
transformation in patch-ffmpeg-multivendor.ps1 applies TARGET_BITRATE before the
next submitted frame and checks GetProperty. A failure propagates through the
existing encoder fallback rather than logging unconfirmed success. NVENC uses
FFmpeg's reconfiguration and records the target after successful API return;
this is API-confirmed configuration, not a measurement of output throughput.
Unsupported/failed NVENC changes are detected and returned as encoder failure.
AMF's accepted bitrate is zero until first driver confirmation. Both requested
and accepted values, plus the actual encoder name, are logged.

Header inputs: AMD AMF v1.4.36, commit
16f7d73e0b45c473e903e46981ed0b91efc4c091; nv-codec-headers n12.0.16.1, commit
451da99614412a7f9526ef301a5ee0c7a6f9ad76. The latter avoids imposing newer SDK
driver requirements unnecessarily. Both still require compatible GPU drivers.
Header sources/licenses and all build transformations are included in the full
ZIP. Existing FFmpeg/x264 and private VPL source archives remain supplied.

Local verification covers the compiled wrappers, Intel auto selection, rejection
of mismatched direct GPU input, explicit overrides, and Intel/x264/decoder
regressions. AMD/NVIDIA encode performance, driver bitrate support, IDR recovery
and direct GPU input need physical tests on those vendors. No claim of hardware
validation on AMD/NVIDIA can be made from an Intel-only test machine.
