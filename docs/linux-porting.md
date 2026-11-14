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
that caused software fallback; the regression now passes for H.264 and HEVC. The initial decoder read back to CPU BGRA bitmap presentation;
the November 6 follow-up adds an optional native VAAPI/EGL presenter. Separate PipeWire cursor metadata is parsed,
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


## November 6: GPU, custom PAC and Ubuntu GNOME alignment

HEVC software is intentionally excluded on all three platforms. The prior
conversation described it as a Linux omission incorrectly; the shared order
remains HEVC hardware -> H.264 hardware -> H.264/x264 software. No x265 dependency
or wire-profile policy change was introduced.

Linux now retains decoded VAAPI frame leases. The Qt OpenGL presenter imports
NV12 planes through EGL DMA-BUF, preserves visible dimensions independently
of padded surfaces, converts color on the GPU and leaves input/overlays to the
existing widgets. Frames remain leased through GPU completion. It reports
unique presentation/replacement counts and queue latency; the GUI mailbox
statistics remain included in receiver feedback. Unsupported formats/platforms
or a failed GL renderer materialize the leased frame through the existing
bitmap compatibility path. Native open/readback and GL entry points scope the
floating-point environment. Qt development headers are required to build, not
to run; no extra private ELF is added.

Custom HTTP/HTTPS PAC uses a separate bounded Python/Duktape evaluator, with no
JavaScript filesystem/process bindings and no inherited application credentials.
Downloads verify TLS, reject redirects and are capped at 1 MiB. Evaluation has
a shared 5-second parent deadline, 2-second CPU and 256 MiB address-space limits.
Mozilla/libproxy PAC helpers plus DNS/local-address functions are available.
Only a single DIRECT, HTTP(S) or SOCKS5 route is accepted; malformed scripts,
proxy lists, network failures and timeouts fail closed. WPAD/system resolution
continues to use the desktop portal. The tracked overlay is restaged before
building; module-cache sources are never edited.

GNOME Wayland resolution uses Mutter DisplayConfig GetCurrentState plus verify
and temporary ApplyMonitorsConfig calls, with a serial-bound complete monitor
configuration. Non-target monitor modes, scale, transform, primary status,
underscanning and color mode are preserved. Logical and physical layouts are preserved; normalized geometry follows
the current compositor coordinate space. Mirrored-target mode changes fail
explicitly rather than disrupting a clone group. The existing
portal-selected unique-monitor matching and geometry/input transition guards
remain in place.

GNOME wallpaper uses Gio.Settings for both picture-uri and picture-uri-dark,
with a durable private journal and explicit-vs-default value restoration. It
affects the GNOME desktop's shared wallpaper settings rather than one Plasma
containment. Changes made by the local user supersede the temporary override.
The user selected main-window suspension/reactivation instead of a captured
GNOME overlay banner. That panel stays visible during an assisted session.
A native policy call selects this mode only after portal authorization and with
input disabled; absent explicit policy, the banner requirement remains the
default. No GNOME Shell extension, Shell.Eval call or compositor rule is used.

Real GNOME desktop and Windows/macOS-peer acceptance are still required for
these new paths. Local validation uses private D-Bus and memory-backed settings,
not a substitute for testing a GNOME session. No new commit or push is implied.

Verification completed for this follow-up: 32 core suites; platform tests
including sanitized native input, real codecs/restart, HTTP/WebSocket and
proxy race tests; existing desktop adapter/file/wallpaper suites; nine GNOME
fixtures including the actual helper on a private DisplayConfig D-Bus service
and memory-backed GSettings; main-form fixtures for KDE and GNOME environments.
GPU tests run on the host VAAPI/EGL hardware for H.264, HEVC, unaligned visible
dimensions and fractional scaling. They compare center and edge colors with
explicit CPU materialization, verify decoder-independent leases, unique-frame
accounting, transparent input/no focus, resize and teardown. A padded-chroma
edge sampling defect found by these tests was corrected by clamping Y and UV
coordinates separately to visible texel centers. The real LCL viewer test
exercises the GPU path and the explicit offscreen bitmap fallback. A stalled
visible renderer falls back after one second without presentation progress.

The native NetBird library is now replaced atomically during builds. Updated
vendor/source snapshots include the PAC overlay. GUI helpers and approved icon
resources remain packaged alongside the application; profile/identity/version
and protocol remain unchanged. No source commit/push has been performed for
this follow-up.

### GNOME pointer coordinate and Wayland replica follow-up

