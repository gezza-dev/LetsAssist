# LetsAssist 0.3.76 architecture

Version `0.3.76` stabilizes the GPU capture path for the common physical-console
to physical-console configuration.

Desktop Duplication may legitimately return no frame when the desktop image has
not changed. Those normal timeouts no longer count as backend failures and can
therefore no longer cause a permanent switch to GDI. A real Desktop Duplication
exception still activates the GDI fallback. On a physical console the wrapper
then retries Desktop Duplication periodically and returns to the GPU backend as
soon as it can be restarted. RDP sessions continue to select GDI directly.

Capture-worker telemetry now measures the duration of each capture call and
counts backend changes. The UI reports the active backend, every transition,
the last and maximum capture-call duration, and final call/change totals. This
separates capture stalls from encoder, queue, network, and presentation delays.

The remaining video path is unchanged: Desktop Duplication can deliver a D3D11
BGRA surface to the GPU BGRA-to-NV12 processor and hardware H.264 encoder, while
the assistant keeps the D3D11 presentation path introduced earlier.
