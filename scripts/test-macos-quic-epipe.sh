#!/usr/bin/env bash
# Real MsQuic/queued-session integration with a test-only UDP sendmsg interposer.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
out="$root/artifacts/macos-arm64"
mkdir -p "$out/units/quic-epipe" "$out/bin" "$out/logs"
clang -dynamiclib -Wall -Wextra -Werror tests/MacQuicSendFault.c -o "$out/bin/libMacQuicSendFault.dylib"
"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/common -Fusrc/protocol -Fusrc/session \
  -Fusrc/security -Fusrc/transport/msquic -Fusrc/platform/macos -Fusrc/video \
  -Fusrc/input -Fusrc/capture -FU"$out/units/quic-epipe" -o"$out/bin/MacQuicEpipeTests" \
  tests/MacQuicEpipeTests.lpr > "$out/logs/MacQuicEpipeTests-build.log" 2>&1
umask 077
identity="$(mktemp -d "$out/epipe-identity.XXXXXX")"
trap 'rm -rf "$identity"' EXIT
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
  -keyout "$identity/cert.pem.key" -out "$identity/cert.pem" > "$out/logs/epipe-certificate.log" 2>&1
for scenario in once always cancel eagain established; do
  DYLD_INSERT_LIBRARIES="$out/bin/libMacQuicSendFault.dylib" \
    "$out/bin/MacQuicEpipeTests" \
    "${LETSASSIST_MSQUIC_LIBRARY:-$out/msquic-macos-build/bin/Release/libmsquic.dylib}" \
    "$identity/cert.pem" "$root/native/crypto/target/release/libletsassist_crypto.dylib" \
    "$out/bin/libMacQuicSendFault.dylib" "$scenario" > "$out/logs/quic-epipe-$scenario.log" 2>&1
  cat "$out/logs/quic-epipe-$scenario.log"
done
