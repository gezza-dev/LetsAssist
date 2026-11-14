# LetsAssist 0.3.55 architecture

Version `0.3.55` preserves the modular transport, session, protocol, capture, video, input, and GUI
boundaries documented for [0.3.54](architecture-0.3.54.md). Its focused change is responsiveness of
the existing H.264 LAN video path; it adds no codec and no network dependency.

## Responsive encoder boundary

`TLatestFrameVideoEncoder` places the existing hardware-preferred encoder behind a dedicated worker.
The capture pipeline deep-copies and publishes at most one pending frame and returns immediately. If
the worker is still inside a slow Media Foundation or driver call, a newer frame replaces the pending
one. Encoder configuration, encoding, drain, reset, Media Foundation startup, and COM shutdown all run
on the same worker thread.

The established `TFallbackVideoEncoder` remains inside that worker. Hardware failures still retry the
current frame with the software encoder. Latency fallback now counts slow calls in a bounded moving
window instead of requiring consecutive slow calls, preventing an alternating slow/fast driver from
escaping the health check indefinitely.

## Unchanged desktop and recovery

The desktop-change filter accepts a zero maximum-silence value to disable periodic duplicate frames.
Production uses that mode, so an unchanged desktop is not retransmitted every two seconds. Manual and
watchdog key-frame requests still force the next capture through the filter and restart the encoder at
the current negotiated profile.

## Presentation

The assistant reuses one composite bitmap for decoded video plus remote cursor instead of allocating a
new full-frame bitmap on every update. While the dedicated remote window is visible, the hidden main
preview is not assigned a redundant second full-frame copy. The remote form uses double buffering.

The next optimization boundary remains isolated Windows platform code: D3D11 scaling and BGRA-to-NV12
conversion into DXGI-backed Media Foundation samples, followed later by a D3D11 receive renderer. It is
not part of `0.3.55`.
