# Local macOS QUIC diagnostics

This optional build instruments only the Darwin UDP datapath of the pinned
MsQuic 2.5.8 source. Both normal and diagnostic builds include the Darwin EPIPE
adaptation described below. Instrumentation does not change connection timeouts,
retry policy, TLS, authentication or GUI resources. Do not distribute this
diagnostic bundle as a release.

Build from the repository root, with the existing native dependencies prepared:

```sh
scripts/build-macos-quic-diagnostics.sh
LETSASSIST_MSQUIC_LIBRARY="$PWD/artifacts/macos-arm64/msquic-diagnostic-build/bin/Release/libmsquic.dylib" \
LETSASSIST_MACOS_OUTPUT="$HOME/Developer/Builds/LetsAssist/macos-arm64-diagnostics" \
LAZBUILD=/path/to/lazbuild scripts/build-macos-preview.sh
```

The build script copies the pinned source to an ignored diagnostic directory,
applies the same EPIPE adaptation plus metadata instrumentation there, and uses
a separate build directory. The upstream source and reference library remain
unchanged. Normal previews use the adapted library without instrumentation.

Close other LetsAssist instances before opening this bundle, which uses the
same application identity, settings and Keychain items. The diagnostic log is
created automatically in `~/Library/Application Support/LetsAssist/Logs/`:
`LetsAssist-quic-network-YYYYMMDD-HHMMSS-PID.log`. Correlate it with the
application log and packet capture from the same attempt.

Records contain local wall time, monotonic milliseconds, socket serial and file
descriptor, syscall result/errno, byte count, local/peer/destination endpoints
and any explicit socket interface binding. A binding of `0/default` does not
identify the actual egress interface; use the packet capture for that.
Only the first 16 successful sends/receives per socket and errors are recorded,
with a total limit of 4096 records per process. Restart the diagnostic app to
start a fresh log. Files are created exclusively with mode 0600 and flushed
after each record. No packet payload, certificate, password or key is logged.
The added file I/O can affect timing, so disappearance of an intermittent issue
under instrumentation alone is not evidence that it has been fixed.

To reproduce a delay before password entry, avoid a series of rapid cancellations:
Windows counts incomplete authentication and can pause listening for up to
60 seconds. Allow at least 65 seconds after cancellation before the next trial,
or complete authentication normally.

Validation:

```sh
clang -Wall -Wextra -Werror tests/MacQuicDiagnosticsTests.c -o artifacts/macos-arm64/bin/MacQuicDiagnosticsTests
LETSASSIST_QUIC_DIAGNOSTIC_LOG="$PWD/artifacts/macos-arm64/diagnostic-test-$(date +%s).log" \
  artifacts/macos-arm64/bin/MacQuicDiagnosticsTests
LETSASSIST_MSQUIC_LIBRARY="$PWD/artifacts/macos-arm64/msquic-diagnostic-build/bin/Release/libmsquic.dylib" \
  scripts/test-macos-session.sh
```

The syscall fixture checks real loopback I/O, error preservation and private
permissions; its log must contain the error and limit marker, but not the
fixture payload. Session tests cover success, authentication and binding
rejection, persistent identity, queued delivery and cancellation with the
instrumented library. No Windows changes are required for this diagnostic build.

## Darwin EPIPE recovery

`prepare-macos-msquic.py` checks the locked upstream revision and a clean checkout,
then prepares an isolated source copy. In `datapath_kqueue.c` it adds `EPIPE` to
send errors reported through the existing `UdpHandlers.Unreachable` callback.
MsQuic's existing core queues/accepts that event only while the receive key is
still Initial and only for the matching remote address. Established sessions
are not closed by this event. Windows sources/builds are unaffected.

This addresses the observed ten-second wait when every send on the initial Mac
UDP socket failed locally with EPIPE. The OS reason for invalidating that socket
is not established. It does not assert that all connection delays have this cause.

The application already permits one new connection before password entry, after
300 ms. With the new notification it can replace the failed socket immediately
after that delay instead of waiting ten seconds. No new retries, timeout changes,
authentication bypass or GUI controls are introduced.

Normal builds (including the Lazarus after-build command) now prepare
`artifacts/macos-arm64/msquic-macos-build/bin/Release/libmsquic.dylib` through
`scripts/build-macos-msquic.sh`. The pinned unmodified reference remains under
`msquic-build`; it is no longer the default preview runtime. The explicit
`LETSASSIST_MSQUIC_LIBRARY` override is for tests/diagnostic bundles only.

Run `scripts/test-macos-quic-epipe.sh` after building the native dependencies.
A separate test-only dyld interposer injects errors exclusively into UDP sends
to its loopback test port. Cases exercise the actual MsQuic library, queued
session controller and existing retry policy: broken first socket until close,
both attempts broken (no third attempt), cancellation, temporary EAGAIN, and
EPIPE after authenticated session establishment. The recovered connection must
complete real authentication; no credentials from the installation are used.
The interposer is never included in an application bundle. Full session/security
regressions remain available through `scripts/test-macos-session.sh`.

Local fault injection establishes deterministic recovery. On 25 September 2026
the user confirmed that the initial Windows–Mac LAN trials no longer showed the
long delay before the password dialog, and authorized promoting the fixes to
the standard 0.5.5 Mac build. This is validation of these changes, not a claim of
complete feature parity for the port. The standard build omits UDP instrumentation;
the separate diagnostic build remains available for investigating future issues.
