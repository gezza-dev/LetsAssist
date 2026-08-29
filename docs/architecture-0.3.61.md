# LetsAssist 0.3.61 architecture

Version `0.3.61` completes the sender-side D3D11 input stage for native-size Desktop Duplication
frames. The owned BGRA capture texture exposes a private Windows-only surface-access interface; the
common capture and video abstractions remain platform-neutral.

The hardware H.264 adapter creates a D3D11 video processor on the capture device, converts the selected
BGRA texture into an NV12 texture on the GPU, and wraps that texture with
`MFCreateDXGISurfaceBuffer`. An `IMFDXGIDeviceManager` connects the same D3D11 device to the asynchronous
Media Foundation transform before media types and streaming begin. The encoder therefore receives a
DXGI-backed NV12 sample without staging readback or the scalar CPU BGRA-to-NV12 loop.

Initialization, format-support, conversion, or DXGI-sample failures disable the new path for that
encoder and preserve the established CPU conversion. GDI capture, software H.264 fallback, and frames
resized by an adaptive emergency tier also retain the CPU path. The active encoder name reports either
`D3D11 BGRA-to-NV12 DXGI input` or the CPU fallback reason, allowing the two-peer log to prove which path
was exercised.

The protocol payloads are unchanged. H.265/HEVC remains a later negotiated capability with H.264
fallback.
