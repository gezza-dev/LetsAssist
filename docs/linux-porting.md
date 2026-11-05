# Linux port: build and verification

The native Linux application now builds and runs the original main, password,
remote viewer, settings, diagnostics and file-transfer forms on Ubuntu 26.10
x86_64 / KDE Plasma and KWin 6.7.5 / Wayland / Qt5. Version 0.6.3, wire protocol
and the five original `.lfm` resources are unchanged. The final Windows/macOS
peer matrix is in progress; the candidate is not a general Linux release.

## Reproduce the build

`scripts/bootstrap-linux.sh` checks the validated development packages. Its
explicit `--install` option installs missing packages through system
authentication; it does not upgrade the OS. The validated toolchain is Lazarus
4.8, FPC 3.2.2, Rust/Cargo 1.97.1 and Go 1.27.1. Existing lockfiles are retained.

```sh
bash scripts/build-linux-crypto.sh
bash scripts/build-linux-msquic.sh
bash scripts/build-linux-netbird.sh
bash scripts/build-linux-network.sh
bash scripts/build-linux-settings.sh
bash scripts/build-linux-video-dependencies.sh
bash scripts/build-linux-video.sh
bash scripts/build-linux-capture.sh
bash scripts/build-linux-app.sh
```

The original Lazarus project also has a `LinuxQt5` build mode:
`lazbuild --build-mode=LinuxQt5 --ws=qt5 src/gui/LetsAssist.lpi`.
Its post-build action only checks/copies the owned runtime helper; it does not
install system packages. Outputs stay under `artifacts/linux-x86_64/`.

MsQuic 2.5.8 and quictls are pinned by `dependencies/msquic.lock.json`.
`dependencies/linux-video.lock.json` pins FFmpeg 9.0.2, x264 and libyuv.
FFmpeg's release-archive host was unavailable; the upstream `n9.0.2` Git commit
was used instead. The tag signature was not verified with a trusted local key.
Private FFmpeg ABIs are libavcodec 63, libavutil 61 and libswscale 10.

## Integration

The original Cocoa controllers were extracted into shared POSIX includes with
Mac compatibility wrappers. Cocoa-specific code remains conditional. A source
comparison of both Mac architectures, normalizing the compatibility aliases,
found no semantic token changes in the extracted main/viewer controllers at
the initial porting checkpoint. The November 5 pointer fix intentionally changes
the viewer monitor mouse-move handler on both platforms (see below).
This source comparison does not replace compiling/running on macOS or Windows.

Linux supplies native PEM identity, secure settings, Secret Service, UDP/LAN,
MsQuic, NetBird/HTTP/WebSocket, PipeWire/portal capture/input/clipboard and FFmpeg
adapters. Authentication, admission, control, session lifecycle, video adaptation,
file protocol and clipboard policy continue to use the shared production units.
No new authentication bypass or protocol message is introduced. GUI probes with
`LETSASSIST_TEST_ACCESS` are separate executables; the application is compiled
without that definition.

The monitor combo uses the existing shared geometry preference and stale-screen
fallback. The portal requests separate monitor streams, matches the selected
logical rectangle uniquely, and connects only that PipeWire node. Missing or
ambiguous grants fail. Input is enabled only after authentication, OS approval,
shared control admission and valid banner protection. Unexpected geometry changes
revoke native input and end the session; acknowledged resolution transactions
update the capture and protected geometry before restoring the shared input gate.

Clipboard is requested before RemoteDesktop.Start, checks the grant and transfers
only bounded UTF-8 plain text through Unix FDs. A worker performs clipboard reads;
the GUI polls a revisioned cache, avoiding a Qt-owner/portal deadlock. There are
no constructor-time clipboard reads. Receiver sessions use the portal; assistants
use Qt, subject to Wayland's focus/data-offer restrictions. Connection-detail
copies have their own lease, cleared before a receiver session begins.

