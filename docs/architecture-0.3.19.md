# LetsAssist 0.3.19 architecture

Version `0.3.19` corrects the active-clipboard clearing defect found during the manual test of
[0.3.18](architecture-0.3.18.md). Lazarus `TClipboard.Clear` clears the LCL object's local data cache;
it is not the Windows operation that empties the system clipboard.

Access-data copy and clearing now pass through `WindowsClipboardSecurity`, an isolated Windows adapter
using `CF_UNICODETEXT`, `OpenClipboard`, `SetClipboardData`, and `EmptyClipboard`. Common protocol,
session, and security-policy units remain free of Windows dependencies.

After copying a temporary password, the GUI retains the Windows clipboard sequence number and a
60-second monotonic deadline. Timeout, password rotation, and normal shutdown clear the active
clipboard only if both the sequence number and Unicode text still match the application copy. The
sequence is checked before and after opening the clipboard, closing the race with a newer writer.
Temporary contention is retried for a bounded 200 milliseconds; timer expiry retries later if Windows
still does not grant access. No clipboard content enters logs or the local security audit.

Clipboard history, cloud clipboard, and copies already retained by other applications remain outside
the application's control.
