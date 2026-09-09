LetsAssist 0.3.221 - Experimental FFmpeg H.264/QSV integration

Extract the complete archive into a new folder. Close any running LetsAssist
instance before starting this copy. Keep the verified 0.3.217 copy available.

On the assisted Intel computer, run Start-LetsAssist-FFmpeg.cmd.
On the assistant, run Start-LetsAssist-Standard.cmd from this same package.
The standard launcher uses the existing video backend. The FFmpeg launcher
selects the experimental encoder only for that process, with no saved setting.

This is the actual application, not another standalone codec diagnostic.
Connect normally. For this release, repeat the mobile test: initial dragging,
a pause of at least 90 seconds, resumption, disconnect and reconnect.
Logs should retain direct GPU input through the complete session.

Logs identify FFmpeg QSV selection and report requested/accepted bitrate and
BitrateLimit=32 (OFF). They also identify automatic fallback. A working picture
alone does not prove FFmpeg was used; send the usual merged session logs.

Scope: H.264 QSV encoding through libavcodec and a versioned C bridge.
The decoder remains the validated Media Foundation decoder. The existing
hardware/software encoding path remains available if the optional FFmpeg
bridge, Intel driver or encoder cannot initialize or later fails.
Captured D3D11 frames are converted to NV12 and supplied to QSV on the GPU.
Logs should show "direct GPU True" and zero readback bytes/time. A GPU-to-GPU
copy remains; there is no CPU readback/upload of uncompressed pixels in this
path. The 0.3.219 memory-input path remains the first compatibility fallback.
Logs report fallback failures, input counts and preparation/codec timings.
Repeated or backwards capture timestamps are mapped to increasing codec PTS;
logs count adjustments and retain the original/submitted values. Native input
validation remains strict and now reports the precise reason for rejection.
HEVC and FFmpeg software fallback remain later steps. This version is Windows
x64; its C interface exposes opaque Windows device/texture pointers and no
FFmpeg structures to Pascal. Use the matching bridge DLL from this package.

FFmpeg is in the ffmpeg subfolder and is not installed system-wide.
The experimental FFmpeg DLL includes GPL x264 and requires system libvpl.dll.
Matching source archives, patch and licenses are included in sources.
No handoff files, private test registry, credentials or session logs are included.