Input uses the public RemoteDesktop Notify API exclusively. Keyboard notifications
wait for bounded method acknowledgements; pending text releases are retained until
acknowledged, and a failed input transaction revokes the session. Composed text
temporarily lifts only remote-owned modifiers, then restores their logical state,
so Windows AltGr (Control + RightAlt) does not turn @/# into shortcuts. The specification
forbids mixing Notify with EIS after ConnectToEIS, while EIS cannot preserve the
app's arbitrary Unicode-text semantics. No clipboard paste or compositor-specific
shortcut is used for text injection. The retained EIS candidate is covered by a
private server fixture, but is not the selected application backend.

VAAPI H.264/HEVC and x264 H.264 encode paths are available. There is no software
x265 encoder. VAAPI live bitrate rejection returns the shared recreation status (-2), so
the existing pipeline reopens the hardware backend and orders configuration/IDR
before further pictures. A real peer test exposed an initial wrong error status
that caused software fallback; the regression now passes for H.264 and HEVC. Hardware decoding currently reads back to CPU BGRA bitmap presentation;
there is no Linux GPU presenter. Separate PipeWire cursor metadata is parsed,
unpremultiplied and bounded to the existing wire limit. Qt presents the cursor
with a mouse-transparent overlay; global pointer warping is unavailable on
Wayland. Fullscreen uses the native Qt window state.

KScreen provides display modes through one command followed by readback.
PipeWire maximum-frame-rate negotiation accepts the overlap with the output's
range, including a 59 Hz mode reached from a 60 Hz mode. Acknowledged mode
transactions discard queued input while injection is suspended. If Qt still
reports the pre-transition monitor rectangle, the exact portal region must be
confirmed by the same active KScreen output before continuing. Restore
only reverts a mode still owned by the session. Plasma's public scripting API
provides a selected-monitor wallpaper override; its private image and journal are
committed before mutation. Restore preserves newer user changes and originally
absent keys; interrupted overrides recover on next startup. A private runtime
lock prevents competing wallpaper guards. No broad window-management permission,
compositor extension or system service is enabled.

Linux file operations retain the local-files-only policy: ordinary files and
directories, no symlink components or special files. Known local Linux filesystem
types are accepted; network, FUSE and unknown filesystem types fail closed.
Opening a source also checks the opened regular-file handle and its filesystem.
The original atomic no-overwrite finalization, partial-file cleanup and transfer
integrity checks remain shared. Filesystem/path races beyond these existing
checks are not claimed to be a sandbox.

## Banner rule and setup

ScreenCast has no per-window capture-exclusion option. The explicitly authorized
KWin rule matches only `org.letsassist.LetsAssist` and the exact title
`LetsAssist Session Indicator`. It forces capture exclusion and the measured
banner bounds/stacking. The app can update placement only after the base rule has
been explicitly enabled; it cannot silently install it on another computer.

```sh
python3 scripts/configure-linux-banner-rule.py          # read-only check
python3 scripts/configure-linux-banner-rule.py --apply  # explicit receiver setup
python3 scripts/configure-linux-banner-rule.py --remove # only the owned rule
```

The helper preserves other rules, keeps private backups under
`XDG_STATE_HOME/LetsAssist/private-backups/kde-banner-rule`, and waits for KWin's
deferred reconfigure before mapping the banner. It is schema-checked for KWin
6.7.5. The authorized input compromise ignores remote button presses and wheel
inside the banner, retains local suspension/reactivation and still forwards
releases for presses admitted outside. A Wayland drag can retain the pointer
until release. No physical-vs-injected click distinction is claimed.

## Automated checks

```sh
bash scripts/test-linux-core.sh
bash scripts/test-linux-session.sh
bash scripts/test-linux-platform.sh
bash scripts/test-linux-gui-adapters.sh
bash scripts/test-linux-desktop-adapters.sh
bash scripts/test-linux-clipboard.sh --sanitize
bash scripts/test-linux-metadata.sh
python3 scripts/audit-linux-runtime.py --application
```

