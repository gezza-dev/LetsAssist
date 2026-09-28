#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/artifacts/macos-arm64"
mkdir -p "$out/bin" "$out/logs" "$out/secure-vault-diagnosis"
scripts/build-macos-user-vault.sh
xcrun swiftc -O -warnings-as-errors -D LETSASSIST_TEST_ACCESS -target arm64-apple-macosx14.0 -emit-library \
  native/macos/letsassist_user_vault.swift -o "$out/secure-vault-diagnosis/libletsassist_legacy_fixture.dylib"
mkdir -p "$out/units/settings-coordination"
"${FPC:-/usr/local/bin/fpc}" -B -Fusrc/common -FU"$out/units/settings-coordination" \
  -o"$out/bin/MacSettingsCoordinationTests" tests/MacSettingsCoordinationTests.lpr \
  > "$out/logs/settings-coordination-build.log" 2>&1
python3 tests/MacUserVaultTests.py
clang -Wall -Wextra -Werror -framework Security -framework CoreFoundation \
  -L"$out/vault-runtime" -lletsassist_user_vault -Wl,-rpath,"$out/vault-runtime" \
  tests/MacUserVaultMigrationTests.c -o "$out/bin/MacUserVaultMigrationTests"
"$out/bin/MacUserVaultMigrationTests"
mkdir -p "$out/secure-vault-diagnosis"
python3 - <<'PY'
from pathlib import Path
source=Path('native/netbird/proxy-overlay/credentials_darwin.go').read_text()
preamble=source.split('/*',1)[1].split('*/',1)[0]
preamble='\n'.join(line for line in preamble.splitlines() if not line.startswith('#cgo '))
Path('artifacts/macos-arm64/secure-vault-diagnosis/proxy-preamble.h').write_text(preamble)
PY
clang -Wall -Wextra -Werror -framework Security -framework CoreFoundation \
  tests/MacProxyVaultMigrationTests.c -o "$out/bin/MacProxyVaultMigrationTests"
"$out/bin/MacProxyVaultMigrationTests"
