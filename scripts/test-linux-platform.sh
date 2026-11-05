#!/usr/bin/env bash
# Offline/local fixtures; no real keyring reads or desktop permissions.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
python3 tests/test_linux_network.py "$out/bin/libletsassist_network.so"
python3 tests/test_linux_capture_lifecycle.py "$out/bin/libletsassist_capture.so"
bash scripts/test-linux-eis.sh --sanitize
bash scripts/test-linux-secret-service.sh --sanitize
bash scripts/test-linux-notify-keyboard.sh --sanitize
for test in MacNetworkTests MacNetBirdSettingsTests MacSessionControllerTests MacDecodedFrameOwnershipTests MacEncoderRestartTests MacHttpTransportTests; do
  mkdir -p "$out/units/$test" "$out/logs"
  flags=(-B -gl -FU"$out/units/$test" -FE"$out/bin")
  for dir in common capture input protocol security session video transport/msquic platform/linux platform/macos; do flags+=(-Fu"src/$dir"); done
  fpc "${flags[@]}" "tests/$test.lpr" >"$out/logs/$test-build.log" 2>&1
done
"$out/bin/MacNetworkTests" "$out/bin"
DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent-letsassist-test-bus \
  "$out/bin/MacNetBirdSettingsTests" "$out/bin/libletsassist_settings.so"
umask 077
identity=$(mktemp -d "$out/platform-identity.XXXXXX")
trap 'rm -rf "$identity"' EXIT
"$out/bin/MacSessionControllerTests" "$out/bin" "$identity" "${LETSASSIST_TEST_PORT:-45992}"
"$out/bin/MacDecodedFrameOwnershipTests"
"$out/bin/MacEncoderRestartTests" "$out/bin"
python3 tests/mac_http_fixture.py "$out/bin/MacHttpTransportTests" "$out/bin/libLetsAssistNetBird.so"
(
  cd native/netbird
  go test -mod=readonly -race -run '^TestNativeHTTP|^TestNativeWebSocket' -count=1 .
  go test -mod=readonly github.com/netbirdio/netbird/util/letsassistproxy
)
