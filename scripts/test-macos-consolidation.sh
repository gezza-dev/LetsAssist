#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/macos-arm64"
mkdir -p "$out/units/consolidation" "$out/bin" "$out/logs"
for name in ConnectionStartTests SessionLifecycleTests InternetBootstrapTests InternetSessionCleanupTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/gui -Fusrc/session -Fusrc/common -Fusrc/protocol \
    -Fusrc/security -Fusrc/platform/netbird -Fusrc/video -Fusrc/input \
    -FU"$out/units/consolidation" -o"$out/bin/$name" "tests/$name.lpr" \
    > "$out/logs/consolidation-$name-build.log" 2>&1
  "$out/bin/$name" > "$out/logs/consolidation-$name-tests.log" 2>&1
  cat "$out/logs/consolidation-$name-tests.log"
done

"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/gui -Fusrc/session -Fusrc/common -Fusrc/protocol \
  -Fusrc/security -Fusrc/platform/netbird -Futests -FU"$out/units/consolidation" \
  -o"$out/bin/InternetSessionPolicyTests" tests/InternetSessionPolicyTests.lpr \
  > "$out/logs/consolidation-InternetSessionPolicyTests-build.log" 2>&1
"$out/bin/InternetSessionPolicyTests" native/crypto/target/release/libletsassist_crypto.dylib \
  > "$out/logs/consolidation-InternetSessionPolicyTests-tests.log" 2>&1
LETSASSIST_HTTP_PROXY=http://127.0.0.1:3130 "$out/bin/InternetSessionPolicyTests" \
  native/crypto/target/release/libletsassist_crypto.dylib \
  > "$out/logs/consolidation-InternetSessionPolicyTests-proxy-tests.log" 2>&1
cat "$out/logs/consolidation-InternetSessionPolicyTests-tests.log" \
  "$out/logs/consolidation-InternetSessionPolicyTests-proxy-tests.log"

if [[ "${1:-}" == --gui ]]; then
  for name in PasswordEntryTests MacPasswordFieldTests MacVideoFormInputTests; do
    "${LAZBUILD:-$HOME/Developer/Toolchains/Lazarus-4.8/lazarus/lazbuild}" \
      --ws=cocoa --cpu=aarch64 "tests/$name.lpi" \
      > "$out/logs/consolidation-$name-build.log" 2>&1
    "$out/bin/$name" > "$out/logs/consolidation-$name-tests.log" 2>&1
    cat "$out/logs/consolidation-$name-tests.log"
  done
fi
