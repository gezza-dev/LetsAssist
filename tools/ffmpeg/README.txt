LetsAssist 0.3.218 - Experimental FFmpeg H.264/QSV integration

Extract the complete archive into a new folder. Close any running LetsAssist
instance before starting this copy. Keep the verified 0.3.217 copy available.

On the assisted Intel computer, run Start-LetsAssist-FFmpeg.cmd.
On the assistant, run Start-LetsAssist-Standard.cmd from this same package.
The standard launcher uses the existing video backend. The FFmpeg launcher
selects the experimental encoder only for that process, with no saved setting.

This is the actual application, not another standalone codec diagnostic.
Connect normally. A short LAN session at 1080p, followed by 4K if it behaves
well, is sufficient for the first integration check. Check dragging, a pause
and resumption, disconnect and reconnect. Mobile testing can wait.

Logs identify FFmpeg QSV selection and report requested/accepted bitrate and
BitrateLimit=32 (OFF). They also identify automatic fallback. A working picture
alone does not prove FFmpeg was used; send the usual merged session logs.

Scope: H.264 QSV encoding through libavcodec and a versioned C bridge.
The decoder remains the validated Media Foundation decoder. The existing
hardware/software encoding path remains available if the optional FFmpeg
bridge, Intel driver or encoder cannot initialize or later fails.
BGRA-to-NV12 conversion currently uses CPU memory, including materialization
of captured GPU frames. Zero-copy, HEVC and FFmpeg software fallback are later
integration steps. This first version is Windows x64; its C interface exposes
no FFmpeg or Windows structures to Pascal.

FFmpeg is in the ffmpeg subfolder and is not installed system-wide.
The experimental FFmpeg DLL includes GPL x264 and requires system libvpl.dll.
Matching source archives, patch and licenses are included in sources.
No handoff files, private test registry, credentials or session logs are included.
