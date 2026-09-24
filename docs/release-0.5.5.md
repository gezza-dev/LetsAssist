# LetsAssist 0.5.5

Based on validated release 0.5.4.

Settings > General > Screen sharing now includes **Use grayscale font smoothing
during screen sharing**, enabled by default and saved in settings.json. On the
assisted Windows computer, authenticated screen sharing temporarily switches
ClearType to standard font smoothing. Existing grayscale rendering or disabled
font smoothing is left unchanged. The original setting is restored when sharing
ends, including disconnection and video startup failures, before diagnostic log
draining finishes. The preference is chosen before starting a session.

The change does not update the Windows user profile. A recovery record is saved
before changing the desktop; failed restoration is retried, including at the next
LetsAssist launch after a crash. Recovery is scoped to the Windows logon and
preserves detectable manual changes. A second LetsAssist instance cannot take
ownership of the same logon's smoothing setting. This does not provide immediate
restoration after forced termination while LetsAssist is no longer running.

Some applications use their own text rendering or cache the previous setting and
may require reopening. This change does not add 4:4:4 video or remove color already
present in a captured frame. The Windows-to-Mac visual test passed: the reported text color fringes were
resolved, and session logs confirmed activation and restoration on disconnect.
The application and protocol version are 0.5.5. Both peers must use 0.5.5
because the QUIC ALPN includes the version number. Update and rebuild the macOS
peer with the matching version before connecting. The font smoothing setting
controls the assisted Windows desktop; it does not change macOS or Linux settings.

This release also includes the separate Chroma Lab under tools/chroma-lab for
comparing captured BGRA images with H.264 4:2:0 and 4:4:4 software encodings on
Windows and macOS. This diagnostic does not change the production video format.

Packages: LetsAssist-0.5.5.zip and LetsAssist-0.5.5-portable.exe.

Follow-up for stale ClearType pixels on the first remote frame: after changing
font smoothing and broadcasting WM_SETTINGCHANGE, Windows requests an asynchronous
redraw of visible windows and their children. Capture startup waits on its worker
for pending paint regions to clear and a short settling interval, with a one-second
limit and immediate cancellation on disconnect. Only then is the capture backend
started, so no frames are captured or encoded during this wait. Normal startup
still sends a full desktop image through a newly configured encoder.

The wait duration and timeout result are logged. This is best effort: a hung
application, cached text rendering or independent GPU rendering cannot be forced
to finish by observing GDI paint regions. Redraw is also requested after restoring
the original font smoothing. No periodic redraws are added at idle.

To refresh desktop icon labels, Explorer's SysListView32 also receives LVM_REDRAWITEMS
for its complete item range. Discovery is restricted to SHELLDLL_DefView under
Progman/WorkerW owned by the shell process. Pointer-free messages have per-call
timeouts and a shared 300 ms budget; no mouse, selection, icon layout or Explorer
restart is used. Logs report matching views, accepted redraw requests, item counts,
failures and outstanding paint regions. The Windows-to-Mac physical test passed:
desktop icon labels display correctly from the first view without mouse-over.
Three session logs confirm accepted redraw requests for all 13 desktop icons,
no request failures and restoration on each disconnect. The startup wait reached
its one-second limit because one window retained a paint region; the visual result
was nevertheless correct. No font-smoothing recovery remained pending afterward.
