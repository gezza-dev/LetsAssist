# LetsAssist 0.6.2

Based on the official 0.6.1 dynamic-library build. The Windows static-link
experiment remains separate. Windows packages retain the existing runtime
DLLs; macOS retains its dynamic capture, video, crypto and network libraries.

The assisted user's suspension banner is now always transparent to mouse
input. The remote technician can click files or windows beneath the unseen
banner without suspending the session. A native input filter recognizes a
complete local left-button press/release on the banner, consumes that local
gesture and requests suspension/resumption on the UI thread. A release from
a press outside the banner, a drag ending outside it, injected remote clicks
and actions queued by an earlier session cannot trigger it. Explicit macOS
accessibility activation remains available.

Windows uses a WH_MOUSE_LL hook on a dedicated message-loop thread and rejects
injected mouse events. macOS tags every event in the native remote injector
and bypasses those events in a session event tap on a dedicated run loop.
Neither callback waits for the network or calls Pascal/UI actions directly.
Hooks are removed when the banner is hidden, passive or destroyed. The local
filter's failure causes the app to suspend remote control and log the reason;
the video session remains open. On macOS verify the existing Accessibility
permission if the filter cannot start. Both macOS architectures use the same
native implementation; rebuild libletsassist_capture.dylib and the app.

The Windows sharing border also finishes any paint deferred by Windows for
transparent layered siblings, preserving immediate repaint above the taskbar.
There are no changes to LFM layout, banner appearance, session protocol or
codec selection. Package names/cache versions are read from LetsAssistVersion.

## Validation

Windows: real SendInput against a synthetic underlying window, local gesture
filter, mixed local/remote input, suspended state, stale action after reconnect,
view-only state, native overlay layout/DPI/rendering, taskbar recovery and
resource lifetime. Shared Pascal and native C gesture policies are tested.

Run scripts/build-input.ps1 and scripts/test-input.ps1 on Windows. On macOS
run scripts/test-macos-indicator.sh using the current build's Accessibility
permission. Its native fixture creates synthetic events without posting them
to the user's desktop. Live event-tap verification requires Accessibility.
macOS native compilation and live routing must be checked on the Mac; a
Windows host cannot validate AppKit or the macOS permission environment.

Physical verification: in both Windows-as-assisted and macOS-as-assisted
sessions, place a harmless clickable target beneath the banner and click it
from the technician. The target must receive the click without suspension.
Locally click the banner to suspend and resume; repeat after reconnect and
with a secondary display selected. Test with both Windows and Mac technicians.
