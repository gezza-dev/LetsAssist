# LetsAssist 0.3.67 architecture

Version `0.3.67` removes the black interval previously visible when the dedicated assistant window
changed between windowed and full-screen modes. The Windows D3D11 presenter retains the most recently
uploaded BGRA texture, coalesces LCL resize notifications for 16 milliseconds, resizes the existing
DXGI swap-chain buffers, and immediately presents the cached GPU frame at the new proportional size.
It therefore does not wait for another capture, H.264 packet, decoded frame, or key-frame request.

The presenter keeps input texture lifetime separate from output-size-dependent video-processor
resources. Resize telemetry records the last and maximum cached-frame presentation duration, while a
presentation failure still selects the existing high-quality GDI compatibility path on the next
decoded frame.

Encoder startup recovery is also non-destructive. If ten submitted frames produce no H.264 packet,
the UI requests the existing latest-frame worker to switch from the Media Foundation hardware encoder
to its software fallback without closing the QUIC session. The request is consumed on the encoder
worker thread so the hardware transform is never reset concurrently with an encode call. A genuine
failure is declared only if the software fallback also produces no packet within five seconds.

The production decoder boundary and assistant upload behavior are otherwise unchanged from `0.3.66`:
Media Foundation output is converted to BGRA before one GPU upload, and the experimental direct DXGI
decoder-surface path remains disabled. Physical Windows 10/Windows 11 testing remains required for
window-manager timing and driver-specific encoder recovery.
