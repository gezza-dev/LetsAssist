#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/proxy" "$out/logs" "$out/bin"
scripts/build-macos-netbird.sh
scripts/build-macos-http.sh
export LETSASSIST_NETBIRD_LIBRARY="$out/bin/libLetsAssistNetBird.dylib"
for test in ProxySettingsTests ProxyPreferenceTests MacProxyTransportTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/common -Fusrc/session -Fusrc/platform/macos \
    -FU"$out/units/proxy" -o"$out/bin/$test" "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
done
fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/letsassist-proxy-preferences.XXXXXX")"
trap 'rm -rf "$fixture_dir"' EXIT
"$out/bin/ProxySettingsTests"
"$out/bin/ProxyPreferenceTests" "$fixture_dir"
python3 tests/mac_proxy_fixture.py "$out/bin/MacProxyTransportTests" "$out/http-runtime/libletsassist_http.dylib"
cd native/netbird
go test github.com/netbirdio/netbird/util/letsassistproxy
go test . -run 'TestActualNetBirdProxyDialers|TestProxyTLS' -count=1
