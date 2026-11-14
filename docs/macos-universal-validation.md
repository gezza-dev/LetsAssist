# Universal validation — 0.6.0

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
Signing uses the existing local development certificate; this is not a
notarized public release.

## User validation and promotion — 6 October 2026

The user validated adaptive-rate Phases 1, 2-r1, 3-r2 and 4-r1, including the
critical physical Intel assisted role, both codecs and role reversal across
the phase sequence. Initial static quality, resize cursors and the native
Remote ID list corrections are validated. The exact Phase 4-r1 Universal
bundle was promoted on explicit request; no rebuild was performed during
promotion. This does not claim that every older phase's defects were accepted.

The final local GUI checks cover both architectures (Intel via Rosetta),
twelve popup configurations at 96/192/288 DPI, twenty-four native open/Escape
cycles, matching width at the first visible window update, restored arrow
through the real tracking loop, unchanged list typography and editable text.
The separate fixture assertion for vertical popup margins on Rosetta/288 DPI
still needs investigation; it is not a failed physical validation claim.

## Remaining Windows and cross-platform checks

Windows compilation and regression tests have not been executed on this Mac.
Build Windows from the same commit rather than treating the old validated 0.5.5
binary as validation of the new shared policy or codec negotiation.
Both peers must run 0.6.0: the existing QUIC ALPN includes the application version,
so a 0.5.5 peer cannot connect to this version.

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

Physical MacBook tests on macOS 12.7.6 have been validated through the phase
sequence. Recheck Keychain without Secure Enclave, permission persistence and
reconnect behavior when credentials, signing or packaging change. Execution
on exactly macOS 12.3 has not been certified merely by the deployment target.
Monitor changes, portrait displays, Spaces and sleep/wake need the corresponding
physical/manual checks where hardware is available.

The Phase 5 LAN sequence remains pending: both roles and codecs, 20 seconds
of motion immediately after connection, 15 seconds idle, 20 seconds resumed
motion and five reconnects. Inspect progressive startup, justified bitrate
reductions, stale replacement, stable capture pacing, capture/output latency,
static refinement and measured payload versus target.

`macos-apple-universal` is the user-authorized macOS reference. The earlier
`macos-apple-silicon` branch remains unchanged; promotion does not merge main.
