# LetsAssist 0.3.34 architecture

Version `0.3.34` retains the adaptive video bitrate and process telemetry from
[0.3.33](architecture-0.3.33.md) and adds local session summaries at video shutdown.

The GUI collects the already existing sender and receiver statistics before releasing the video
pipeline. The receiver summary contains duration, captured and encoded frame counts, payload bytes,
maximum encode latency, maximum QUIC pending bytes, duplicate/backpressure drops, and bitrate
reconfiguration count. The assistant summary contains duration, decoded and displayed frame counts,
maximum display-queue latency, and stale-frame replacements.

Summaries are emitted only to the existing local diagnostic log. They contain no pixels, encoded
payloads, credentials, peer identity, address, input, clipboard text, or other session content. No
application message, video payload field, transport interface, or platform-neutral contract changes
in this increment.

The summary is emitted before the corresponding capture or latest-frame resources are released, so a
normal graceful shutdown and an error/timeout shutdown retain the measurements available at that
point. Existing automated tests continue to cover all metric producers; the next focused peer test
will confirm the new lines on both sides during a normal disconnect.
