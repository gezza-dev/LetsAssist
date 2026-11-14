# LetsAssist 0.3.29 architecture

Version `0.3.29` retains activity-based capture pacing from
[0.3.28](architecture-0.3.28.md) and adds transport-independent measured video rates.

A monotonic snapshot contains a timestamp, input and output frame counters, and payload bytes. The
common video layer validates consecutive snapshots and derives tenths of a frame per second plus
payload bits per second using integer arithmetic. Empty intervals and counter regressions are
rejected, so a restarted pipeline cannot produce a misleading rate.

Every five seconds the receiver maps captured frames, encoder submissions, and encoded H.264 bytes
into this model. The assistant maps decoded and displayed frames. The GUI logs only aggregate rates;
it does not log pixels, encoded payloads, cursor data, or clipboard content. H.264 payload bitrate is
identified explicitly and does not claim to include framing, TLS, QUIC, UDP, or IP overhead.

These measurements do not yet change encoder configuration. They establish the observable baseline
needed for later adaptive bitrate and congestion decisions. The application protocol is unchanged
beyond exact patch-version negotiation.