These cover 32 core suites; real loopback QUIC/OPAQUE, denial, certificate binding
and silent pre-authentication loss; native network/identity/settings; HTTP/WS/TLS,
proxy, cancellation and Go race fixtures; GUI owner-thread scheduling and input
recorders; private Notify keyboard ordering/AltGr/release-failure handling and Clipboard D-Bus/FD transfers; locked/absent/duplicate Secret Service credentials without auto-unlock; sanitized cursor/geometry/input
fixtures. Run suites with distinct UDP ports or sequentially: the GUI live probe
and network fixture both use 45996. The native fixtures do not capture the desktop
or inject input. Credentials are disposable and never printed.

`scripts/build-linux-banner-probe.sh` also builds display-mode, wallpaper,
clipboard, remote-viewer, file-transfer and process-metrics checks. The wallpaper
fixture uses a private runtime directory and an explicit command hook. LCL-only
fixtures can use `QT_QPA_PLATFORM=offscreen`. The original `.lfm` resource fixture
runs through `test-linux-gui-resources.sh`; it deliberately disconnects events and
is distinct from the real connected-form checks. A sanitized connected-main-form
image uses sample values and verifies that Windows elevation controls are hidden.

For the interactive resolution regression, close production app instances first,
then run the following and approve the selected monitor in KDE:

```sh
LETSASSIST_GUI_RESOLUTION_TEST=1 python3 scripts/test-linux-gui-session.py
```

On the validated display it requests logical 1024x640, 1280x720 and the original
mode, checks decoded video after each transition, and forces nested GUI polls
while the capture worker is absent. Input injection and clipboard negotiation
are disabled in this fixture. It changes the physical monitor, restores the
original mode and removes its disposable app state. Native metadata fixtures
also verify PipeWire format intersection at 30, 59 and 60 Hz.

The ELF audit checks architecture, private relative search paths, resolved
libraries, direct GLIBC symbol requirements and hashes. `--bin-dir` / `--report`
allow checking the exact extracted package. It does not certify compatibility
with an older glibc or an untested distribution.

## Live desktop evidence

The following interactive checks have passed on the validated KDE desktop:

- Real banner identity, capture exclusion and placement through KWin's interactive
  query; local suspend/reactivate callbacks; remote press/release/wheel filtering.
- PipeWire 1920x1200 frames without saving images; exact selected-monitor stream
  matching; separate live cursor image/position metadata.
- Controlled physical focus followed by HID key down/up, Latin-1 and non-BMP text
  `aè😀` in the probe's own edit, with focus-loss abort and release cleanup.
  A subsequent 120-codepoint burst exposed a lost character before the keyboard
  transaction fix. The corrected burst and 2.5-second idle passed without loss or
  repeat, followed by a successful Windows AltGr @/# sequence and another idle.
- Explicit clipboard-button test in both directions with Unicode and conditional
  removal of the test text. The deadlock found in the first attempt was fixed
  before the passing rerun.
- Two real GUI processes: temporary identities and password prompt, OPAQUE/QUIC,
  original receiver/viewer, OS grant, selected monitor, separate cursor, real
  VAAPI encode/decode/video delivery and cleanup.
- Real viewer BGRA channels, geometry, input admission, focus-release and reset;
  main form identity/listener/settings navigation/destruction.
- Original file-transfer windows with a 20 MB pipeline, integrity, collision,
  cancellation, permissions, folder actions and cleanup; dedicated 22 MB QUIC file
  channel with reverse traffic, owner-thread delivery and reconnect.
- Actual Linux process CPU and resident/private memory counters.
- Real lower-resolution KScreen apply/readback and exact original-mode restoration.
- Real selected-monitor wallpaper override and exact restoration of plugin,
  Image/FillMode key presence/values and cleanup; mocked partial failure,
  interrupted-journal recovery and preservation of newer user changes.

