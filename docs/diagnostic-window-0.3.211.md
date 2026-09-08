# Diagnostic transfer window — 0.3.211

The 0.3.210 mobile test produced an exact but partial archive: 468,575 of
537,219 native assisted bytes arrived. The last received timestamp preceded
video shutdown by roughly 43 seconds. Per-session isolation worked; the
remaining bottleneck was a 768-byte stop-and-wait exchange under mobile latency
and priority deferrals. The user approved video behavior and requested an
improvement to diagnostic transfer.

## Implementation

Keep at most eight blocks (6,144 original bytes) outstanding. Retain each
packet, end offset and retry timestamp until a durable cumulative ACK covers
it. ACKs only advance to an actual outstanding block boundary. Retransmit the
oldest unacknowledged block after 500 ms. The receiver writes and flushes before
acknowledging its contiguous prefix. Duplicates acknowledge the durable length.

Resume resets the window. Stale backward resume requests cannot rewind an
active acknowledged window. Checksum repair after the window drains still
preserves the damaged file and requests a clean copy. Snapshots are hashed only
after all outstanding blocks are acknowledged. Final completeness still
requires verification of the declared snapshot: queued or merely sent bytes
are never marked complete.

Closing requests have their own timer and take precedence over diagnostic data
and ACK replies, so a continuously occupied window cannot starve shutdown.

Packet format and size are unchanged. MainForm still admits at most one packet
per 50 ms, subject to the existing essential/control/video pressure checks.
There is no extra connection, historical backfill, change to video algorithms
or extension of the five-second close deadline. Per-session sources and the
30-day retention policy remain in force.

## Validation

LogArchiveWindowTests compares windows of one and eight blocks with a 300 ms
round-trip delay and 60% of send opportunities withheld. It transfers 96 KiB,
checks pending-byte bounds and packet sizes, injects ACKs for unsent offsets,
verifies final SHA-256 and size, and repeats with a lost data packet and ACK.
Closing is requested during transmission, with an explicit prompt-delivery
assertion. Simulation results: 65.8 s with one block, 18.3 s with eight, and
19.3 s with eight plus loss. These are comparative simulated times, not a
promise for every mobile connection.

Existing tests cover restart, dropped resume requests, long DEBUG/UTF-8 data,
duplicates, corruption repair and session isolation. The full suite also covers
real QUIC control priority, UI, capture, video, input and cryptography. Evidence
is under `artifacts/diagnostic-window-tests`.

The saved 0.3.210 runtime and hashes are under
`artifacts/checkpoints/before-diagnostic-window-0.3.210`, with source tag
`codex/pre-diagnostic-window-0.3.210-20260908`. Physical acceptance requires
0.3.211 on both peers: repeat the approximately five-minute mobile test and
check the final manifest, then run a LAN regression. No GitHub publication is
included.
