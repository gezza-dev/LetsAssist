#!/usr/bin/env bash
# Requires the native ARM64 dependency builds documented in the local handoff.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  echo 'This script requires native macOS ARM64.' >&2; exit 1;
}
fpc_bin="${FPC:-$(command -v fpc)}"
[[ "$($fpc_bin -iTP)" == aarch64 && "$($fpc_bin -iTO)" == darwin ]] || {
  echo 'FPC must target aarch64-darwin.' >&2; exit 1;
}
out="$project_root/artifacts/macos-arm64"
msquic_source="$out/msquic-source"
msquic_library="$out/msquic-macos-build/bin/Release/libmsquic.dylib"
crypto_library="$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
[[ "$(git -C "$msquic_source" rev-parse HEAD)" == bf10e4a60dd03c471343623eccd35b4ea671937f ]] || {
  echo 'MsQuic source differs from the pinned 2.5.8 revision.' >&2; exit 1;
}
for library in "$crypto_library" "$msquic_library" "$out/bin/libLetsAssistNetBird.dylib"; do
  [[ -f "$library" ]] || { echo "Missing native dependency: $library" >&2; exit 1; }
  file -L "$library" | grep -q arm64 || { echo "Not ARM64: $library" >&2; exit 1; }
done
mkdir -p "$out/units/bindings" "$out/logs"
cp "$crypto_library" "$out/bin/"
for test in CryptoPascalTests NetBirdBridgeTests MsQuicAbiTests MsQuicPlatformAbiProbe; do
  "$fpc_bin" -B -Fu"$project_root/src/security" -Fu"$project_root/src/platform/netbird" \
    -Fu"$project_root/src/transport/msquic" -FU"$out/units/bindings" \
    -o"$out/bin/$test" "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
done
"$out/bin/CryptoPascalTests" > "$out/logs/pascal-crypto-test.log" 2>&1
# No setup key arguments: never enroll or start an overlay in this test.
"$out/bin/NetBirdBridgeTests" > "$out/logs/pascal-netbird-test.log" 2>&1
"$out/bin/MsQuicAbiTests" "$msquic_library" > "$out/logs/pascal-msquic-test.log" 2>&1
clang -I "$msquic_source/src/inc" tests/MsQuicPlatformAbiProbe.c -o "$out/bin/MsQuicPlatformAbiProbeC"
"$out/bin/MsQuicPlatformAbiProbeC" > "$out/logs/msquic-platform-c.txt"
"$out/bin/MsQuicPlatformAbiProbe" > "$out/logs/msquic-platform-pascal.txt"
diff -u "$out/logs/msquic-platform-c.txt" "$out/logs/msquic-platform-pascal.txt"
printf 'PASS: Pascal crypto, NetBird runtime, MsQuic runtime and C/Pascal platform ABI.\n'
