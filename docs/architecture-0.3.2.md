# LetsAssist 0.3.2 architecture

Version `0.3.2` distinguishes captured frames from actual H.264 output. The sender logs the first
frame submitted to Media Foundation, the first encoded packet with dimensions and byte count, and the
first three QUIC video sends. The assistant logs the first three QUIC video receives and the first
displayed frame. If ten submitted frames produce no encoded packet, the session stops with an explicit
diagnostic instead of remaining indefinitely in `Ready`.

For broader software-encoder compatibility, the adaptive common pipeline now caps video at 1280x720,
preserves aspect ratio, aligns both dimensions to 16 pixels, and targets 2 Mbit/s at 5 FPS. No display
mode API is used.

The automated Media Foundation gate now captures the real Windows desktop, applies the production
adaptive pipeline, and verifies that configuration, H.264 frames, and end of stream are produced. This
complements the synthetic encode/decode and real QUIC tests but does not replace a two-peer visual
test.

All RDP-safe capture, authentication, automatic-consent test policy, and module boundaries remain as
documented in [architecture 0.3.1](architecture-0.3.1.md).
