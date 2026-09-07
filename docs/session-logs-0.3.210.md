# Per-session logs and 30-day retention — 0.3.210

The LAN acceptance test of 0.3.209 exposed an 11.48 MB cumulative source.
Although the received prefixes were exact, historical data prevented either
merged file from reaching the current session. The user requires a fresh log
for every session, transfer of that file only, and deletion after 30 days.
This supersedes the cumulative-source/reconnect-backfill policy in 0.3.209.

## Session boundaries

The file logger now switches under its write lock at Connecting/Negotiating,
before authentication completes. Repeated connection-state callbacks reuse the
same file. Each new session gets a timestamp and GUID in its filename under
`%LOCALAPPDATA%\LetsAssist\Logs\LetsAssist-session-*.log`. DEBUG and all other
levels remain enabled. Failed connections also leave a separate local file.

After final session teardown and bundle generation, logging returns to a
separate `LetsAssist-application-*.log`, unique per application launch. Startup
and between-session diagnostics remain local and are not sent to the peer.
The legacy sharing queue resets at a new session as well.

At authenticated readiness the archive selects the current session source
with a new ID. It never resumes a previous session's source. Existing transfer
ACKs, retransmission, original copies, integrity checks and five-second drain
remain. If a session ends before transfer completes its bundle stays PARTIAL;
its original remains locally available until retention expires. A subsequent
session sends only its own log. This deliberately removes automatic historical
backfill. Post-snapshot shutdown lines remain in the local session file.

## Retention

At application startup and after final session teardown, remove application-
owned diagnostic files whose last-write age is strictly greater than 30 days.
Exactly 30 days is retained. This includes session/application logs, old and
new merged bundles and manifests, received copies, verification/corruption
files and acknowledgement records. Old cumulative log names, including both
peer-name variants, and expired security audit files in the data root are also
covered. Recent legacy history is not truncated.

Only fixed diagnostic directories and recognized filenames are swept; the
sweep is nonrecursive and skips directory/symlink entries. Current local and
application files are explicitly excluded. Configuration, source/collector IDs,
unrelated notes and other files are retained. Unreadable/undeletable files do
not interrupt the remote session.

## Verification

SessionLogTests covers repeated states, reconnect isolation, DEBUG retention,
application diagnostics, expired files in each location, the 30-day boundary,
and exclusion of active/unrelated files. LogArchiveTests adds a second session
with a different source and verifies the received bytes contain no old backlog.
The full fresh suite passed; a final targeted retention test and app rebuild
also cover the additional historical filenames found on this installation.
Evidence and runtime hashes are in artifacts/log-archive-tests.

Physical acceptance: use 0.3.210 on both peers, run two LAN sessions separated
by Disconnect/reconnect, then inspect both manifests and compare each assisted
copy with its matching per-session source. The second session must have a
new source ID and no first-session history. Check ordinary app close too.
No GitHub publication is included; private handoffs remain excluded.
