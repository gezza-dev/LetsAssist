#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/http" "$out/logs" "$out/bin"
scripts/build-macos-http.sh
"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/platform/macos -Fusrc/session -Fusrc/common \
  -FU"$out/units/http" -o"$out/bin/MacHttpTransportTests" tests/MacHttpTransportTests.lpr \
  > "$out/logs/http-build.log" 2>&1
python3 tests/mac_http_fixture.py "$out/bin/MacHttpTransportTests" \
  "$out/http-runtime/libletsassist_http.dylib"

# Public smoke tests are opt-in: empty subscriptions, no identity or publication.
if [[ "${1:-}" == --public ]]; then
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/platform/macos -Fusrc/session -Fusrc/common \
    -FU"$out/units/http" -o"$out/bin/MacPublicTransportProbe" tests/MacPublicTransportProbe.lpr \
    > "$out/logs/public-http-build.log" 2>&1
  "$out/bin/MacPublicTransportProbe" "$out/http-runtime/libletsassist_http.dylib" wss://nos.lol
  "$out/bin/MacPublicTransportProbe" "$out/http-runtime/libletsassist_http.dylib" ntfy
fi
