# LetsAssist 0.3.73 architecture

Version `0.3.73` extends the hardware encoder startup window before requesting
the software fallback. This allows asynchronous Media Foundation H.264
hardware encoders and the D3D11 BGRA-to-NV12 converter to warm up without
being abandoned after only a few capture intervals.

The non-blocking latest-frame worker and transport-only bitrate adaptation from
0.3.72 remain unchanged.