Real GNOME testing exposed a Notify coordinate-space mismatch: Mutter maps
stream pixels to stage coordinates (dividing by monitor scale), while the
selected stream's portal size is logical. The Linux frontend now explicitly
selects pixel-space Notify coordinates for GNOME using open feature bit 4;
KDE keeps its existing logical-coordinate mapping. Physical bounds come from
the negotiated PipeWire format, or the acknowledged physical mode dimensions
during a resolution transaction. No global monitor origin is added to these
stream-relative coordinates. Private Notify fixtures cover logical mapping,
150%/200% physical mapping, nonzero monitor origin, interior coordinates and
an acknowledged mode change. Sanitized Notify/metadata fixtures pass.

The Linux viewer formerly discarded its attempted cursor replication when
Wayland rejected global pointer warping, then hid the graphical overlay during
local control. It now displays a virtual replica in the video and hides the
stationary native cursor until actual local movement resumes. A click/wheel
without physical movement targets that visible replica. No received cursor
motion is echoed as input. Permission loss, reset, deactivation and local
movement clear replication. An offscreen GUI regression with a synthetic
pointer position covers visible replication, no echo, replica click coordinates
and real local takeover. The OS pointer itself is not warped on Wayland.
Native peer acceptance of these two fixes remains pending.

Primary implementation reference for Mutter's pixel-to-stage transform:
https://github.com/GNOME/mutter/blob/main/src/backends/meta-stream-monitor.c

The first real coordinate retest disconnected after several seconds with
"Linux remote input control is unavailable". Session logs show that input
activation was being reaffirmed during periodic GUI updates. Native control
now returns success immediately for an already wanted/enabled, still valid
input grant instead of creating a new worker acknowledgement generation.
A stalled clipboard owner can otherwise delay that generation past the one-
second control timeout. The private Notify fixture reproduces an unchanged
active grant with no worker progress and verifies immediate success without
changing the generation; stale geometry still rejects activation. Genuine
control transitions and held-input release acknowledgements are unchanged.
Portal errors now retain method/error-domain/code/remote-error-name, without
input text, and Pascal reports native status/detail on control failure.
The fixture and rebuilt application pass; real stability retest is pending.

The next diagnostic identified the actual pointer failure: "Invalid position",
with portal size 1280x800 and PipeWire frame 1920x1200. The portal validates
absolute positions against its logical stream size, while Mutter's absolute
backend maps physical stream coordinates. Sending raw frame coordinates therefore
cannot solve this mismatch through that absolute path. Feature bit 4 now selects
GNOME relative-stage motion instead. The first prediction is seeded from cursor
metadata (or a valid zero-origin absolute placement if metadata is unavailable);
subsequent ordered deltas target logical coordinates. After a 300 ms idle period,
the prediction rebases from current cursor metadata so local assisted-side motion
can take precedence. Geometry/control resets discard prediction state. The
private fixture now rejects out-of-range absolute coordinates like the real
portal, and verifies full logical endpoints at 150%/200%, reverse motion and
initial placement without cursor metadata. The sanitized regression passes.
This supersedes the earlier raw-pixel absolute approach. Real acceptance pending.

Real peer acceptance: the user reports that the GNOME assisted session now
stays connected and the pointer-coordinate issue appears resolved with the
relative-stage motion path. Linux-as-assistant virtual-replica acceptance is
still pending. The archive predates these pointer follow-ups.

Linux-as-assistant real testing exposed a black rectangle around the virtual
cursor. Its straight-alpha BGRA pixels previously passed through LCL bitmap
StretchDraw. The cursor control now owns its pixel storage plus a Qt ARGB32
image and paints it using SourceOver with smooth scaling, preserving alpha
through composition. Painter state is restored and native background autofill
is disabled. A synthetic colored-parent regression checks transparent corners
and opaque cursor pixels, alongside existing replica/click/local-takeover tests.
Rebuild and offscreen regression pass; real GPU/desktop appearance is pending.


### 2026-11-07 — Linux assistant cursor follow-up

Real-peer testing rejected the alpha-widget/mask-only attempt: following still required an initial click and the rectangle became a dark glyph outline. Linux cursor following no longer rejects incoming positions based on a stale global Wayland mouse position; visibility is independent of input capture and permission. Input authorization is unchanged.

For active VAAPI/EGL presentation the cursor now renders inside the video GL framebuffer, using a premultiplied RGBA texture and alpha-preserving source-over blending. The LCL overlay remains the CPU fallback. The native synthetic-frame tests cover transparent, opaque and half-alpha glyph pixels with H.264/HEVC, coded padding and fractional scaling; all four runs pass. The viewer test also covers a global pointer-position refresh without a local motion event. Real-peer acceptance of this revision remains pending.

Real-peer acceptance: the user confirmed that both remaining Linux-assistant cursor defects are resolved: following starts without an initial viewer click and the abnormal black outline is absent.


### 2026-11-07 — GNOME theme and viewer parity

