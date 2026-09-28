#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/macos-arm64"
mkdir -p "$out/bin" "$out/logs"
scripts/build-macos-user-vault.sh
clang -Wall -Wextra -Werror -framework Security -framework CoreFoundation \
  -L"$out/vault-runtime" -lletsassist_user_vault -Wl,-rpath,"$out/vault-runtime" \
  tests/MacSigningStoreTests.c -o "$out/bin/MacSigningStoreTests"
"$out/bin/MacSigningStoreTests"
# Native cryptography tests substitute a fixture key: no production Keychain access.
cp native/netbird/proxy-overlay/*.go artifacts/netbird-proxy-source/util/letsassistproxy/
(cd native/netbird && go test github.com/netbirdio/netbird/util/letsassistproxy)
for name in MacLazySettingsTests MacPasswordFieldTests; do
 "${LAZBUILD:-$(command -v lazbuild)}" --ws=cocoa --cpu=aarch64 --os=darwin \
  "tests/$name.lpi" > "$out/logs/lazy-secrets-$name-build.log" 2>&1
 "$out/bin/$name" > "$out/logs/lazy-secrets-$name-tests.log" 2>&1
 cat "$out/logs/lazy-secrets-$name-tests.log"
done
