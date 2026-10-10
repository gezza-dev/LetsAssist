# Administrator restart in 0.4.3

The main window displays a pale yellow banner directly below the Settings
header when the process is not elevated:

> LetsAssist is running without administrator privileges. Click here to restart as administrator.

The banner text and its Restart button invoke the same action. The button also
provides keyboard access. Standard LCL components are stored in MainForm.lfm;
the text wraps and banner height follows the current font and DPI. The banner
disappears for an elevated process. Failure to query the token disables this
feature instead of guessing the privilege level.

## Availability and lifecycle

Restart is available only in Idle, Listening or Failed state, with no active
session log, video capture, diagnostic archive/drain, dial attempt, NetBird
credential task, identity task, pending cleanup or application shutdown.
Availability checks include both the displayed state and live session state.
The ordinary listening state does not require the user to disable reception.

The action calls ShellExecuteExW with `runas`, using the actual running executable
and its directory. It works from the extracted portable runtime as well as the
regular distribution. Cancelling UAC leaves the existing application open.
UAC behavior itself follows Windows policy.

The new process validates elevation, the parent executable and Windows account
SID before loading the main form, identity or transports. It signals readiness
through a random per-request event, then waits for the parent process to exit.
The parent rechecks availability after UAC and again on close, and uses the
existing orderly shutdown. If a session started while UAC was open, the waiting
child is cancelled and the original process remains available.

The parent waits up to 10 seconds for child readiness after Windows launches it.
The child waits up to 120 seconds for parent exit. Aborted handoffs signal a
cancel event; no transport or session is started in the child beforehand.
No password or protected credential is passed in the command line.

This initial implementation supports elevation of the **same Windows account**.
Supplying another administrator account's credentials is rejected before that
account can initialize LetsAssist settings or identity. A clear message is shown
by the original instance. Supporting cross-account elevation while preserving
the assisted user's desktop and DPAPI-protected identity requires a separate
broker design. This feature does not install a service or implement secure
desktop/UAC screen control.

Application logs contain `Privilege mode: user` or `Privilege mode:
administrator`, plus the restart preparation or cancellation outcome. A normal
restart creates a fresh one-time password.

## Verification

ElevationTests exercises the real event/process handoff with non-elevated test
children: same-account validation, readiness, waiting for full parent exit,
cancellation and malformed arguments. Only that test executable is compiled
with LETSASSIST_ELEVATION_TEST, which omits the elevation prerequisite so tests
never open UAC. The production build requires an elevated token.

FormLayoutTests checks all session states, disabled actions during drain and
shutdown, active session log exclusion, hidden banner when elevated, placement
below the header, and text/button fit at 100%, 150% and 300% DPI.

Manual acceptance on 0.4.3:

1. In User mode, click Restart and cancel UAC. The original app must remain usable.
2. Click again and approve UAC with the same account. Confirm the previous app
   closes, exactly one new app remains, and the banner disappears.
3. Verify unchanged device ID/settings and `Privilege mode: administrator` in
   the new application log. A changed one-time password is expected.
4. During a connection, the banner cannot restart the app. After disconnect and
   diagnostic cleanup, it becomes available again in a non-elevated instance.
5. Check text visibility at 4K/300%. If testing the remote connection, use 0.4.3
   on both peers because protocol ALPN is version-specific.

Real UAC approval/cancellation and cross-account rejection require physical
validation; automated handoff tests do not claim to exercise Windows consent UI.

## Always run as administrator (0.6.1)

Settings → General ends with an **Administrator privileges** section on Windows.
**Always open LetsAssist with administrator privileges** is off by default and
is saved in `settings.json` under `administrator.alwaysElevate`. It applies at
the next launch; changing it never interrupts a session or hides the banner
in the current user-mode instance. The yellow banner disappears only when
LetsAssist actually runs as administrator. macOS does not show this section.

Startup requests UAC before creating the main form or starting connections.
It uses the existing same-account restart handshake, so the child waits for
the original process to exit. Already elevated processes do not request UAC
again. Cancelling UAC cancels startup; a failed restart reports an error.

Manual check: enable the option, close LetsAssist and open the portable again.
Approve UAC with the same account; confirm a single application instance, no
yellow banner, the same ID, and `Privilege mode: administrator` in its log.
Repeat once cancelling UAC and confirm no peer starts. Finally, open as
administrator, disable the option, close and launch from Explorer: it should
open normally without UAC and show the banner.