Follow system reads org.gnome.desktop.interface color-scheme on GNOME rather than inferring the preference from the Qt palette. The main window checks for changes every two seconds in system mode; explicit light/dark choices remain independent. The gsettings read is bounded and falls back to Qt when unavailable. Fixture tests cover dark/light/default, refresh and failure.

Removed Linux-only Fit to window and 100% (actual size) menu commands and the associated scrolling mode. The viewer retains proportional fitting within the window, uses shared InitialViewerBounds and no longer forces maximization after initial sizing. Full-screen and remote resolution commands remain. The viewer regression verifies normal initial state, menu absence, layout, cursor and input. Build and targeted tests pass; visual user acceptance pending.

User acceptance: GNOME system theme detection, absence of the two Linux-only scaling commands and correct windowed session opening are confirmed. This reply did not separately confirm full-screen or resolution commands.

GNOME window decoration follow-up: the Qt application palette now follows the application theme for window/button backgrounds, text and border shades, allowing Qt Wayland decorations to use dark colors. Updates are cached until colors change. Production build and GNOME theme/native-palette plus viewer tests pass; actual title-bar/border appearance awaits user verification.


GNOME decoration live-refresh follow-up: user confirmed correct initial dark decorations but rejected live light switching. Qt 5 Bradient stores foreground/background colors in its constructor (Qt qtwayland 5.15 src/plugins/decorations/bradient/main.cpp). After an actual palette change, the app now refreshes visible decorated Wayland QWindows by synchronously toggling their native FramelessWindowHint and restoring the original flags. QWidget visibility and the Wayland surface are retained; originally frameless/bypass windows are skipped. This recreates the decoration using the current palette, without rebuilding the form or video widget. Native GPU regressions pass in four codec/geometry/scale configurations and assert visibility, identical window handle/native ID and size, plus an operational GPU presenter after refresh. Production build passes; live user verification remains pending.

User acceptance: live GNOME decoration updates now work correctly when switching dark to light and back.


### 2026-11-07 — Linux initial codec priority

Removed the unconditional POSIX prefer-H264 capability and restricted the architecture-based conservative preference to Darwin x86-64. Linux now uses shared HEVC hardware -> H.264 hardware -> x264 software initial selection/fallback, subject to actual encoder probes, negotiated capabilities and the peer's compatibility preference. macOS Intel keeps its conservative preference. Production build, ProtocolTests, SessionTests, SessionLifecycleTests, SessionCodecSelectionTests and CodecFallbackChainTests pass; the broader core run and actual HEVC default peer acceptance are pending at this point.

Broader core validation completed: 32 tests, 0 failures. Real-peer initial HEVC verification remains pending.

Real-peer acceptance: user successfully tested Linux as both assisted receiver and assistant; H.265 is selected correctly when both peers are compatible.


### 2026-11-07 — GNOME session minimization

Removed GNOME's receiver minimization exemption: the queued ready-state action now minimizes the main window on GNOME too, with guards for stale state, closing and diagnostic drain. Assistant minimization remains at the first displayed frame; subsequent frames do not minimize a manually restored main window. Added an explicit diagnostic-drain guard to deferred restoration, which still requires final idle/listening/failed state and Internet cleanup. The existing bidirectional diagnostic close protocol determines the drain duration/deadline when either peer shares logs; no fixed extra delay was introduced. GNOME users can restore the minimized main window from the taskbar to use its local suspend/resume control. Production build, private offscreen GNOME main-form fixture and shared lifecycle tests pass. Actual desktop minimization and post-diagnostic restoration await user verification.

User acceptance: all requested GNOME minimization/restoration tests passed in both roles, including waiting for diagnostic-log delivery before restoring the main window.


### 2026-11-07 — Compact Linux remote toolbar

The user identified the complete slide-down toolbar (not its popup menus) as too large and explicitly chose to compact text/icons together with the toolbar while retaining application scaling elsewhere. Baseline metrics already matched the shared Windows/macOS resource: 150x42 buttons and 754x44 overlay. The GNOME monitor uses 150% desktop scaling.

Linux now compensates toolbar metrics by the matched monitor desktop scale, using the existing normalized display configuration. Buttons, font, painted icon destination/gaps and collapse tab all scale together. The viewport and other application controls retain their normal scale. The monitor lookup validates logical bounds/current mode and falls back to standard metrics if unmatched/unavailable; metrics are cached until monitor bounds change. Windows/macOS are unchanged. A real Wayland synthetic viewer probe measured 100x28 buttons and 504x30 overlay at 150%, versus baseline 150x42 and 754x44. Production build passes; visual acceptance pending.


### 2026-11-07 — Restore toolbar metrics and remove obsolete video viewport

User withdrew toolbar compaction after noticing GNOME's 150% scale, switched GNOME to 125%, and reported video extending beyond the viewer. Reverted the complete toolbar compensation (font/icons/tab/buttons and monitor-scale helper/tests); original shared resource metrics are restored.