Consent timeouts and failed development attempts are not passing results; the
newer passing logs supersede them. Live probes require OS consent or user focus
and are deliberately separate from unattended suites. They are not a completed
Windows/macOS peer matrix.

## Package and remaining peer verification

Prepare pinned source vendors without updating lockfiles, then package:

```sh
cargo vendor --manifest-path native/crypto/Cargo.toml --locked --versioned-dirs artifacts/linux-x86_64/crypto-vendor
(cd native/netbird && go mod vendor -o ../../artifacts/linux-x86_64/netbird-vendor)
python3 scripts/package-linux.py
python3 scripts/audit-linux-package.py artifacts/linux-x86_64/packages/LetsAssist-0.6.3-linux-x86_64.tar.gz
```

`artifacts/linux-x86_64/packages/LetsAssist-0.6.3-linux-x86_64.tar.gz` contains the
application, private libraries, original icon, Wayland launcher, read-only runtime
check, optional user desktop-entry installer, notices and corresponding sources.
The source archive includes this modified app snapshot/recipes, pinned native
sources, Rust vendors and Go vendors with the NetBird overlay. An offline source-snapshot build recipe is included. No `.git`, session
log, identity, password, clipboard text or desktop capture is included. System
Qt/Wayland libraries and GPU drivers remain system dependencies. The installer
requires an explicit `--enable-receiver` to install the banner rule.

Extracted-package checks have passed for dependency resolution, hashes, and
installation/removal of an owned desktop entry from a path containing spaces.
The included source-snapshot recipe also completed a full offline rebuild of all
private libraries/codecs and the application, followed by an 11-artifact ELF audit.
The rebuilt native-codec restart tests and connected main-form check passed too.
The Linux development host and available Windows/macOS 0.6.3 machines are on the
same LAN. A peer identifying as LetsAssist Mac completed authentication, OS consent and
roughly 85 seconds of video/feedback before disconnecting. Two further incoming
sessions also authenticated and disconnected normally; their platform and manual
input results are awaiting user confirmation. The corrected VAAPI build stayed on hardware through the next real peer rate
change, and the user confirmed regular video from Windows and macOS. The user
reported intermittent repeated text and Windows AltGr failures; their corrected
native keyboard implementation has passed the focused live probes above, and
the user has now confirmed correct typing from both external peers, including
Windows AltGr. The user also confirmed both-direction clipboard and file exchange with Windows
and macOS; both returned test copies matched the original SHA256. Banner and
wallpaper controls passed. A remote resolution request exposed a PipeWire
renegotiation failure (fixed 60 fps versus a 59 Hz output) and stale Qt monitor
geometry after KScreen's acknowledged transition. Both are corrected. A new real
two-GUI-process regression passed authentication, lower-mode decoded video,
restored original-mode decoded video and continuous session/cleanup. A further
real-peer trial exposed reentrant GUI polling while the capture worker was
being recreated; Linux now defers that timer throughout the transaction and
keeps the banner/input guard in force. A three-transition regression with
forced nested GUI polls passed all decoded modes and normal cleanup. Close
production instances before this physical-display regression; independent
sessions correctly revoke on its external geometry changes. Clipboard
and desktop input are disabled in that regression. The user subsequently confirmed successful resolution changes from both
Windows and macOS. The reverse-role trials authenticated and displayed video,
and both peers granted control. They exposed a local Qt viewer focus bug:
non-tab-stop panels select NoFocus, preventing the sender from capturing input.
Linux now makes the video panel focusable. The regression uses the real video
mouse handlers, and failed before the fix and passed afterward; it no longer
bypasses focus using a direct sender Capture call. The user confirmed successful corrected Linux-assistant trials with both
Windows and macOS, including the requested mouse/keyboard, Unicode, clipboard
and small-file checks in both directions. Together with the incoming receiver
results above, the requested LAN peer matrix has passed in both roles.

