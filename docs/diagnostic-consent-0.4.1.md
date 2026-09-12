# Diagnostic log consent — 0.4.1

Diagnostics includes an unchecked-by-default option: “Send diagnostic logs to
the technician.” It is saved automatically in diagnostics-v1.txt. Missing,
unrecognized or oversized settings do not enable sharing. Choose before a
session; the control is disabled while a connection is in progress or active.

The assisted peer alone grants permission. The technician always advertises
collection support, regardless of its own saved checkbox value. The receiver
advertises diagnostic archive/compression support only when it has opted in.
Both send and receive paths require mutually negotiated diagnostic support,
including legacy LOG_LINES, so the old path cannot bypass consent. Unsolicited
logs without permission are ignored without interrupting the session.

With sharing off, each peer writes only its application log (one per launch)
and local session log (one per connection attempt). Security events are written
into the current local log instead of security-events-v1.log. No archive is
created, no diagnostic drain is initiated, and no merged/original/manifest files
are produced. Existing historical files are retained until the usual 30-day
cleanup; changing this preference does not delete earlier troubleshooting data.

With permission enabled on the assisted peer, the existing compressed archive
transfer and merged bundle on the assistant remain in use. Only the current
session log is sent. Snapshots, integrity checks, deadline handling and partial
bundle status retain their existing meaning.

Validation: authenticated two-peer tests cover all four local/remote preference
combinations, default off, unsolicited legacy/archive packets and enabled
transfer. GUI/file tests cover persistence, invalid settings, exactly two log
files, and security events preserved in the session log. Application startup,
certificate reuse and clean shutdown are tested in an isolated data directory.
The startup test now waits up to 30 seconds for the main window rather than
assuming hardware discovery completes in two seconds.

Physical test: use 0.4.1 on both peers. First leave the assisted checkbox off
(the assistant checkbox can be either value), connect and disconnect, and check
that only application/session logs were added. Then enable the assisted checkbox
before reconnecting, leave the assistant checkbox off, and verify the merged
bundle and transfer completion. Repeat with the machines' roles reversed.