Removed the leftover Linux-only TScrollBox from the former actual-size mode. Both image layout and native GPU child now use PanelVideo directly, sharing its logical client geometry for proportional fitting, cursor and input coordinates. No scroll mode remains. Regression checks assert original toolbar metrics and direct video parent; actual GPU-form tests resize the viewer and assert the destination rectangle remains within the visible client area. Production build, remote viewer tests, native Wayland GPU-form tests (normal and additional fractional scaling), and CPU fallback tests pass. User desktop acceptance at GNOME125 remains pending.


User confirmed restored in-window fitting at GNOME125, but reported a black fullscreen viewer. Linux fullscreen no longer changes LCL BorderStyle: Qt WindowState=wsFullScreen handles decoration removal directly, avoiding native widget recreation that invalidates the child OpenGL view. macOS borderless behavior is unchanged. The GPU-form test now performs two fullscreen/windowed cycles and verifies identical native PanelVideo widget plus active GPU feedback throughout, followed by the resize/bounds checks. Production build and normal/fractional Wayland GPU plus CPU fallback tests pass. Real-peer fullscreen acceptance pending.


Fullscreen follow-up: user rejected the no-BorderStyle-only revision (still black). Extended the synthetic GPU-form test to inspect actual rendered synthetic center colors in each mode. QWidget grab itself forces painting, so the test also now checks a native paint counter increases before the grab, with the real RefreshGpuVideo polling pattern. The presenter schedules composition refresh after top-level show/resize/state events and when layout detects changed geometry, top-level state/size or DPR; it invalidates the retained GL frame and its Qt parent/top-level without generating new decoded frames. Normal/fractional two-cycle GPU tests show RGB201,80,22 in all phases (source200,80,20), CPU fallback passes, and the four native GPU/cursor-alpha configurations pass. Production build passes. This revision still needs real-peer fullscreen acceptance; earlier native-parent/feedback-only tests did not reproduce the reported black screen.

Fullscreen remains unresolved after composition refresh; user confirms video returns upon exiting fullscreen. Replaced remaining Linux video/input conversions via global screen coordinates with ClientToParent local transforms. Native state-change logs now record only window/panel/video dimensions, DPR and paint counts. Local synthetic color/fullscreen tests pass; actual-peer verification is still required.


Actual-peer fullscreen diagnostic: local-transform revision still black. Native state logs recorded valid video geometry and paint count increasing 33 -> 396 before windowed restore; decoding/drawing continues, so composition/surface handling remains the working hypothesis. The presenter now replaces only its QOpenGLWidget after a fullscreen state change and 150 ms of stable layout, retaining the frame lease, cursor and presentation counters. Decoder/session/transport are untouched. Tests perform two cycles and confirm four actual surface rebuilds, retained synthetic colors in all five phases and unchanged parent handle; normal and additional fractional scale plus CPU fallback pass. Production build passes. Real-peer acceptance remains pending; none of the earlier fullscreen attempts was accepted.


Fullscreen surface rebuild also rejected by user. Removed that unsuccessful rebuild/state-delay code. Linux fullscreen now uses bitmap presentation from hardware-decoded frames instead of QOpenGLWidget composition; entering fullscreen destroys the native GPU presenter and materializes the retained latest frame immediately, so static peers need not send a new frame. Incoming surfaces continue hardware decoding and are materialized for TImage. Returning to windowed mode rebuilds the presenter and submits the retained latest frame. The last display frame is cleared on session reset/destruction. Codec/transport are unchanged; fullscreen adds CPU readback/copy cost. This is a rendering compatibility path, not a claim that native GPU fullscreen is fixed. Two-cycle tests explicitly assert bitmap fullscreen and active GPU windowed return, verify synthetic visible colors (200/80/21 bitmap, 201/80/22 GPU), and pass at normal/fractional scaling plus offscreen fallback. Production build passes; real-peer fullscreen verification pending.


Bitmap fullscreen attempt also rejected. User clarified the entire fullscreen window is black, including toolbar/tab; the prior video-specific diagnosis was unsupported. Removed the bitmap fullscreen override and retained-frame workaround, restoring GPU presentation in all modes. Linux now hides the viewer before changing fullscreen state and shows it afterward, remapping the whole Wayland toplevel; windowed return preserves prior visibility so session cleanup cannot reopen a hidden viewer. The synthetic test now creates an application main-form owner and validates render colors across two cycles. It still does not reproduce the reported black window. An extra assertion of actual owner minimization failed on GNOME's test fixture and was removed; the fixture must not be described as verifying the minimized-owner condition. Build and normal/fractional/CPU synthetic rendering tests pass; actual fullscreen defect remains unresolved pending this remap trial.