Work was paused at the user's request on 2026-11-04 for continuation the next
day; work resumed on November 5 for the five requested pointer/viewer/UI fixes. Internet/NetBird roles with real credentials remain unverified: the user has
no external network or working configuration available for that trial. Local
proxy and transport fixtures pass. The current candidate contains the tested
focus/resolution fixes and passed its package audit; regenerate it after these
final documentation updates when work resumes. Custom PAC scripts are explicitly unsupported because
the system portal has no custom-script API. No public release, commit or push has
been performed by this porting task.


## November 5 viewer and interface corrections

- The Windows and POSIX viewer monitor mouse-move handlers forward movement
  through the Session monitor rectangle while remote input is captured. A local
  monitor drag still releases remote input and remains local. The Windows/macOS
  0.6.3 standalone patch in the review artifacts was checked against the base
  source tree. Updated native client builds are required to test those two
  assistants; existing 0.6.3 executables do not acquire this fix from Linux.
- The Linux viewer starts maximized, uses smooth bitmap scaling, and offers
  Display → Fit to window / 100% (actual size). Actual-size mode uses scrolling
  instead of shrinking large desktops. Image-to-panel coordinate conversion
  includes scroll offsets for mouse input and cursor presentation.
- A Qt application stylesheet gives all line edits, editable combos and text
  areas a resting border and a light-blue focus border, including dynamically
  created fields. Theme colors remain shared. The remote ID editor is centered;
  its outer height matches the ID/password fields.
- Main-window restoration retains the pending request until cleanup reaches a
  suitable session state. Linux also checks Qt's native minimized state and
  remaps the owned window before restoring it, then restores keyboard focus.

`LinuxMainFormTests` passed equal field heights, native remote-ID alignment and
LCL/Qt minimize/restore checks. A synthetic main-form image confirmed one border
per field and the blue focus outline. `LinuxRemoteViewerTests` passed movement
through the monitor, local dragging without remote injection, actual-size image
geometry, normalized pointer coordinates after horizontal/vertical scrolling,
return to fit, and the existing permission/focus-release/reset checks. These
fixtures use temporary state and recorded input, with no real desktop injection.
Native Windows/macOS compilation and the real-desktop acceptance checks for the
five changes are awaiting the user's results.

Pointer-patch audit clarification: the source base already includes commit
17fd4bcb27fcaa59e9721d8968e7228aa6112d5c for replicated assisted-side cursor
motion across the assistant monitor. The proposed November 5 forwarding is a
different behavior: assistant-side mouse movement over its own local monitor.
The user confirmed an assistant-controlled pointer, but physical mouse/build
hash/replica details remain unverified. An isolated Linux A/B fixture failed
without forwarding and passed with it. No native Windows/macOS compilation or
real-desktop acceptance of the new patch has been performed. Treat it as an
unvalidated proposal, and suspend the request to apply it until the distinction
is resolved. Other Linux UI fixes remain available for acceptance testing with
the existing clients. The latest runtime package predates this audit note.


## Follow-up: resolution menu and settings fields

The user reported that choosing a mode with macOS assisted did nothing, although
the menu was enabled and no error appeared. `LinuxResolutionMenuTests` now
exercises a native QAction activation, popup close, an intervening UI update,
and delivery of the deferred LCL activation. Before the fix this sent a new
catalog request first, making the selected-mode request silently ineligible.
The regression failed (wrong command) before the change and passed afterward.
Linux now queues the after-close refresh so it cannot preempt item activation;
Windows/Cocoa retain their existing close scheduling. Core resolution policy
checks pass. Metadata logs report mode request admission/send/confirmation;
real Linux-to-macOS acceptance is pending. No macOS native display backend was
changed for this fix.

Permissions is exposed only on macOS. Linux retains the existing per-session
portal authorization flow. Remote ID's native editor font matches the local ID
font, and its dropdown uses an inset, borderless button with small packaged PNG
chevrons so the native button frame does not cover the focus outline. The PNG
exports have vector sources and need no runtime SVG plugin.

