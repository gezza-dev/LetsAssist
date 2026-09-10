LetsAssist 0.3.222 - experimental FFmpeg H.264 encoding and decoding

Extract this ZIP into a separate folder on each computer.
Use Start-LetsAssist-FFmpeg.cmd on BOTH peers for the complete FFmpeg path.
Use Start-LetsAssist-Standard.cmd to return to the existing standard backend.
Close the application before switching launchers. Older packages remain usable.

Test LAN first: drag a window, switch between windowed and fullscreen mode,
pause for at least 90 seconds, resume, disconnect and reconnect. Then repeat
on mobile. Review the merged session logs for decoder mode and fallback events.

Encoder: FFmpeg H.264 QSV, D3D11 GPU surface input, BitrateLimit OFF.
Decoder: FFmpeg H.264 D3D11VA hardware, then FFmpeg software if unavailable;
Media Foundation remains the final compatibility fallback. Hardware output
stays on the GPU for presentation, but the GUI mirror or GDI compatibility path
can request a readback. Logs count GPU/software frames and those readbacks.
A decoder replacement during video requests a fresh keyframe.

This is an isolated Windows x64 experimental package, not an HEVC release.
Private FFmpeg DLLs are loaded from the ffmpeg subfolder. Use the matching
bridge and libraries supplied together. No system-wide installation is made.
The FFmpeg build includes GPL x264 and depends on system libvpl.dll for QSV.
Matching source archives, patch, licenses and build recipes are included.
No handoff files, private test registry, credentials or session logs are included.