Whole-window remapping regressed actual session reuse: user reported immediate black on new session, requiring Alt+F4. Removed remapping. ClearVideo now explicitly clears both LCL and native Qt fullscreen state even if the internal fullscreen flag is already false, and prevents saving fullscreen as a normal restoration state. Added a regression forcing a hidden native fullscreen state before starting another session; the new windowed session has normal native state and correct synthetic colors.

Added opt-in diagnostic environment variable LETSASSIST_LINUX_CPU_PRESENTATION=1, checked before constructing any QOpenGLWidget. This differs from the rejected fullscreen-only bitmap test, whose toplevel had already used OpenGL. Normal production behavior remains GPU when the variable is absent. Hardware decoding remains active. Local native Wayland tests in this clean raster mode pass two fullscreen/windowed cycles and the stale-state/new-session check. The application is launched temporarily in clean raster diagnostic mode for actual-peer isolation. Fullscreen remains unresolved; no local test is claimed to reproduce the actual black window.


### 2026-11-07 — Authoritative GNOME fullscreen resolution

User confirmed fullscreen displays all content when the app starts without ever constructing QOpenGLWidget. This isolates the failure to the Qt5/OpenGL presentation path in the actual GNOME environment; it does not establish a vendor-level root cause. GNOME now defaults to bitmap presentation from the start in both windowed and fullscreen modes, retaining VAAPI hardware decoding and H.264/HEVC negotiation. KDE retains direct VAAPI/EGL presentation. The cost is CPU frame readback/copy on GNOME. The normal startup no longer needs the temporary CPU diagnostic environment variable. LETSASSIST_LINUX_GPU_PRESENTATION=1 is an explicit diagnostic override for GNOME; it is not recommended as a workaround.

Removed ineffective remapping, fullscreen-only bitmap and GPU-surface replacement attempts. Retained explicit native fullscreen reset on session clear to prevent stale fullscreen state in subsequent sessions. Native Wayland GUI tests pass for the default GNOME compatibility path and the KDE GPU policy, including two mode cycles, rendered synthetic colors, stale-state/new-session recovery and cleanup. Four native GPU/cursor-alpha tests pass. README updated to describe the current window/menu behavior and GNOME presentation limitation. Actual user fullscreen success is confirmed for the equivalent CPU-from-start path; underlying OpenGL fullscreen remains unresolved and is bypassed on GNOME.


### 2026-11-07 — Research-backed unified GL experiment

