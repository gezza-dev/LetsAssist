# Durable diagnostic archives — 0.3.209

The previous merged log used an INFO-only, 256 KiB in-memory queue and could
lose older entries, long lines, and the assisted machine's shutdown tail.
New peers negotiate a durable archive capability and transfer the actual
local log file, including DEBUG, continuation lines, and all original bytes.

## Transfer and recovery

- The existing authenticated diagnostic path carries archive messages only
  when both peers advertise the new capability. Older peers keep the legacy
  protocol; their merged output explicitly says its completeness is unverified.
- The sender reads its file in 768-byte blocks. Each packet is bounded below
  the existing 2 KiB diagnostic-frame limit. Hex framing preserves arbitrary
  bytes and UTF-8 sequences even when a character crosses a block boundary.
- The collector acknowledges an offset only after writing and flushing the
  bytes to disk. Lost packets/acknowledgments are retried, and duplicates do
  not append the data twice. On reconnect or application restart the collector
  requests its durable file length; final SHA-256 verification detects a
  damaged or incorrect prefix and restarts it once, preserving the damaged
  copy for diagnosis.
- Resume requests are also retried until the sender responds with data or a
  snapshot. Duplicate resume requests do not restart an in-progress checksum.
- Stable source IDs and collector IDs identify durable copies and progress.
  Network-supplied IDs must be 32 hexadecimal characters and cannot name
  arbitrary paths. No file transfer takes place before authenticated session
  readiness. The same assisted source ID is resumed on a later connection.
- Incoming callbacks only queue bounded envelopes; processing happens on the
  UI timer. SHA-256 transfer calculations run in worker threads. A verified,
  unchanged prefix is not periodically rehashed and resent.
- Admission remains subordinate to heartbeat, essential control traffic, and
  the existing video-pending threshold. At most one new diagnostic packet is
  attempted per 50 ms, with a single unacknowledged data block.

## Closing and completeness

Disconnect, viewer close, and main-window close stop remote input/video before
starting a diagnostic drain, bounded to five seconds. Both peers exchange a
closing request; the assisted logger supplies a byte boundary taken under its
write lock after video teardown. The collector verifies that prefix's SHA-256
and acknowledges it. The connection closes when this succeeds or the deadline
expires. A network failure or process crash can bypass the drain; it must not
make a partial archive appear complete.

Completeness always refers to the declared byte snapshots. Lines written
after that boundary, including final transport/application shutdown, remain
in the assisted source file and are recovered during a later authenticated
connection. It is impossible to transmit a line over a connection that has
already disappeared. On recovery, the next archive includes that prior tail;
an earlier partial bundle remains an immutable record of what was available
when it was produced.

## Files on the assistant

Each archive creates a matching set in `%LOCALAPPDATA%\LetsAssist\Logs`:

- `LetsAssist-merged-<timestamp>-<suffix>.log`: combined readable view.
- The same base plus `-assistant.log`: exact local snapshot.
- The same base plus `-assisted.log`: exact received snapshot.
- The same base plus `.manifest`: status, source ID, bytes, line counts,
  SHA-256 hashes, and the assisted verified-byte boundary.

The merged view preserves the original timestamps and explicitly states that
clock offset is not measured. Do not infer cross-peer latency from its row
order. The two original files preserve the bytes and line endings unchanged.
Merge generation streams the files rather than loading entire archives into
arrays; original snapshots are committed before the merged view and manifest.

The current local file and resumable copies under
`%LOCALAPPDATA%\LetsAssist\LogArchive` are retained. Successful merge creation
no longer deletes working files. Because the source can cover earlier runs,
the manifest explicitly says the scope is the full local files through the
listed offsets, potentially including previous sessions. New archive sets
are retained rather than being subject to the old single-file deletion rule.
Disk usage therefore grows; no unconfirmed data is automatically pruned.
An individual source above 1 GiB pauses archive transfer with an explicit
diagnostic rather than allocating or accepting unbounded data. The original
is retained.

## Validation

`LogArchiveTests` exercises a log larger than the former queue capacity, a
300,000-character DEBUG line, UTF-8, multiline content, packet and ACK loss,
duplicate delivery, partial output, restart of both transfer objects, a
recovered crash tail, final checksums, corrupted persisted prefixes, exact
original copies, and invalid path-like IDs. The SHA-256 empty known vector is
checked. Session tests cover the negotiated capability and reverse-direction
collector handshake; existing diagnostic-pressure/heartbeat checks remain.

The full fresh `scripts/test.ps1` run passed (core, app, real QUIC, capture,
video, input, and crypto). A final targeted rebuild and rerun covers explicit
loss of resume requests at startup, reconnect, and corrupted-prefix recovery.
Local evidence is under `artifacts/log-archive-tests`.

Physical acceptance uses 0.3.209 on both peers:

1. Run a LAN session with movement and a quiet pause, then Disconnect. Check
   prompt closure of remote control and the archive set on the assistant.
2. Compare each original's byte count and hash with its manifest. Compare the
   assisted snapshot with the matching prefix of its native file; later
   shutdown lines may legitimately extend the native file beyond that prefix.
3. Reconnect after an interrupted session and allow time for backlog recovery.
   The new bundle should contain the previously missing tail. A large backlog
   or insufficient drain time must produce PARTIAL, never false completeness.
4. Repeat ordinary close, app close, and reconnect; confirm control/video
   responsiveness and absence of shutdown hangs. Then repeat on mobile.

The validated 0.3.208 checkpoint is retained. This candidate is not yet
physically approved and no GitHub publication is included.
