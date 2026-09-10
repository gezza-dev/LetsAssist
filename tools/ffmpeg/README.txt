LetsAssist 0.3.225 - experimental FFmpeg H.264 and H.265/HEVC

Extract this ZIP into a separate folder on each computer.
Close the application before switching launchers.

Start-LetsAssist-HEVC.cmd: enable experimental HEVC on BOTH peers.
Start-LetsAssist-FFmpeg.cmd: select the existing FFmpeg H.264 path.
Start-LetsAssist-Standard.cmd: select the standard compatibility backend.

HEVC is negotiated only when the assisted computer can initialize its encoder
and the assistant can initialize a decoder. Otherwise H.264 is selected.
Older H.264 peers remain compatible. No live HEVC-to-H.264 downgrade is made:
if all HEVC backends fail during video, reconnect using the H.264 launcher.

Test LAN first, then mobile: drag immediately after connecting, continue,
pause at least 90 seconds, resume, switch windowed/fullscreen and reconnect.
For a compatibility check, start one peer with the H.264 launcher.
Keep the validated 0.3.222 package available for comparison.

HEVC encoder: FFmpeg QSV Main 8-bit, D3D11 input, memory-input fallback.
HEVC decoder: FFmpeg D3D11VA hardware, then FFmpeg software if needed.
H.264 retains its FFmpeg GPU/software and final MFT compatibility paths.
HEVC never falls back to an H.264 MFT. HDR/Main10 are not supported here.
Hardware decoded surfaces stay on the GPU unless a consumer requests readback.
Merged logs record negotiation, bitrate acceptance, modes and fallback events.

This is an isolated Windows x64 experimental package. Matching private DLLs
are loaded from the ffmpeg folder. No system-wide installation is made.
The FFmpeg build includes GPL x264 and depends on system libvpl.dll for QSV.
Microsoft HEVC Video Extensions are not used by this FFmpeg path.
Matching source archives, patch, licenses and build recipes are included.
No handoff files, private test registry, credentials or session logs are included.

Diagnostic logs now use negotiated lossless zlib block compression. Older peers
retain the original transfer format. Packet limits and video priority remain.
Drain logs distinguish completion from timeout; merged logs remain plain text.

Start-LetsAssist-x264.cmd forces H.264 software encoding through FFmpeg libx264.
Use it on the assisted computer to test software encoding; use the normal
FFmpeg launcher on the assistant for H.264 GPU decoding. x264 uses veryfast,
zerolatency, four threads and CBR-style VBV, without filler or B-frames.
It is also the next H.264 fallback after FFmpeg QSV. It cannot encode HEVC.
The current shared FFmpeg libraries still require system libvpl.dll to load.
