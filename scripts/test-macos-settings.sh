#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/settings" "$out/bin" "$out/logs"
scripts/build-macos-settings.sh
"${FPC:-/usr/local/bin/fpc}" -B -Fusrc/platform/macos \
  -FU"$out/units/settings" -o"$out/bin/MacNetBirdSettingsTests" tests/MacNetBirdSettingsTests.lpr \
  > "$out/logs/settings-tests-build.log" 2>&1
"$out/bin/MacNetBirdSettingsTests" "$out/settings-runtime/libletsassist_settings.dylib"
"${FPC:-/usr/local/bin/fpc}" -B -Fusrc/common \
  -FU"$out/units/settings" -o"$out/bin/MacRecentTargetsSettingsTests" \
  tests/MacRecentTargetsSettingsTests.lpr \
  > "$out/logs/recent-targets-build.log" 2>&1
"$out/bin/MacRecentTargetsSettingsTests"
