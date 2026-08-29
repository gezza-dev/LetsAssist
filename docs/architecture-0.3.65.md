# LetsAssist 0.3.65 architecture

Version `0.3.65` corrects the high-frame-rate transport and assistant presentation regressions found
in the `0.3.64` physical two-peer test. The adaptive 24/20/12 FPS profile ceilings, idle-rate
reduction, GPU capture and conversion path, H.264 encoder, native assistant cursor, and proportional
presentation behavior remain in place.

The QUIC video sender now permits up to 64 concurrent send contexts while retaining the 16 MiB byte
ceiling. Every asynchronous send context is registered before submission and released exactly once;
late or duplicate completion callbacks are ignored, and shutdown releases only contexts which remain
owned by the transport. This prevents the former eight-send burst limit from terminating an otherwise
healthy high-FPS session and removes the unsafe pointer lifetime seen during teardown.

On the assistant, decoded images are loaded directly into the remote-session bitmap when that window
is visible. This removes an additional full-frame bitmap copy from the UI path. The presentation timer
runs at 16 ms rather than 50 ms, allowing the display stage to keep pace with the decoder instead of
artificially limiting it to at most 20 refresh checks per second.

Receiver-feedback congestion remains immediate, while recovery to clear pacing now requires three
consecutive clear samples. This avoids rapid oscillation between the peak and reduced capture rates.
H.265/HEVC negotiation remains a later protocol capability.
