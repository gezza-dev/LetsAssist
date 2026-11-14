# LetsAssist 0.3.68 architecture

Version `0.3.68` removes the assistant's GPU-to-CPU-to-GPU round trip when the Windows Media
Foundation decoder supplies an NV12 D3D11 surface. The remote-frame slot retains the decoded surface
and the D3D11 presenter now attaches to that surface's device and immediate context. The video
processor consumes the decoded texture and its array slice directly before presenting to the DXGI
swap chain.

The presenter retains the latest decoded texture for immediate proportional redraw during window/F11
changes. If DXVA decoding, the private D3D11 surface bridge, or accelerated presentation is
unavailable, the established `Materialize` BGRA path and high-quality GDI fallback remain available.
No wire payload, consent rule, or remote-input behavior changes.

The isolated 2304x1440 presenter test exercises both paths. On the development peer, thirty direct
NV12 surface presentations completed in 63 ms versus 469 ms for thirty BGRA CPU uploads, while the
cached-frame resize test remained operational. Physical Windows 10/Windows 11 validation is still
required to measure decoded-versus-displayed FPS with the actual GPU drivers.

All cached-resize and encoder-startup recovery behavior from `0.3.67` is retained.
