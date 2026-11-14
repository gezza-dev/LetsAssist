# Mobile diagnostic drain: 0.3.226

The maximum diagnostic drain duration increases from 30 to 120 seconds.
Successful delivery continues to renew the existing five-second inactivity
deadline; a stalled transfer still stops after five seconds without progress.
Final snapshot confirmation still ends the drain immediately. The two-minute
limit bounds shutdown even if small amounts of data keep arriving.

The 0.3.225 mobile 4K test reached the old limit while transferring a compressed
session archive. Compression and received-file integrity were correct, but the
final snapshot was not confirmed. This change gives that transfer more time;
it does not guarantee completion on a stalled or disconnected network.

Video encoding, decoding, compression, packet pacing and archive retention are
unchanged. FFmpeg runtime binaries are reused from 0.3.225. Install 0.3.226 on
both peers: either older peer can still enforce its shorter shutdown deadline.

Automated coverage includes a 512 KiB archive with simulated mobile latency,
priority admission, dropped data and ACK packets, completion beyond 30 seconds,
exact output size and hash, plus checks for inactivity and the hard limit.

Physical verification: use the same x264 launcher on the assisted machine and
FFmpeg H.264 launcher on the assistant. Repeat a mobile session with a 4K
desktop and several minutes of movement and pauses, then disconnect normally.
Allow diagnostic cleanup to finish and check the merged manifest for complete
declared snapshots. The application can remain minimized longer during cleanup.
