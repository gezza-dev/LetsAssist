# LetsAssist 0.3.0 architecture

Version `0.3.0` connects the Windows primary-screen capture path to the consent-gated QUIC video
stream and the assistant preview. The same Lazarus executable still serves both roles. No audio,
input, clipboard, file, VPN, rendezvous, relay, or unattended-access feature is introduced.

## End-to-end lifecycle

After TLS pinning, OPAQUE authentication, and explicit consent, the assistant creates its Media
Foundation H.264 decoder and transport-neutral receive pipeline. It then sends the control message
`VIDEO_RECEIVE_READY`. The receiver uses that message as the only trigger to open the separate QUIC
video stream, start Desktop Duplication/GDI capture, configure the software encoder from the first
frame dimensions, and send `LAV1` configuration and H.264 frame records.

The receiver targets 5 FPS and 6 Mbit/s. Frames larger than 1920x1080 are downscaled in the common
pipeline with preserved aspect ratio and even H.264 dimensions; smaller even-sized frames remain
unchanged. MsQuic owns pending send buffers and enforces a bounded byte limit. On normal receiver
disconnect, the capture worker drains the encoder, sends one end-of-stream record, waits briefly for
pending buffers, and gracefully closes the video stream. Failures and peer disconnects abort and
reset it.

## Module boundaries

- `src/capture` owns transport-neutral capture frames and worker lifecycle.
- `src/video` owns encoder/decoder interfaces, adaptive configuration, `LAV1` framing, and the bounded
  latest-frame handoff; it has no MsQuic or Windows dependency.
- `src/session` owns consent/readiness policy and adapts framed video to session transport interfaces.
- `src/platform/windows` contains Desktop Duplication/GDI, Media Foundation, and MsQuic implementations.
- `src/gui` coordinates role-specific lifecycle and renders BGRA32 frames through portable LCL image
  APIs.

The control protocol remains independent of the network transport. Video is never sent on the control
stream, and the future rendezvous remains outside all media paths.

## Verification boundary

Automated tests cover protocol/session policy, real loopback QUIC readiness and framing, backpressure,
capture thread ownership, real software H.264 encode/decode, latest-frame replacement, and GUI startup.
A two-computer manual test is required for live desktop content, visual correctness, sustained updates,
and user-visible disconnect behavior.
