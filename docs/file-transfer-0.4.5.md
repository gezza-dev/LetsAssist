# File transfer — validated release 0.4.5

The user has validated this file-transfer implementation as the new reference
release. Use LetsAssist 0.4.5 on both peers: the QUIC ALPN includes the release
version. Shared file transport uses capability 0x10000 and FILE_TRANSFER message
27; the earlier experimental capabilities 0x4000/0x8000 are not advertised.

## User interface and permission

Open File transfer from the remote viewer toolbar, between Full screen and
Disconnect. All three buttons have the same width and height. The main window
has no file transfer button. Standard LCL controls and their event bindings are
stored in FileTransferForm.lfm and RemoteSessionForm.lfm, editable in Lazarus.

There is one visible file window, on the assisted computer. The technician's
File transfer toolbar button sends an open-browser request; it never shows a
local file window. Both people see and use the same window through the existing
remote desktop stream and input control. Hiding and reopening it preserves the
same selections, pending queue and progress. The technician still needs remote
control to interact through the video view.

The assisted computer is on the left and the technician's computer on the right,
with explicit computer labels. The trees show each user's Home selected and
expanded. Large directories load in pages using Load more. Paths appear under
each tree. Send (<) copies technician files to the assisted computer; Receive (>)
copies assisted files to the technician. Source and destination locations remain
unambiguous even though the window itself runs on the assisted computer.

Select source files with Ctrl+click (individual files) or Shift+click (a range)
and a destination folder in the other pane. Both trees support full-row selection.
If a destination file is selected, its parent folder is used. Destinations are
captured when queuing files, so later selection changes do not redirect copies.
No Save dialog opens. A name collision uses the first available numbered name
(e.g. DOCET (1).exe, then DOCET (2).exe); existing files are never overwritten. At most 100 files are queued, copied sequentially.

There is no additional initial file-access prompt. Bidirectional file access is
available only within an authenticated, consented session with the shared-file
capability negotiated. Disconnect clears session access and pending operations.
The revoke button has been removed. Normal OS filesystem permissions still apply.

Both trees have Name and Size columns. The size column uses B, KB, MB or GB
(binary multiples); directories have no file size. Metadata uses 64-bit byte
counts from the corresponding computer. Standard LCL header controls and tree
paint events are declared in the .lfm; no IDE component package is required.

After a successful, integrity-verified copy, the destination folder is reloaded
asynchronously. This works for the assisted folder and the technician folder.
Refresh waits for an in-flight listing to finish, affects only the destination
folder and preserves selections outside it. Large folders retain paged listing.
Failed or canceled copies do not trigger a success refresh.

## Transfer, priority and shutdown

File messages use a dedicated unidirectional QUIC stream in each direction,
separate from control, diagnostics and video. There is no configured bytes-per-
second limit, per-chunk stop-and-wait, or video-backlog admission gate. QUIC still
applies congestion and flow control appropriate to the actual connection.

Disk reads/writes are batched up to 1 MiB; wire chunks carry up to 32 KiB before
base64 encoding in JSON (at most 60,000 UTF-8 bytes per message). An 8 MiB window
bounds unacknowledged file data; cumulative acknowledgments report
write progress, with final flush and integrity verification before completion.
This is memory backpressure, not a fixed transfer-rate setting. Outbound QUIC
buffers are also bounded. Disk speed, CPU, round-trip time and bandwidth can
still affect achieved speed. The UI yields between batches to stay responsive.

When the user opens and activates the file window, file stream priority is
60,000 on both peers. Moving focus away or hiding it restores file priority 0.
Video uses 32,768 and essential control retains 65,535. Priority changes travel
over the file channel, so the remote sender follows the initiating window.
Closing the file window hides it; copying can continue with background priority.

File I/O runs on workers with reference-counted state and no UI/session access.
Normal shutdown cancels work and asynchronously waits for workers and temporary
file cleanup. Elevation is blocked while work remains. Late packets are ignored
outside authenticated, consented, negotiated sessions, and GUI events carry a
session epoch. Queues, message sizes, transfer IDs and contiguous offsets are
validated. Listings time out after 30 seconds; transfers after 180 seconds
without progress. No reconnect/resume is implemented.

Receivers exclusively create a temporary file beside the final destination,
check size and streaming SHA-1, flush, and rename without replacement. SHA-1 is
an integrity check; authenticated QUIC supplies protection against network
tampering. Normal cancellation removes temporary files; forced termination,
power loss or filesystem errors may leave a *.letsassist-part file. Contents
are not logged; completion/error logs include ID, direction, bytes and elapsed
time.

Final filename selection is atomic and happens after verification: if another
file or directory claims a candidate during transfer, the next numbered name
is tried. The extension stays at the end; extensionless files also work. The
completion status reports the actual filename. A trailing numeric suffix is
continued: DOCET (1).exe becomes DOCET (2).exe on collision, rather than
DOCET (1) (1).exe. If the requested numbered name is free, it is retained.

## Scope and validation

Files up to 1 TB. No recursive folder copy, deletion, rename of existing files,
clipboard file transfer or drag-and-drop. Windows UNC/mapped network paths,
alternate data streams, DOS devices and reparse-point paths are excluded.
Linux/macOS builds remain unvalidated, as in the existing application.

Automated GUI/disk tests verify one visible window on the assisted peer, opening/reopening from the hidden technician peer, pane direction, Home expansion, size metadata and automatic destination refresh in both directions, selected destination snapshots,
both directions, session access, no Save dialog, numbered duplicates, late destination collisions, Ctrl/Shift selection, Unicode, empty
files, corrupt checksums, cancellation, revocation, disconnect, paged folders,
DPI layout and a 20 MiB transfer crossing multiple flow-control windows. Session
tests check authentication, negotiation, message bounds, backpressure and late
packets. Real MsQuic integration tests exchange 256 messages of 45,000 bytes in
each direction using both Schannel and OpenSSL, test priority changes and reopen
file streams after three authenticated reconnects. Existing control/video,
startup/shutdown and core regression checks are also run.

Build: scripts/package-release.ps1 -ReuseValidatedCodec.
The portable includes the executable and the same eight runtime DLLs.
Private handoff and local test records must never enter Git or package sources.

Physical acceptance: use 0.4.5 on both peers. Check Home selection and
expansion, copy in both directions into selected folders, change selection while
files are queued, test an existing destination and cancel a large transfer.
Then compare a large copy with the file window foreground and with the remote
viewer foreground, in LAN and on mobile. Check toolbar dimensions at 4K/300%.
Automated loopback results do not establish real LAN/mobile throughput.
