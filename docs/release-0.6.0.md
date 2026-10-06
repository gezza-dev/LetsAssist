# LetsAssist 0.6.0 — macOS Universal

The `macos-apple-universal` branch consolidates the validated macOS video paths:
ScreenCaptureKit surfaces, asynchronous encoder callbacks, transport notifications
and the Metal viewer. ARM64 and x86_64 builds target macOS 12.3 and later.
The shared adaptive FPS/bitrate policy applies to LAN and Internet sessions;
see [macos-video-policy.md](macos-video-policy.md).

The remote toolbar retains its original symbols, colour and logical dimensions.
Its shared Lazarus image list now includes seven raster resolutions for DPI and
Retina displays. macOS bundles explicitly declare the MacOSX platform to avoid
incorrect iOS classification in System Information.

The application, protocol and QUIC ALPN version are 0.6.0. Both peers must use
0.6.0; the existing version-specific ALPN prevents sessions with 0.5.5.
Windows must be rebuilt from this branch for cross-platform tests.

The user validated the adaptive-rate corrections through Phase 4-r1 and
promoted that exact Universal build on 6 October 2026. The branch
`macos-apple-universal` now contains the macOS reference implementation:

- Five ScreenCaptureKit buffers prevent surface starvation while capture,
  refresh and the asynchronous encoder hold separate leases.
- Sparse HEVC frames reach the callback queue promptly; ARM requests Apple's
  low-latency encoder while preserving the validated Intel path and a fallback
  for rejected low-latency selection.
- Encoder pacing is separated from bitrate pressure, with capacity-aware
  recovery and a 6 Mbps initial target limited by the selected video profile.
- A bounded initial refinement train and faster healthy idle recovery restore
  readable static desktop pictures without waiting for mouse motion.
- Resize cursor snapshots work across the two macOS generations. The native
  Remote ID list has its correct width at opening and restores the arrow
  cursor while preserving the original Lazarus editor, font and alignment.

The bundle is signed with the existing local development identity. This
promotion does not create a notarized public release or a GitHub Release.
Windows compilation/regression and the final cross-platform Phase 5 tests
remain pending; see [macos-universal-validation.md](macos-universal-validation.md).
The earlier `macos-apple-silicon` source branch remains unchanged.

The validated permissions update respects the native Accessibility dialog:
when access is not yet granted, LetsAssist requests it without independently
opening System Settings before the user chooses an action. Already-authorized
Accessibility access still allows direct navigation; Screen Recording and
Full Disk Access retain their respective system settings destinations.
Permission routing tests pass on ARM64 and x86_64/Rosetta.

Run one installed macOS bundle for this application identity. Obsolete test
copies registered with LaunchServices can otherwise be selected by macOS
when it quits and reopens the application after a permission change.