Settings edits fill their existing shared field containers without an extra
left inset; native height constraints match those containers. Proxy and monitor
combos retain the shared design heights, including DPI scaling. Main-form tests
passed the seven text-field label alignments, widths/heights, choice heights,
font equality, absence of the Permissions menu, and native minimized-state
restoration. Synthetic Network/Proxy renders were produced with credential page
handlers disabled; they do not access or display saved credentials. Real desktop
confirmation of these follow-up field changes is pending.


### Follow-up acceptance results

The user confirmed that Linux-to-macOS resolution changes now apply, including
return to the original mode. Logs recorded successful requests/receiver
confirmations for 1440x810 and 2560x1440, followed by normal disconnection.
The fix is in Linux Qt menu scheduling; no updated macOS display backend or
Session-monitor pointer patch is required for it.

The remaining UI refinements were also confirmed by the user. Nostr Relays'
two native memos now have visible outlines, with a light-blue focus outline.
A mouse-transparent, non-focusable Qt child decorates the memo without replacing
its text editor or scrollbars. The helper queries children of the current memo
handle, so it retains no Qt child pointer across handle recreation. It removes
its timer/message hook on destruction and avoids repainting unchanged state.
Pixel checks distinguish a painted outline from merely configured frame metrics;
checks passed for resting/focused colors, input transparency, and one outline
after native handle recreation. Native Wayland and offscreen checks passed.

Remote ID's separate popup view and its item fonts now match the large editor
font; every row is horizontally/vertically centered. Styling is refreshed through
the LCL dropdown event as recent targets change. The regression opens through
LCL (direct QComboBox_showPopup bypasses that event), checks each row's font and
alignment role, and renders synthetic rows for inspection. The user confirmed
the dropdown and both memo outlines after the final rebuild.

### Linux assisted: cursor-only buffers and stale video (2026-11-05)

The user reproduced Desktop/Dolphin hover flicker and apparent window movement
following a completed drag with both Windows and macOS assistants. A diagnostic
using an embedded cursor removed both symptoms, but displayed duplicate cursors.
The final correction keeps the normal separate cursor metadata channel.
KWin marks cursor-only pixel chunks SPA_CHUNK_FLAG_CORRUPTED while their storage
can retain a previous desktop image. Capture now processes cursor metadata but
never publishes CORRUPTED or EMPTY chunks as new video. The production buffer
consumer regression verifies unchanged pixels, timestamp and unread state for
both flags, cursor position advancement, and subsequent valid video delivery.
The metadata suite passed with ASan/UBSan; the native capture library was rebuilt.
The user then confirmed normal production operation from Windows and macOS:
hover flicker, post-drag vibration and the pointer issue are all resolved.

Pointer portal notifications also now use bounded acknowledgements. Failed
button releases retain held state for retry/revocation; the private D-Bus
regression covers coalescing, acknowledgement and release failure recovery.
That robustness change alone did not resolve the reported visual symptoms.

### Main-window restoration on receiver listening return

The shared lifecycle previously finalized sessions only on Idle or Failed.
A receiver can return directly to Listening after a connection closes, so it
could skip slaRestore entirely. Listening now finalizes a preceding active
session exactly once, while initial/duplicate listening notifications do not.
SessionLifecycleTests covers Disconnecting-to-Listening and direct
Ready-to-Listening, including duplicate and already finalized transitions.
The targeted regression passes and the Linux application has been rebuilt;
real desktop acceptance of this follow-up is pending.

The real receiver retest still failed. Diagnostic logs then confirmed that
slaRestore and the UI restore call both executed, while WindowState reported
normal (0). The prior lifecycle change alone did not fix this reported case.
Linux session-end restoration now explicitly remaps/shows the main window even
when the toolkit reports it as normal. Other generic restore callers retain
the minimized-only policy. A forced-restore regression with absent minimized
flags passes in the offscreen main-form fixture. Real KDE acceptance is pending.

