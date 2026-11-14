# Experimental FFmpeg H.264 reception: 0.3.222

The FFmpeg launcher now enables both the existing QSV encoder and a new
libavcodec H.264 decoder. The Standard launcher clears both overrides. The
default application remains on its existing backend until physical validation.
Use the FFmpeg launcher on **both** computers to test the complete new path.

Windows hardware decoding uses FFmpeg's H.264 D3D11VA acceleration, not an MFT
or the QSV encoder API. Software decoding uses FFmpeg's H.264 decoder. A final
Media Foundation compatibility decoder remains available if the native DLL or
its dependencies cannot load, or native decoding fails. Codec negotiation and
wire format remain H.264; HEVC and other platforms are not implemented here.

The v6 libraries had software decoders only. The isolated 222 library build
uses the same pinned FFmpeg/x264 sources and bitrate-limit-v6 patch, adding
`--enable-hwaccel=h264_d3d11va,h264_d3d11va2`. Earlier DLLs, ZIPs and the production runtime
are preserved. Source archives, patch and build recipes accompany the package.
The DLL still depends on system libvpl for QSV: missing dependencies select the
compatibility path. This is not yet a universal cross-platform distribution.

The decoder has an independent C ABI v1; encoder ABI v3 is unchanged. Only
opaque handles and scalar values cross into Pascal. Inputs are copied into
padded AVPackets; send/receive, EAGAIN retry, drain and output counts are bounded.
Packet timestamps are preserved, with no frame-thread decoding delay. Invalid
packets, corrupt output and unexpected dimensions are rejected. Configure/reset
starts a new reference chain. Native exceptions never cross the C boundary.

Hardware output retains AVFrames and their texture-pool/device references.
Pascal surfaces retain the native module until the last picture is released,
even after decoder reset/destruction. They implement the existing D3D11 surface
interface for accelerated presentation. Device multithread protection covers
the decoder, presenter and optional readback consumers. No decoded-pixel CPU
copy is required by the native GPU output path, but the existing GUI mirror or
GDI compatibility consumer can request one. Logs explicitly count those
readbacks; do not describe the entire receiver as always having zero readback.

Software and optional readback conversion support 8-bit NV12/YUV420 with full
or limited range and BT.601/BT.709 matrices. The current sender/presenter use the
existing desktop color conventions. Other color formats remain out of scope.

Fallback is hardware FFmpeg -> software FFmpeg -> MFT. A missing library skips
the unavailable software stage. A failed delta frame cannot initialize a new
decoder: a dedicated recoverable exception tells the async worker to discard
the queued reference chain and request an IDR, without setting a permanent
worker error. An initial IDR can be retried immediately if no output was already
delivered. Sink failures are not caught as native decoder failures.

Tests cover real QSV encode -> GPU/software decode at 1080p, 4K and padded
1918x1078, timestamps, colors/range/crop, IDR recovery, rate changes, retained
surfaces after decoder destruction, and real MFT-encoded input. Missing-library
compatibility, malformed-packet fallback and async keyframe recovery are tested.
Existing encoder, async decoder and protocol regression tests remain required.
Automated readback tests deliberately materialize surfaces for pixel assertions;
they are not a benchmark of direct presentation. Physical window/fullscreen,
idle/resume and reconnect validation remains necessary on both peers.

Relevant FFmpeg API references:
- https://www.ffmpeg.org/doxygen/8.0/group__lavc__encdec.html
- https://github.com/FFmpeg/FFmpeg/blob/master/doc/examples/hw_decode.c
