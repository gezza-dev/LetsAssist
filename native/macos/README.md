# macOS video decoder

`letsassist_video.c` is a C ABI boundary around the pinned FFmpeg build. Pascal
never depends on FFmpeg structure layouts. Codec 0 is H.264, codec 1 is HEVC.
The ABI version is 1. `open` and `send`/`drain` return 0 on success, 1 for
send-side backpressure, and -1 for errors. `receive` returns 1 for a frame, 0
for EAGAIN/EOF, and -1 for errors. Error text belongs to the decoder. Received
BGRA memory also belongs to the decoder and expires on the next receive/close;
Pascal copies it before delivering a frame. The decoder has one owning thread.

The backend prefers VideoToolbox when FFmpeg offers it. If hardware initialization
or format selection is unavailable, FFmpeg software decoding is used. It does
not promise recovery from every runtime hardware error; those errors end the
video session visibly. Hardware surfaces are read back and converted with
libswscale into BGRA. Presentation uses LCL TImage on Cocoa; this is not a
zero-copy Metal renderer and HDR color management has not been implemented.

Dimensions are limited to 8192 per side and 33,554,432 pixels. Packets are limited
to 32 MiB. The session protocol and the async decoder apply their own tighter
bounds where applicable. Configuration changes drain delayed frames before
resetting the native decoder. The decoder uses one thread and low-delay mode
to deliver the final frame even when the remote desktop becomes idle. The C
bridge also preserves the caller's floating-point environment across FFmpeg
and VideoToolbox calls.

Build with `scripts/build-macos-video.sh` after preparing FFmpeg at revision
`7ba069f4f11d126f52a740156dbab6476a8a865a` under
`artifacts/macos-arm64/ffmpeg-source`. The existing configured build must include
H.264/HEVC decoders, VideoToolbox hwaccels and libswscale. The script packages
libavcodec.62, libavutil.60 and libswscale.9, replaces sibling dependency paths
with `@loader_path`, and applies local ad hoc signatures. Nothing is installed
in `/usr/local/lib`.

Run `scripts/test-macos-video.sh`. It generates synthetic moving color patterns
using the built FFmpeg VideoToolbox encoders, validates software and hardware
BGRA output against FFmpeg CLI reference pixels, and sends real encoded packets
through authenticated QUIC sessions into the Pascal async decoder. Both codecs,
configuration changes from 640x360 to 320x180, orientation/colors, frame counts,
FIN and teardown are checked. These are local tests, not Windows interoperability
or real screen-capture tests. Runtime libraries must not be rebuilt while tests
have them loaded.

## HTTP/WebSocket bridge (development, ABI 1)

`letsassist_http.m` uses Foundation NSURLSession with a serial delegate queue and
ARC. `MacHttpTransport.pas` implements the existing `IHttpClient`,
`IRendezvousTransport` and `IRendezvousSocket` contracts. Calls block on the
calling worker; `Cancel` may run on another thread. No GUI/run-loop callbacks
are required. Socket objects retain their owning transport, and cancellation
covers active HTTP calls, handshakes and pending WebSocket reads.

Build/test: `scripts/test-macos-http.sh`; append `--public` for read-only Nostr
and ntfy probes. Output: `artifacts/macos-arm64/http-runtime/libletsassist_http.dylib`.
No additional downloaded libraries are needed for this helper. It is now
packaged in the preview and used by NetBird token verification and the
MacInternetSession/MacPublicDial Internet connection path.

TLS uses default platform trust and hostname verification. Only HTTPS/WSS are
accepted outside literal loopback addresses. Redirects are returned without
following them, so authorization headers and admission payloads cannot be
forwarded to another destination. Cookies, shared credential storage and caches
are disabled. HTTP bodies are capped incrementally; WebSocket message limits
include continuation frames; binary messages are rejected. Receive timeouts
preserve the pending native read. Close allows one second for its handshake;
Abort wakes readers immediately. Error strings do not include URLs, headers or
payloads. The library remains mapped until process exit because Foundation can
deliver invalidation/completion callbacks after the last Pascal object closes.
Never rebuild a library while a process using it is alive.

The current API exposes system proxy selection (Foundation defaults) or explicit
direct mode. Direct TLS/HTTP/WebSocket paths are tested. Custom HTTP CONNECT,
TLS-to-proxy, SOCKS5, proxy credentials, PAC and WPAD have NOT been validated or
wired to LetsAssist proxy settings. Do not treat this as complete proxy support.
Apple documents the default system proxy behavior at
https://developer.apple.com/documentation/foundation/urlsessionconfiguration/connectionproxydictionary
and the receive limit at
https://developer.apple.com/documentation/foundation/urlsessionwebsockettask/maximummessagesize.
