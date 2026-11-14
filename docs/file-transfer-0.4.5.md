# File transfer — implementation notes

The file-transfer implementation originated in validated release 0.4.5.
Use matching LetsAssist releases on both peers: the QUIC ALPN includes the release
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
with explicit computer labels. Each pane initially lists the contents of its
user's Home. Large directories load asynchronously in bounded pages, appended
to the same flat list. Paths appear below each list. Send (<) copies technician
files to the assisted computer; Receive (>)
copies assisted files to the technician. Source and destination locations remain
unambiguous even though the window itself runs on the assisted computer.

Select source files with Ctrl+click (individual files) or Shift+click (a range)
and open the destination folder in the other pane. Both lists support full-row
selection. Copies go to the directory currently displayed in the destination pane,
regardless of which child item is selected. Destinations are
captured when queuing files, so later selection changes do not redirect copies.
No Save dialog opens. A name collision uses the first available numbered name
(e.g. DOCET (1).exe, then DOCET (2).exe); existing files are never overwritten. At most 100 files are queued, copied sequentially.

There is no additional initial file-access prompt. Bidirectional file access is
available only within an authenticated, consented session with the shared-file
capability negotiated. Disconnect clears session access and pending operations.
The revoke button has been removed. Normal OS filesystem permissions still apply.

Both standard LCL TListView controls integrate Name and Size column headers.
The size column uses B, KB, MB or GB
(binary multiples); directories have no file size. Metadata uses 64-bit byte
counts from the corresponding computer. The standard report columns and event
bindings are declared in the .lfm; no
IDE component package is required.

After a successful, integrity-verified copy, the destination folder is reloaded
asynchronously. This works for the assisted folder and the technician folder.
Refresh waits for an in-flight listing to finish. Automatic refresh affects the
current destination folder only; it never changes navigation to another directory.
Large folders retain paged listing.
Failed or canceled copies do not trigger a success refresh.

In 0.6.1 each pane has a standard LCL ComboBox listing Home, its immediate
subfolders and supported drive roots, plus the current directory. Home and Up
icons sit to its left. Double-clicking a folder replaces the list with only its
contents; Up returns to the immediate parent. No ancestor or descendant items
are mixed into the current directory. All pages of the listing are fetched
asynchronously. Reopening the window preserves even an empty current directory.

The folder-plus and trash icons are immediately above the integrated headers.
New folder prompts for a single child name and never overwrites an existing
item. Delete requires explicit confirmation, supports multiple files/folders,
and recursively removes folder contents without following symbolic links or
reparse points. Deletion is permanent. Root and the user's Home cannot be
deleted. Successful actions refresh the current folder; failures also refresh
to reflect any partial deletion. Actions are serialized against file transfers,
run on cancellable disk workers and obey the session's file-access permissions.
Remote mkdir/delete requests and changed/error replies are correlated with
session-scoped request IDs on the existing authenticated file channel. Both
peers need the updated build to use remote creation/deletion.

Lists and location menus share type icons. Windows resolves file associations by
extension, using file attributes rather than opening peer files; other platforms
use portable folder/drive/shortcut/file-type icons. Icons scale with local DPI.
The existing local-files-only policy still excludes network drives, UNC paths
and symbolic links/reparse points. macOS roots include supported local volumes
under `/Volumes`. No new file protocol capability or external library is required.

Folder display names are supplied by the owning peer's OS: Windows uses
[SHGetFileInfoW with SHGFI_DISPLAYNAME](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shgetfileinfow),
and macOS uses [NSFileManager displayNameAtPath](https://developer.apple.com/documentation/foundation/filemanager/displayname(atpath:)).
Localized labels travel in an optional `display` field; `name` and the actual
path remain unchanged for navigation, copies and deletion. Compatibility
junctions, symbolic links and other entries rejected by the file-access policy
are omitted rather than offering destinations that cannot be opened.

Each pane has its own unchecked-by-default "Show hidden files" checkbox on the
right of the action row, with its label aligned to the list's right edge.
Changing it reloads only that pane's current directory; no OS
Explorer/Finder preference is changed or app setting persisted. The listing
request carries an optional `showHidden` flag (default false). Windows uses its
hidden attribute; macOS includes dot-prefixed names and the native
[NSURLIsHiddenKey](https://developer.apple.com/documentation/foundation/urlresourcekey/ishiddenkey)
resource flag, while Linux uses dot-prefixed names. Stale replies from a previous
filter are ignored and replaced by a fresh listing. Root discovery remains
independent of the filter, and unsupported link aliases stay omitted even when
hidden entries are enabled. Both peers need the updated code for native display
names and hidden-file filtering.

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
