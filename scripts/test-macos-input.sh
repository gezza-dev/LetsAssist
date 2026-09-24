#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/input" "$out/bin" "$out/logs"
for test in IdentityDialTests MacRemoteInputTests MacRemoteInputSessionTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/common -Fusrc/protocol -Fusrc/session -Fusrc/security \
    -Fusrc/transport/msquic -Fusrc/platform/macos -Fusrc/video -Fusrc/input -Fusrc/capture \
    -FU"$out/units/input" -o"$out/bin/$test" "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
done
"$out/bin/IdentityDialTests"
"$out/bin/MacRemoteInputTests"
umask 077
identity_dir="$(mktemp -d "$out/input-identity.XXXXXX")"
trap 'rm -rf "$identity_dir"' EXIT
"$out/bin/MacRemoteInputSessionTests" "$out/Frameworks" "$identity_dir" "${LETSASSIST_TEST_PORT:-45994}"

"${LAZBUILD:-lazbuild}" --ws=cocoa \
  tests/MacVideoFormInputTests.lpi > "$out/logs/input-form-build.log" 2>&1
"$out/bin/MacVideoFormInputTests"
