# Universal candidate validation — 0.6.0

This branch consolidates the validated Metal viewer, native capture surfaces,
encoder callbacks and transport notifications. Previous phase launchers,
comparison switches and alternative experimental implementations are absent.
Required decoder/rendering recovery paths and synthetic regression fixtures remain.
The FPS/bitrate policy is documented in [macos-video-policy.md](macos-video-policy.md).

## Local checks

The following checks were executed on the Apple Silicon development Mac:

| Check | ARM64 | x86_64 under Rosetta |
| --- | --- | --- |
| Native application compilation, dependency audit and strict code signature | Passed | Passed |
| Shared policy, protocol, codec selection, capture, encoder and decoder suites | Passed | Passed |
| Synthetic Surface ownership and Metal colour/rendering fixtures | Passed | Passed |
| Native H.264/HEVC Surface encoding, 30/60 FPS, live bitrate, callbacks and reopening | Passed | Physical Intel required |
| Loopback authenticated sessions, five reconnects and final idle update | Passed, H.264/HEVC and live switching | Passed, H.264 |
| Original Lazarus forms, menu, input, file/diagnostic channels and Metal viewer | Passed | Passed |

The graphical fixtures cover 96/192/288 DPI, fullscreen/restore, toolbar overlays,
five resets with actual drawable presentation, and bitmap fallback followed by
GPU recovery. They run the Cocoa application loop and provide the same static
refresh traffic as a real idle session. Synthetic fixtures do not measure real
desktop fluidity or certify physical monitor changes.

The combined application and all bundled native libraries contain ARM64 and
x86_64 slices, declare macOS 12.3 as their minimum, and pass the runtime closure,
payload and signature audit. This checks build metadata, not execution on Monterey.
Signing uses the existing local development certificate; this is a local test
candidate, not a notarized public release.

## Required before promotion

Windows compilation and regression tests have not been executed on this Mac.
Build Windows from the same commit rather than treating the old validated 0.5.5
binary as validation of the new shared policy or codec negotiation.
Both peers must run 0.6.0: the existing QUIC ALPN includes the application version,
so a 0.5.5 peer cannot connect to this candidate.

```powershell
git fetch origin
git switch macos-apple-universal
git pull --ff-only origin macos-apple-universal
.\scripts\build-core.ps1
.\scripts\test-core.ps1
```

Build the Windows GUI using the repository's existing Windows build procedure.
Then test both directions of Mac–Windows sessions on LAN and Internet, Quality /
Balanced / Data saver, live codec switching, five immediate reconnects,
fullscreen/restore, mouse/keyboard, clipboard and file transfer. Check initial
and final static frames, readable text and rate growth/backoff under sustained
window dragging. Bitrate ceilings and FPS ceilings are not guaranteed rates.

Run the candidate on the physical Intel MacBook with macOS 12.7.6, including
H.264, optional HEVC, Keychain without Secure Enclave, permission persistence,
disconnect/reconnect and both assisted/assistant roles. Confirm behaviour on the
oldest supported macOS runtime before declaring macOS 12.3 runtime validation.
Monitor changes, portrait displays, Spaces and sleep/wake need the corresponding
physical/manual checks where hardware is available.

`macos-apple-silicon` and its validated application remain unchanged. This branch
becomes the macOS reference only after the user's explicit validation and promotion.