Web research found a close 86Box Qt5/Wayland/Intel fullscreen report (https://github.com/86Box/86Box/issues/3512), including correct grabs despite a black display, and Qt5 source documentation recommending compatible/global surface formats and describing the QOpenGLWindow alternative (https://github.com/qt/qtbase/blob/5.15/src/widgets/kernel/qopenglwidget.cpp). Neither proves the exact cause in LetsAssist.

A new LinuxQtGlStartup unit precedes Interfaces because Lazarus constructs QApplication during unit initialization. Opt-in LETSASSIST_LINUX_UNIFIED_GL=1 invokes the native initializer before QApplication, enabling AA_ShareOpenGLContexts and a global GLES2 format with an 8-bit alpha buffer. The native presenter uses that same default format. Normal startup is unchanged and GNOME still defaults to the accepted compatibility path. Tests with explicit GNOME GPU override pass normal/fractional rendered-color cycles and stale-state/session reuse, and the unmodified GNOME compatibility policy also passes. Actual GPU fullscreen acceptance is pending. A runtime snapshot of the accepted compatibility build is retained at artifacts/linux-x86_64/review/stable-gnome-bin-20261107. The app is temporarily launched with both unified-GL and GPU diagnostic overrides for a real-peer test.


### 2026-11-07 — Native GL presentation prototype

Actual-peer testing rejected unified GLES/shared contexts (fullscreen still showed only the pointer). Default GNOME compatibility mode remains accepted and unchanged. Implemented the documented alternative as an opt-in native QOpenGLWindow inside a widget container, sharing the existing VAAPI/EGL shader/lease/cursor renderer through a templated host. The native host is implemented in letsassist_native_gl_host.h. It is created on first show, requests GLES2/alpha8 before embedding, and configures an outside-surface input region so input goes to the ordinary Qt controls. Native video clears transparent rectangles for toolbar, collapse tab and session monitor; the GUI passes their local bounds to the presenter.

LETSASSIST_LINUX_NATIVE_GL_WINDOW=1 configures AA_ForceRasterWidgets before QApplication through LinuxQtGlStartup. Combined with the explicit GNOME GPU override, this keeps the main widget window raster based while the video has its own native GL surface. Normal launch still uses the accepted GNOME bitmap path. Native rendering uses current EGL buffer dimensions for viewport/scissor scaling. The native watchdog does not mistake a non-exposed/occluded surface for renderer failure. Test-only readback renders and reads the same current back buffer without a second platform makeCurrent; EGL buffer size may temporarily differ from logical window size during Wayland resize.

Local tests verify raster parent and transparent input region, correct source colors, alpha holes over controls and underlying raster toolbar pixels, normal/fractional two-cycle fullscreen/windowed transitions, stale-state/new-session reset, and cleanup. The four native codec/cursor-alpha/geometry configurations pass; legacy renderer and default GNOME compatibility GUI regressions also pass. No local test is claimed to reproduce the actual compositor black window. Actual-peer verification of native video, overlays and input is pending. The stable runtime snapshot remains available; the native renderer is not the default.


### 2026-11-08 — Direct native video child

User rejected the window-container prototype: raster controls were visible in both modes but native video was black. Session counters showed only one presented frame followed by replacements. Removed QWindowContainer from the experimental host and parented the QOpenGLWindow directly to the actual raster toplevel QWindow. Geometry maps the video host into root-local coordinates and is refreshed even when the video rectangle itself is unchanged. QPointer guards surface lifetime if Qt destroys the parent first; a lost surface triggers fallback.

Added a continuous-frame regression which submits 60 synthetic hardware frames and requires at least 50 natural presentations without snapshot/readback forcing paint, in windowed mode and each fullscreen cycle. Direct-root normal and fractional tests present all 60 frames in each phase; codec/cursor native tests and default GNOME compatibility regression pass. One fractional run overlapped another fullscreen test and failed presentation count while occluded; isolated rerun passes. This does not prove compositor-visible real-peer video. Native mode remains opt-in; default GNOME compatibility and the preserved stable runtime remain unchanged. Real-peer acceptance is pending.


### 2026-11-08 — Native GNOME GPU accepted

User confirmed real-peer video and controls visible in windowed and fullscreen modes with the direct-root native surface. Session logs confirm VAAPI/EGL presentation progressing to 269 frames (7 replaced), rather than the stalled one-frame container prototype. Promoted native GL startup to the GNOME default, with pre-QApplication raster widgets and native renderer selection recorded by the native initializer. KDE keeps its existing renderer. Explicit CPU presentation remains available and retains hardware decoding; LETSASSIST_LINUX_NATIVE_GL_WINDOW=0 disables automatic native startup for diagnostics. Uniform GL startup remains an explicit diagnostic alternative. The normal no-override GNOME GUI test passes continuous frames, fullscreen cycles and subsequent windowed session. User acceptance covers visible video/controls in both modes; broader input/reconnection acceptance for this renderer is not newly claimed. README updated.


### 2026-11-08 — Internet/NetBird real-peer acceptance

User confirmed Internet/NetBird connections succeed with Linux as both assisted and assistant. The initial outgoing failure was caused by missing NetBird configuration on the Linux assistant: no PAT/setup key was stored, so the existing LAN fallback selected the remote private LAN address. After configuring the assistant, the user confirmed a successful Internet/NetBird connection. No transport fix was required. This confirms real connection establishment in both roles; it does not separately validate every proxy/PAC configuration or the complete desktop/file/clipboard feature matrix over Internet.


### 2026-11-08 — Linux viewer overlay appearance

Requested macOS-like session monitor and popup menu appearance. Monitor retains the shared #202020 background and matches Cocoa whole-panel opacity 195/255. Native GNOME GL attenuates premultiplied video color/alpha inside the monitor rectangle to reveal the raster panel underneath at that opacity, without desktop readback. Toolbar/tab alpha holes take precedence. Legacy Qt GL and CPU presentation use a graphics opacity effect. Menus use theme-aware light/dark colors, alpha 235/255 and rounded selection/borders; macOS native blur/material is not reproduced. Nested menus inherit the same styling and refresh theme on opening.

The Linux viewer explicitly chooses the move cursor over the local monitor; replicated remote cursor semantics remain unchanged. Drag motion updates the native overlay rectangle immediately. Fixed a same-control ClientToParent conversion when monitor forwarding already uses PanelVideo coordinates. Styling is deferred until first frame to avoid premature Qt handle creation interfering with focus. Callback library stays resident for the lifetime of Qt menu objects.

Synthetic native GPU tests confirm monitor video alpha 60/255 with premultiplied red 47 for a red-201 source, opaque toolbar cutouts and fullscreen continuity. The viewer input regression verifies the move cursor, monitor forwarding, local dragging and authenticated input. CPU compatibility and native codec/cursor regressions pass. Real visual acceptance of monitor/menu appearance is pending.


### 2026-11-08 — Overlay interaction and recreated popup correction

User accepted monitor transparency but rejected move-cursor feedback and popup appearance, and requested remote single/double clicks through the local monitor. Lazarus TPopupMenu.PopUp destroys/recreates its native handle after OnPopup, so styling the original QMenu was ineffective. A viewer-scoped Qt popup event filter now styles actual newly polished/shown menus and submenus; background alpha is 195/255. Existing monitor transparency is unchanged.

Monitor hover is tracked with actual enter/leave/move events and selects SizeAll on the native Wayland QWindow, avoiding only updating cached LCL cursor properties. Linux left gestures remain pending until release: stationary gestures emit remote down/up at the original position with modifiers, including the second double-click pair; motion beyond Mouse.DragThreshold moves only the local monitor. Focus loss/control revocation cancels pending clicks. Other mouse buttons use the regular remote input path.

Tests assert native window cursor shape, remote single/double-click pairs, cancellation, and absence of remote input during local dragging. A real Qt popup test opens/recreates menus twice, checks translucent style on the new handles, and closes its own nested popup loop through a Qt timer without injecting desktop input. GPU frame/monitor-alpha/fullscreen/reconnect tests pass. The synthetic main-form fixture now keeps the viewer independent: minimizing its artificial owner could occlude the viewer and suppress native frame callbacks; the test does not claim to verify actual application-owner minimization. Real application minimization had been separately accepted by the user. Visual and real click-through acceptance of this follow-up remains pending.


### 2026-11-08 — Peer monitor click parity and Qt cursor override

User confirmed Linux-assistant monitor/menu/click behavior except the visible move cursor. macOS-assistant click-through was absent. Extended the accepted stationary-click versus local-drag classification to the shared macOS POSIX viewer and Windows viewer. Click coordinates use the image's local origin on POSIX and the video panel on Windows, preserving each platform's existing normalization/authenticated input path. Focus loss, closing and control revocation cancel pending gestures. Added platform-specific click/double-click/drag regression cases for execution on macOS and Windows; these cannot be compiled or run on this Linux host.

Linux now owns one Qt application cursor override while the physical pointer hovers the monitor, in addition to setting the native window cursor. Leaving, deactivating or destroying the viewer releases that override. The Linux regression checks both actual native cursor shape and presence/removal of the Qt override, plus existing click and drag behavior. Linux build and input regression pass; visible cursor acceptance remains pending. Monitor opacity and accepted menu styling are unchanged.

A focused peer patch is available at artifacts/linux-x86_64/review/session-monitor-click-through-macos-windows.patch. It contains only the peer monitor gestures and their tests, rather than the unrelated Linux renderer changes, and applies cleanly to current main. Rebuilding macOS/Windows assistants is required; updating only Linux assisted cannot change their local monitor event handling.


### 2026-11-08 — Explicit Linux monitor move glyph

User rejected the theme SizeAll cursor even with a Qt override: the visible pointer stayed an arrow. Replaced the theme-dependent cursor with an explicit antialiased four-arrow pixmap, white fill/dark outline, transparent background, central hotspot and device-pixel-ratio-aware rendering. Both native QWindow and Qt override use this pixmap. Theme lookup is no longer needed for this cursor. This is another presentation attempt, not an established diagnosis of the rejected theme cursor. Linux input tests assert Qt BitmapCursor for both native and override paths and confirm override cleanup, clicks and dragging. Real visible-glyph acceptance remains pending. Peer click-through patch is unchanged.


User acceptance (2026-11-08): the explicit Linux monitor move glyph is now visibly displayed correctly as a cross. Linux-assistant monitor transparency, recreated popup/submenu appearance and stationary click/double-click forwarding were confirmed earlier. The latest reply confirms the cross shape; it does not separately confirm pointer restoration on leave. macOS/Windows click-through changes remain prepared for peer rebuild and real verification.


### 2026-11-08 — Version 0.7.0

Updated the shared semantic version (numeric and string constants) and Linux runtime README to 0.7.0, rebuilt the production Linux application and reopened it with the normal profile. The ALPN includes the exact application version; communicating peers must also be rebuilt/updated to 0.7.0. Historical test records retain their original version numbers.

Validation: all 32 Linux core suites pass; 9 GNOME helper tests, Notify keyboard/pointer fixtures, desktop/file/wallpaper adapters and native GPU viewer tests with popup recreation, monitor alpha, fullscreen and subsequent-session cleanup pass. The KScreen/Plasma fixture runner explicitly selects KDE rather than inheriting GNOME from the host. Existing Linux cursor/input tests passed earlier for the unchanged final input code. macOS/Windows gesture tests are prepared but require their platform toolchains. Vendored libproxy PAC source retains upstream whitespace and licensing unchanged.


### 2026-11-09 — Assisted-screen status border

Implemented a 3-logical-pixel red (#FF0000) active / green (#00B400) suspended border, matching existing Windows/macOS colors and thickness. It is hidden for view-only/non-ready/assistant roles and removed on cleanup. LinuxSessionIndicator owns the border lifecycle and uses the authorized portal monitor's logical geometry. KDE uses a transparent fullscreen native Qt window with input/focus disabled; receiver setup adds a separate exact-title KWin exclusion rule. GNOME Shell 51 uses a dedicated local extension and persistent session-bus connection. Top chrome is input-transparent and does not track/hide with fullscreen windows. The extension matches monitor geometry, restricts concurrent ownership, and clears on owner loss, disable or monitor changes. The client refreshes every two seconds; unavailable-extension retries are bounded. GNOME capture exclusion is not established; the border may appear in the shared video.

Production app/native builds pass. Synthetic Qt tests assert red/green edges, transparent center, passive input flags and cleanup; mocked GJS tests assert state changes, monitor matching, ownership and sender-loss cleanup. These do not prove real compositor visibility. The extension was installed per-user following explicit user authorization, but GNOME's enable command reports it undiscovered in the current session. Logout/login is required before activation and real session testing. No logout was performed. KDE real desktop validation remains pending.


GNOME activation follow-up (2026-11-09): after the user logged out/in, gnome-extensions enable succeeded. The extension reports Enabled: Yes / State: ACTIVE; the exported SessionBorder1 Show/Hide D-Bus interface is available and the installed extension matches the prepared source. The production app was launched with the normal profile. Real active/suspended/disconnect border verification remains pending.


GNOME portal recovery (2026-11-09): real receiver attempts aborted before CreateSession because the desktop portal advertised AvailableDeviceTypes=0 and AvailableSourceTypes=0. Journal showed the frontend started before graphical-session.target and the GNOME backend initially failed its dependency. The backend later advertised both capabilities as 7 while the frontend retained zeros. Restarting only xdg-desktop-portal.service restored both frontend values to 7. No portal permission was bypassed and no portal session/input/capture was started by this recovery. The application was reopened; user consent-dialog and border-state verification remain pending.


User follow-up (2026-11-09): portal consent and connectivity are restored. The GNOME border was visible in the remote video and the user explicitly rejected that behavior, requesting KDE-only support. Disabled and removed the owned GNOME extension and removed its client/service, installer, tests and packaging integration. GNOME no longer constructs a border; the native API also rejects its former GNOME option. KDE border remains with the exact-title KWin capture-exclusion rule applied before first display. Synthetic border tests pass, including absence of the GNOME path; real KDE validation remains pending.


KDE portal recovery (2026-11-09): after switching desktop, frontend ScreenCast/RemoteDesktop capabilities were both zero and plasma-xdg-desktop-portal-kde.service was inactive. The user systemd environment already correctly identified KDE/Plasma. Starting the KDE backend and restarting only xdg-desktop-portal restored both frontend properties to 7. No permanent systemd/configuration change or consent bypass was made. Application reopened; actual consent-dialog and KDE border validation remain pending.


KDE border input follow-up (2026-11-09): user confirmed the red border but reported no remote control or local banner response. The Qt transparent-input window flag alone is not treated as sufficient. The native Wayland QWindow now receives an explicitly outside-surface input mask before and after showing fullscreen, following the same input-region technique used by native video. Synthetic tests assert a nonempty native mask with no intersection with the surface, as well as the existing rendering and passive flags. Offscreen tests cannot validate compositor event delivery; real control/banner verification remains pending.


KDE fullscreen border withdrawn (2026-11-09): user reported local desktop input blocked too. No LetsAssist process remained when inspected. Removed the fullscreen-window approach entirely and removed its obsolete owned KWin rule. Border now consists of four separate 3-logical-pixel edge windows, each positioned/excluded by an exact-title KWin rule. No application surface covers the desktop center. Revised synthetic tests verify exactly four thin, non-fullscreen windows, no central coverage, expected total edge area, red/green rendering and cleanup. Build passes; actual local/remote input and banner behavior remain unverified for the revised design.


User acceptance (2026-11-09): with the four-edge KDE implementation, local mouse and remote control both work. A physical click on the banner updates its text and correctly alternates the border between red and green. This confirms input/banner/state behavior; the reply does not separately confirm absence of the border in the assistant video or fullscreen stacking. GNOME border remains removed as requested.


KDE banner palette alignment (2026-11-09): Windows SESSION_INDICATOR_BACKGROUND and macOS indicator_background both specify RGB(255,244,194) with black text. Linux now uses the same #FFF4C2 background and black label text; the label background stays transparent. Banner geometry, input behavior and red/green screen edges are unchanged. Visual acceptance pending.


User acceptance (2026-11-09): KDE banner background/text colors are confirmed satisfactory. Production rebuild completed successfully before that visual check. The user requested commit and push of the pending KDE border and banner changes.
