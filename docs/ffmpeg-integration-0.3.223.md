# Experimental FFmpeg HEVC: 0.3.223

This isolated Windows x64 build adds opt-in H.265/HEVC Main 8-bit encoding
through FFmpeg QSV and decoding through FFmpeg D3D11VA or its software HEVC
decoder. Existing H.264 and Standard launchers remain available. The validated
0.3.222 package and production runtime are preserved.

Start-LetsAssist-HEVC.cmd enables HEVC on each computer. A startup initialization
probe opens a 640x360 QSV encoder and hardware/software decoders independently.
The assisted role advertises HEVC only with an available encoder; the assistant
role only with an available decoder. Both peers must advertise HEVC to select
it. Otherwise the existing H.264 path is negotiated, including with 0.3.222.
The probe is an initialization check, not proof of every resolution or driver.

The existing reserved HEVC capability and codec wire value 1 are now active.
H.264 remains value 0; wire version and packet layouts are unchanged. Receive
pipelines reject a codec different from the session agreement. Framing and
stream validation reject codec changes within an established stream.

HEVC uses the existing adaptive rate, resolution, static-desktop suppression,
cursor and quality-restoration logic. Native encoding has no B-frames, GPB is
disabled, and requested keyframes force IDRs. Target bitrate is checked against
the QSV driver readback, including after changes. The H.264 BitrateLimit control
does not apply to HEVC. Some HEVC rate increases produce an additional IDR;
this is permitted, while requested recovery IDRs must still be immediate.

Direct GPU encoding can fall back to the memory-input HEVC encoder. Hardware
decoding can fall back to software HEVC and request a fresh reference chain.
Neither path passes HEVC to an H.264 MFT. Automatic live HEVC-to-H.264 switching
is not implemented: if all HEVC backends fail during video, reconnect using
the H.264 launcher. Startup negotiation fallback is distinct from live recovery.
There is no software HEVC encoder fallback, HDR/Main10 support, or new
cross-platform packaging in this increment.

The native bridge keeps encoder ABI 3 and decoder ABI 1, adding codec-aware
open functions and a capability probe. Old H.264 exports remain intact.
FFmpeg libraries use the same pinned sources and bitrate-limit-v6 patch as
0.3.222, with HEVC D3D11VA acceleration also enabled. Source archives, license
texts and build recipes accompany the optional package. System libvpl remains
a dependency; no global FFmpeg installation or Microsoft HEVC extension is
used by this path.

Automated coverage includes real HEVC QSV to GPU/software decoding at 1080p,
4K, padded 1918x1078 and CPU input at 640x360; pixel order/range/crop, timestamps,
bitrate down/up, immediate IDR recovery, retained GPU surfaces after decoder
destruction, device replacement, worker reset and idle suppression. Protocol
tests cover role-specific negotiation, H.264 compatibility and codec rejection.
H.264 regression coverage remains required. These synthetic tests are not a
network benchmark or a replacement for the two-machine physical test.

Physical validation: use the HEVC launcher on both peers, first on LAN and
then mobile. Drag a window immediately, continue, pause at least 90 seconds,
resume, switch windowed/fullscreen and reconnect. Finally launch one peer with
the H.264 launcher to check negotiated compatibility. Review merged logs for
the chosen codec, native rate acceptance, GPU/software modes and recovery.
