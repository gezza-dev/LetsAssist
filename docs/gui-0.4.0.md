# LetsAssist 0.4.0 — validated Lazarus GUI

Promotes GUI integration 7, approved by the user, onto the 0.3.236 engine.
The main source tree contains a single GUI implementation. The separate preview
and integration worktree remains a local historical snapshot, not a dependency.

Open `src/gui/LetsAssist.lpi` in Lazarus. Select MainForm and press F12 to open
Home. To inspect Settings, bring SettingsPanel to the front and set
SettingsPages.PageIndex to 0 (General), 1 (Network), or 2 (Diagnostics). Restore
HomePanel to the front before saving. Do not toggle visibility to navigate the
designer: Lazarus can display controls whose runtime Visible property is false.
All forms use standard LCL widgets; no custom design-time package is required.

The release includes editable recent remote IDs, centered DPI-scaled fields,
listening port configuration, clearer US English captions, stable Network status
beside Save, monitor-relative remote window sizing, and F11 as the fullscreen
shortcut. The remote window appears directly at its final dimensions when the
first video supplies its aspect ratio. Home stays available while waiting.
Windowed sizing preserves aspect and reserves 10% of usable height above/below.
Manual resizing and fullscreen return retain the chosen size.

Network, authentication, capture, codecs, diagnostics transport and native session
indicator remain the validated 0.3.236 implementation. The release version is now
0.4.0 everywhere through LetsAssistVersion; ALPN therefore requires both peers
running 0.4.0. The runtime DLLs remain the eight validated binaries.

## Build and verification

- `scripts/build-app.ps1`: main executable, viewer tests and FormLayoutTests.lpi.
- `scripts/test-app.ps1`: isolated GUI settings tests, viewer behavior, real
  startup, certificate reuse and clean shutdown. GUI fixtures do not start peers.
- `scripts/build-core.ps1` then `scripts/test-core.ps1`: protocol/version,
  authenticated sessions, addresses, configuration and diagnostic transfer.
- `scripts/package-release.ps1 -ReuseValidatedCodec`: standard ZIP and portable
  executable, refreshing artifacts/bin. This option requires validated codec
  build artifacts already present locally.

The layout suite includes design-time Home visibility, bindings, credential/port
persistence, 100/150/300% scaling, password/log geometry, Network footer stability,
checkbox spacing, initial viewer size, F11, fullscreen return and reconnection.
The viewer suite carries forward the original behavior checks with the approved
first-video opening and F11 expectations. Test-only MainForm access is enabled
only in FormLayoutTests.lpi, with a separate unit-output directory.

Release artifacts include sources/licenses and exclude private handoff files,
local test journals and user data. Existing 0.3.236 and GUI integration packages
remain available locally for rollback. Native Linux/macOS builds are not validated.
