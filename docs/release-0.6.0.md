# LetsAssist 0.6.0 — Universal candidate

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

This remains a candidate, signed with the existing local development identity.
Windows compilation/regression and physical Mac–Windows/Intel validation are
required before promotion; see [macos-universal-validation.md](macos-universal-validation.md).
The validated `macos-apple-silicon` branch and its application remain unchanged.
