# LetsAssist 0.3.77 architecture

Version `0.3.77` moves assistant-side D3D11 presentation off the Lazarus UI
timer and onto a dedicated presenter worker. The GUI now submits the newest
decoded GPU surface to a single-slot mailbox and returns immediately. If the
compositor is not ready, a newer surface replaces stale pending work instead
of extending the display queue.

The DXGI swap chain now uses `DXGI_SWAP_EFFECT_FLIP_DISCARD`, two buffers, the
`DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT` flag, and a maximum frame
latency of one. The worker waits for that DXGI object before taking the newest
pending surface. Resize requests are also delegated to the worker, so
`VideoProcessorBlt`, `Present`, and `ResizeBuffers` no longer block the UI
thread.

The direct Media Foundation decoder-surface path remains zero-copy. D3D11
multithread protection remains enabled on shared devices and contexts.

Assistant telemetry now distinguishes decoded frames from frames actually
presented by the worker and reports presenter mailbox replacements, queue age,
video-processor duration, and DXGI `Present` duration. Receiver feedback uses
the worker's actual presented-frame count and combined decoder/presenter stale
replacement count when accelerated presentation is active. Telemetry also
records the maximum GUI timer gap so compositor pressure can be distinguished
from UI-thread scheduling delays.

The MsQuic framing, receive callback, decoder, sender adaptation, and wire
message layouts are unchanged in this increment. Moving parsing and decoding
off the MsQuic callback remains a separate follow-up so the manual test can
isolate presentation behavior.
