#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/public-dial" "$out/logs" "$out/bin"
for test in NostrRelaySettingsTests NetBirdApiTests NetBirdProvisionTests OverlayNetworkTests OverlaySessionTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/session -Fusrc/common -Fusrc/security -Fusrc/platform/netbird \
    -FU"$out/units/public-dial" -o"$out/bin/$test" "tests/$test.lpr" \
    > "$out/logs/$test-build.log" 2>&1
  "$out/bin/$test"
done
for test in AdmissionTests AdmissionSessionTests ReceiverRendezvousTests; do
  "${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/session -Fusrc/common -Fusrc/security -Fusrc/protocol \
    -FU"$out/units/public-dial" -o"$out/bin/$test" "tests/$test.lpr" \
    > "$out/logs/$test-build.log" 2>&1
  "$out/bin/$test" "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
done
"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/platform/macos -Fusrc/session \
  -Fusrc/common -Fusrc/security -Fusrc/protocol -Futests \
  -FU"$out/units/public-dial" -o"$out/bin/MacPublicDialTests" tests/MacPublicDialTests.lpr \
  > "$out/logs/public-dial-build.log" 2>&1
"$out/bin/MacPublicDialTests" "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
"${FPC:-/usr/local/bin/fpc}" -B -gl -Fusrc/session -Fusrc/common -Fusrc/security \
  -Fusrc/protocol -Fusrc/platform/netbird -Futests \
  -FU"$out/units/public-dial" -o"$out/bin/PublicReceiverTests" tests/PublicReceiverTests.lpr \
  > "$out/logs/public-receiver-tests-build.log" 2>&1
"$out/bin/PublicReceiverTests" "$project_root/native/crypto/target/release/libletsassist_crypto.dylib"
if [[ "${1:-}" == --native ]]; then
  scripts/build-macos-http.sh
  python3 tests/mac_public_relay_fixture.py "$out/bin/MacPublicDialTests" \
    "$project_root/native/crypto/target/release/libletsassist_crypto.dylib" \
    "$out/http-runtime/libletsassist_http.dylib"
fi
