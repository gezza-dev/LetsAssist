# LetsAssist 0.3.66 architecture

Version `0.3.66` moves proportional assistant presentation from the LCL/GDI bitmap stretch path to a
D3D11 video processor and a DXGI swap chain hosted by the dedicated remote-session window. Decoded
BGRA frames are uploaded once to a reusable D3D11 texture; scaling, aspect-ratio preservation, and
presentation then remain on the GPU. The existing high-quality GDI renderer is retained as an
automatic compatibility fallback.

The current production decoder still converts Media Foundation NV12 output to BGRA before the GPU
upload. Direct DXGI decoder-surface presentation is represented by the new platform-neutral decoded
surface boundary but remains disabled until the asynchronous DXVA decoder path passes the complete
single-frame, multi-frame, teardown, and fallback gates. Thus this version removes the measured GUI
presentation bottleneck without claiming end-to-end assistant-side zero-copy.

Receiver presentation pressure continues to reduce capture cadence so stale frames do not accumulate,
but it no longer masquerades as network congestion and reduce the H.264 bitrate. Bitrate adaptation is
now driven by actual sender or network pressure. A send that loses the normal session-close race is
also ignored, eliminating the misleading `QUIC video stream is not open` teardown error while genuine
in-session send failures remain fatal.

At 2304x1440 the automated D3D11 presenter probe submits 31 frames, recreates resources after a window
resize, and verifies successful swap-chain presentation. Physical Windows 10/Windows 11 testing remains
the release gate for perceived motion fluidity and driver-specific behavior.