The user confirmed the forced session-end restore on the real KDE desktop:
the Linux assisted main window now returns automatically after disconnection.

### Consistent rounded Linux buttons

Linux button styling now sets the LCL color to clBtnFace, leaving the complete
background to the Qt stylesheet. With a custom LCL color Qt's enabled-button
paint path could fill a rectangle beneath the rounded stylesheet, unlike the
disabled paint path. The shared button styler applies to all TButton controls.
The offscreen main-form fixture starts from a custom-colored button and checks
that its corner exposes the parent background while its interior stays filled,
in both enabled and disabled states. The fixture and application rebuild pass;
real desktop visual acceptance remains pending.

### Settings menu selection outline

Linux Settings menu selection now uses filled nested rounded contours rather
than a centered outline pen. This avoids broken corners and row-dependent
stroke coverage from Qt owner drawing under desktop scaling. The application
rebuild and offscreen main-form fixture pass; the synthetic Network page render
was inspected with a continuous selection contour. Real KDE visual acceptance
is pending. The package predates this selection-outline refinement.

### Settings empty viewport follows live theme changes

The owner-drawn Settings rows already used the new theme, but Qt's separate
empty list viewport could retain its previous background. Theme application
now explicitly updates the Settings viewport background using the same LCL
menu color. The main-form fixture switches light then dark and checks the
rendered pixel below all menu entries against the current menu background.
Build and offscreen fixture pass. Real desktop acceptance is pending; the
archive still predates this and the preceding selection-outline change.

The user accepted the empty viewport fix but reported uneven selection borders
again in the light theme. The two separately filled LCL contours were replaced
by a single Qt odd-even rounded path, rendered with antialiasing and explicit
absolute radii, without a stroke pen. Painter state is saved/restored. Application
build and main-form fixture (including light/dark background switching) pass;
the updated synthetic dark Network selection was visually inspected. Real
light/dark KDE acceptance remains pending. No archive refresh for this follow-up.

The user still perceived uneven edges in the light theme after antialiasing.
The contour now reads the actual painter device transform and snaps both outer
and inner edges to physical pixel boundaries, including per-row fractional
translations. Thickness is an integer number of device pixels rather than a
fractional logical stroke. The production-helper pixel regression verifies
fully covered top/bottom/left/right edge pixels and the adjacent interior
background at scales 1, 1.25 and 1.5, four fractional translations, and both
light/dark backgrounds (24 combinations). Application rebuild and main-form
fixture pass. Real KDE visual acceptance of pixel snapping remains pending.

### Linux application icon integration

The application now loads the approved multi-size ICO into LCL and Qt before
constructing its main window. Runtime preparation and packaging include it;
preflight checks its presence. The desktop installer registers the existing
approved SVG plus fourteen lossless ICO-derived PNG sizes in user hicolor.
Removal deletes only byte-identical installed icons. The main-form fixture
asserts a nonempty application icon; rebuild and offscreen test pass. The user
menu entry was installed for the development runtime, without receiver-rule
changes or profile/identity changes. Window/taskbar visual acceptance is pending.

Dolphin file representation is separate from Qt/LCL window icons. Runtime
preparation now creates an executable bin/LetsAssist.desktop beside the ELF,
with an explicit absolute SVG icon and a quoted command for that runtime.
The menu installer creates/removes this owned launcher as well; --launcher-only
prepares it without changing the user menu. Desktop-file validation passes.
The raw ELF retains the file manager's executable MIME icon; users should open
the adjacent desktop launcher. Regenerate the launcher after moving the bundle.

### Follow-up acceptance summary

The user confirmed main-window restoration after a real assisted session,
consistent rounded buttons, and the corrected empty Settings background.
After physical-pixel alignment, the user reported the menu outline looked
better. The approved icons and Dolphin launcher were installed; the user
confirmed that selecting Launch in Dolphin starts the app. A .desktop link
opened from the coding app can instead display its source in the text editor.
The latest candidate includes these changes and passed the package audit.
