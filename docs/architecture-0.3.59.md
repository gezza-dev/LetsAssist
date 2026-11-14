# LetsAssist 0.3.59 architecture

Version `0.3.59` begins the GPU/zero-copy fluidity work while retaining the proportional HALFTONE
presentation, quality-safe adaptive resolution, and source-sized cursor behavior from `0.3.58`.

Windows Desktop Duplication no longer maps every acquired desktop texture into system memory on the
capture thread. It performs a GPU-to-GPU copy into an independently owned D3D11 texture and attaches a
platform-neutral deferred surface to the common capture frame. The surface crosses the activity,
backpressure, and latest-frame stages without exposing Windows types to portable units.

DXGI already reports only desktop activity, so the byte-exact duplicate filter does not materialize GPU
surfaces. If encoder work is pending, a newer surface replaces it using an interface reference rather
than another full BGRA allocation. Only the newest surface selected by the encoder worker is copied to
CPU memory for the current BGRA-to-NV12 boundary. Software and GDI fallbacks retain their existing CPU
pixel path. D3D11 multithread protection covers the capture and encoder-worker contexts.

Desktop Duplication wakeups containing only pointer position or shape changes are discarded using the
zero `LastPresentTime` signal. Cursor state already travels independently, so those wakeups no longer
cause an unchanged desktop texture to be encoded.

Content-free session telemetry reports GPU surfaces captured, queued, encoded, and replaced. The next
stage will connect the owned BGRA texture to the D3D11-aware Media Foundation video processor, obtain an
NV12 texture, and submit that DXGI surface to the hardware encoder without a system-memory round trip.

H.265/HEVC is deliberately not selected in this version. Codec capability negotiation and hardware
encode/decode probes must precede a switch, with H.264 retained when either peer lacks a compatible
low-latency path.
