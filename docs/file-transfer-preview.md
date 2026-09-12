# File transfer preview on the validated 0.4.4 base

This experimental branch adds file browsing and transfer without changing the
version number. The validated 0.4.4 packages and main branch remain intact.
Use the files-preview portable on both peers; support is negotiated separately
with capability 0x4000 and FILE_TRANSFER message 27. Older peers do not expose
file transfer. NetBird, rendezvous, codecs and video transport are unchanged.

## User interface

Open **File transfer** from the main window or the remote viewer toolbar during
an authenticated, consented session. The left tree belongs to the remote
computer, the right tree to this computer. Local and remote paths appear below
the trees. Folders load asynchronously when expanded; large listings have a
Load more entry. Select files with Ctrl/Shift and use Send or Receive. Pending
files appear below the progress bar; transfers run sequentially. Cancel clears
the active transfer and the pending queue. Closing the file window hides it;
a transfer continues while the session is open.

The owner explicitly grants browsing/read access for each session. Refusal is
remembered for that session; reconnect to request permission again. Revoke
remote file access cancels local transfers and disables remote reads. Each
incoming file separately requires a Save dialog; the selected remote folder
never silently authorizes a write. Select a new destination name: existing files
are not overwritten. Permissions are those of the app's user/elevation token.

All controls are standard LCL components in FileTransferForm.lfm; the unit is
included in LetsAssist.lpi for the Lazarus designer. MainForm.lfm and
RemoteSessionForm.lfm contain the entry buttons. No custom IDE package is needed.

## Transfer and shutdown behavior

The first implementation deliberately reuses the bounded, low-priority send
admission already used by diagnostics on the control stream. It does NOT open a
new QUIC stream. Packets are at most 1,900 UTF-8 bytes (under the transport's
2,048-byte cap), and file blocks are 768 bytes. Only one block is outstanding;
the next is read after a matching receiver acknowledgment. Admission yields to
pending control traffic, heartbeat waits and video backlog above 16 KB. This
bounds interference, but throughput is deliberately modest and RTT-sensitive.
A dedicated bulk stream and a bounded sliding window remain later performance
work; this preview is intended to validate basic file operations first.

File I/O runs on worker threads with reference-counted state. Normal shutdown
cancels work and waits asynchronously for all disk workers to finish, including
temporary-file cleanup. Elevation is blocked while disk work remains. No worker
references the UI or the session. Late packets are dropped outside authenticated
ready sessions, and queued GUI packets carry a session epoch. Queues, packet
sizes, file offsets and transfer IDs are bounded/validated. Folder requests time
out after 30 seconds; transfers after 180 seconds without progress.

Receivers create a unique temporary file beside the chosen destination, write
sequential blocks and check total size and a streaming SHA-1 checksum before
flushing and renaming without replacement. SHA-1 is only a consistency checksum;
authentication and protection against network tampering come from the existing
authenticated QUIC session, not from this checksum. File contents are not logged.
Completion/error logs record transfer ID, direction, byte counts and elapsed time.

Normal cancellation removes temporary files. A forced process kill, power loss
or filesystem cleanup failure may leave a *.letsassist-part file; it is never
presented under the final destination filename. There is no reconnect/resume.

## Initial scope and validation

Files up to 1 TB; at most 100 queued files. No recursive folder copy, deletion,
rename of existing files, clipboard file transfer or drag-and-drop. On Windows,
UNC paths, mapped network drives, alternate data streams, DOS devices and
reparse-point paths are excluded from this first implementation. Local drive
browsing and file operations still depend on OS permissions. Native Linux/macOS
builds remain unvalidated, as in the existing application.

Automated checks exercise two file forms with in-memory packet delivery and
real asynchronous disk I/O: permission, roots, exact binary content, reverse
transfer, overwrite refusal, rejected offers, corrupted checksum, cancellation,
revocation, disconnect, Unicode, empty files, paged directories, selection queue
and DPI proportions. Session tests independently check capability negotiation,
authentication/consent gates, packet bounds, congestion admission and late data.
The existing app startup/shutdown and core suites are also run. These checks do
not replace a real two-machine LAN/mobile test.

Build: scripts/package-release.ps1 -ReuseValidatedCodec -ArtifactLabel files-preview.
The portable contains the executable and the same eight runtime DLLs; no new DLL.
Private handoff and local test records must never enter Git or package sources.

Suggested physical acceptance: transfer a small file in both directions, select
multiple files, decline a request, choose an existing destination, cancel midway,
disconnect during copying, reconnect and check permission is requested again.
Then repeat a modest transfer on mobile while dragging a remote window. Verify
4K/300% layout. Report any stall together with the session logs.
