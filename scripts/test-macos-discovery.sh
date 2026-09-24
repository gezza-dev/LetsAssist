#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/discovery" "$out/logs"
# Runtime is prepared by the preview build. Do not replace a loaded dylib here.
for test in LanDiscoveryTests LanIdentityTests MacNetworkTests MacLanDiscoveryProbe MacDialRetryTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/common -Fusrc/session -Fusrc/security \
    -Fusrc/platform/macos -FU"$out/units/discovery" -o"$out/bin/$test" \
    "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
done
"$out/bin/MacDialRetryTests"
"$out/bin/LanDiscoveryTests"
"$out/bin/LanIdentityTests" "$out/Frameworks/libletsassist_crypto.dylib"
"$out/bin/MacNetworkTests" "$out/Frameworks"
# Optional real Windows peer: provide its 12-digit ID as the first argument.
if [[ $# -gt 0 ]]; then "$out/bin/MacLanDiscoveryProbe" "$out/Frameworks" "$1"; fi
