# LetsAssist 0.3.69 architecture

Version `0.3.69` restores the stable production receive path after the 0.3.68 physical test showed
that the asynchronous DXVA/D3D11 decoder could receive H.264 data without producing frames at the
2304x1440 profile. QUIC, authentication, sender capture, and H.264 transmission remain unchanged.

The production assistant therefore uses the established Media Foundation software decoder while the
direct D3D11 decoded-surface presenter remains isolated and available for validated surfaces. The
hardware decoder probes now exercise real hardware-generated H.264 output at 1280x720; a separate
high-resolution asynchronous-output gate is required before re-enabling it in production.

This release preserves proportional presentation, cached GPU resize, remote cursor handling, adaptive
capture pacing, and non-disconnecting sender fallback. The assistant must no longer remain at zero
decoded/displayed frames or issue repeated recovery requests during a normal session.
