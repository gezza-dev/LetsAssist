# Logging and settings in 0.4.2

## Assisted diagnostic files

Diagnostic sharing remains disabled by default and is controlled only by the
assisted peer. When enabled, the archive handshake now includes the original
session log basename. The technician receives, for example:

`LetsAssist-session-20260912-120000-<id>-assisted.log`

The bytes and timestamps are preserved. No merged file or extra copy of the
technician's own session log is created. A matching `-assisted.manifest` records
the original name, transfer identifier, byte count, SHA-256, verified offset and
whether the declared final snapshot was received. A partial transfer remains
explicitly marked as partial. Lines written after that snapshot remain in the
assisted peer's local session log.

Compression, bounded draining, integrity verification, retransmission and
30-day log retention remain active. Previously created merged files remain
subject to normal retention; they are not deleted during this upgrade.
The internal LogArchive staging and acknowledgment files remain transfer state,
not application settings. Legacy raw batches no longer generate peer log files.

Filenames are validated as bounded ASCII `.log` basenames without directory
components. The binding cannot change during a transfer, and an export cannot
overwrite a file belonging to a different transfer. Use 0.4.2 on both peers:
the archive handshake has changed and the application ALPN includes its version.

## Unified settings

At application startup, `%LOCALAPPDATA%\LetsAssist\settings.json` replaces the
following root-level service files:

| Previous file | JSON section |
| --- | --- |
| identity-v2.txt | identity |
| identity-v1.txt | legacyIdentity |
| netbird-v1.txt | netbird |
| display-v1.txt | display |
| listening-port.txt | listeningPort |
| recent-targets.txt | recentTargets |
| diagnostics-v1.txt | diagnosticLogs |

The schema version is 1. Named record fields retain their existing serialized
string values, while recentTargets is an ordered JSON array. Existing component
parsers retain their format validation, normalization and default behavior.
Absent diagnostic consent still means disabled. Identity and NetBird credentials
retain their existing Windows secret protection; no plaintext conversion is
performed. `netbird-config.json` belongs to the NetBird SDK and is untouched.

The complete JSON is committed atomically before any legacy original is moved
into `settings-migration-backup`, with a `.bak` extension. Backups are local,
never sent to the technician or included in release packages. Restarting an
interrupted migration prefers already committed JSON sections. An existing
backup is never overwritten. Corrupt or unsupported JSON is not silently
replaced with defaults, preventing accidental loss of the installation identity.

Saving one section preserves the others. A process-wide lock serializes
read-modify-write operations across application threads; a flushed temporary
file is atomically renamed over the destination. The store is enabled for the
application data directory only. Standalone component users retain the previous
file-based API.

To roll back manually, close LetsAssist first, retain a copy of settings.json,
and restore the matching `.bak` files to their original names for the older
release. Do not delete the migrated identity or its backups. Changes made after
migration are represented in JSON, not in the original migration backups.

## Validation

Automated coverage includes legacy migration, protected NetBird credential
round trips, identity preservation and updates, repeated startup, concurrent
section writes, malformed JSON, failed writes, and SDK configuration isolation.
Archive tests cover compressed and uncompressed transfers, loss, retransmission,
restart, corruption repair, byte-for-byte preservation, partial manifests,
unsafe names and absence of merged/duplicate exports.

The complete core and GUI suites passed. An isolated upgrade using the actual
0.4.1 and 0.4.2 executables preserved the exact protected identity and its backup,
removed root TXT settings, and passed a second startup and clean shutdown.
Release ZIP hashes and the portable executable's nine extracted runtime files
were verified. Physical two-peer validation is still pending.

Physical validation: upgrade both peers; verify that existing ID, NetBird
credentials, port, display and recent connections persist. Connect once with
sharing off and once with it enabled on the assisted peer. After disconnect,
check that only the enabled session produces the original `-assisted.log` and
its manifest on the technician. A mobile run also verifies the bounded drain.
