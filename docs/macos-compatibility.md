# LetsAssist macOS 12.3 and later

Branch `macos-apple-universal` targets ARM64 and x86_64. The current version is 0.6.3.
The previous `macos-apple-silicon` branch is unchanged. The 0.6.2 Universal build
was validated; the new FFmpeg 9.0.2 upgrade still needs Windows compilation and
physical peer regression.

## Native build

The original Pascal forms and `.lfm` resources remain editable in Lazarus.
`src/gui/macos/LetsAssistMac.lpi` provides ARM64 and Intel build modes. Capture
uses ScreenCaptureKit (macOS 12.3+), retained NV12 surfaces and CoreGraphics input.
The viewer uses VideoToolbox decoding and Metal presentation on both CPU targets.
A CPU bitmap remains available for unavailable/incompatible GPU surfaces; it is
an error recovery path, not a selectable comparison mode.

Build prerequisites: Lazarus/FPC with Cocoa units for both target CPUs, clang and
macOS SDK, CMake, NASM, Go, Rust with `aarch64-apple-darwin` and
`x86_64-apple-darwin` targets, and Swift with Intel backward compatibility archives.
Command Line Tools installations containing ARM-only Swift archives need an
appropriate official Swift toolchain, selected with `LETSASSIST_SWIFTC`.

```sh
scripts/build-macos-preview.sh
LETSASSIST_MACOS_ARCH=x86_64 LETSASSIST_SWIFTC=/path/to/swiftc scripts/build-macos-preview.sh
```

The native intermediate bundles are written to
`~/Developer/Builds/LetsAssist/macos-<CPU>` by default;
`LETSASSIST_MACOS_OUTPUT` can override that destination. Artifacts remain in CPU-specific local
caches. FFmpeg 9.0.2 and libyuv are pinned; the VT adaptation verifies its source
anchors and prior patch hashes. No test feature flags are needed. Every bundled
Mach-O is audited for CPU, minimum macOS, dependency closure and test-only exports.
Local development signing uses the existing private configuration outside Git.
It is not Developer ID signing or notarization.

The universal package script combines the audited ARM64 and Intel bundles and
signs/audits the combined app. Both copies must contain the same version, bundle
identity and runtime set. The generated app contains both CPU slices; it does
not rely on Rosetta on an Intel Mac.

After rebuilding both native bundles, run `scripts/package-macos-universal.sh`.
The official Universal app is kept at
`~/Developer/Builds/LetsAssist/Universal/LetsAssist.app`, including subsequent
rebuilds. `LETSASSIST_UNIVERSAL_BUILD_ROOT` overrides the shared native build root;
`LETSASSIST_UNIVERSAL_OUTPUT` overrides the Universal destination for explicit
test packaging. The packaging script refreshes the application's LaunchServices
registration after signing and auditing the bundle.

## Platform adaptations

On macOS 14+ proxy routing uses the native Foundation configuration API. On
macOS 12/13 the existing authenticated loopback adapter supplies HTTP/HTTPS/SOCKS5
routing. Proxy/TLS credentials are not exposed to the origin, logs or bundles.

The credential vault uses Secure Enclave where available and the user Keychain
on Intel Macs without it. LAN identity stays in its protected local file and LAN
sessions do not read unused NetBird/proxy secrets. A future system service needs
its own credential context; this branch does not implement login-screen access.
Screen Recording, Accessibility and Full Disk Access remain OS-managed permissions.
A stable local code signing identity preserves development TCC continuity; changing
to a distribution identity can require a new grant.

## Validation

```sh
scripts/test-macos-universal-core.sh
scripts/test-macos-universal-native.sh
scripts/test-macos-universal-session.sh
scripts/test-macos-universal-gui.sh
```

Set `LETSASSIST_MACOS_ARCH=x86_64` for the Intel fixtures. Intel execution under
Rosetta checks code/ABI and rendering, not the physical Intel encoder or Monterey
runtime. Native ARM64 codec fixtures cover H.264/HEVC, 30/60 FPS, live rate changes,
metadata, ownership, idle output and reopening. Session fixtures use synthetic
images, temporary identities and loopback transport, never the user's desktop.
Windows compilation/regression and real Mac–Windows candidate sessions remain
mandatory before promotion, as do physical Intel/Monterey candidate checks.

External dependency licenses continue to apply. The software codec fallback adds
libx264 to the pinned macOS FFmpeg build, changing that FFmpeg runtime to
GPL version 2 or later; libyuv remains BSD. See [software codec recovery](macos-software-codecs.md). Public binary distribution requires the applicable notices/source offer;
local candidate packaging and publishing this source branch are not a public release.
