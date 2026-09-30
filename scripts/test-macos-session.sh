#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]
fpc_bin="${FPC:-/usr/local/bin/fpc}"
out="$project_root/artifacts/macos-arm64"
mkdir -p "$out/units/session" "$out/logs" "$out/bin"
for test in MsQuicSessionIntegrationTests MacCredentialTests MacSessionControllerTests; do
  "$fpc_bin" -B -gl -WM26.0 -k-no_fixup_chains -k-no_objc_relative_method_lists \
    -Fusrc/common -Fusrc/protocol -Fusrc/session -Fusrc/security \
    -Fusrc/transport/msquic -Fusrc/platform/macos -Fusrc/video -Fusrc/input -Fusrc/capture \
    -FU"$out/units/session" -o"$out/bin/$test" \
    "tests/$test.lpr" > "$out/logs/$test-build.log" 2>&1
done
cp "${LETSASSIST_MSQUIC_LIBRARY:-$out/msquic-macos-build/bin/Release/libmsquic.dylib}" "$out/bin/libmsquic.dylib"
cp native/crypto/target/release/libletsassist_crypto.dylib "$out/bin/"
# Temporary identity, never the user's installation credential.
umask 077
identity_dir="$(mktemp -d "$out/session-identity.XXXXXX")"
trap 'rm -rf "$identity_dir"' EXIT
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
  -keyout "$identity_dir/cert.pem.key" -out "$identity_dir/cert.pem" \
  > "$out/logs/session-certificate.log" 2>&1
fingerprint="$(/usr/bin/openssl x509 -in "$identity_dir/cert.pem" -outform DER | /usr/bin/openssl dgst -sha256 | awk '{print $NF}')"
"$out/bin/MacCredentialTests" "$identity_dir/cert.pem" "$fingerprint" \
  > "$out/logs/mac-credential-test.log" 2>&1
printf 'PASS: macOS certificate hashing and failed constructor cleanup\n'
for scenario in success auth-rejection consent-rejection binding-rejection; do
  set --
  [[ "$scenario" == success ]] || set -- "--expect-$scenario"
  "$out/bin/MsQuicSessionIntegrationTests" "$out/bin/libmsquic.dylib" \
    "$identity_dir/cert.pem" "${LETSASSIST_TEST_PORT:-45991}" 127.0.0.1 "$@" \
    > "$out/logs/session-$scenario.log" 2>&1
  printf 'PASS: macOS QUIC session %s\n' "$scenario"
done

"$out/bin/MacSessionControllerTests" "$out/bin" "$identity_dir/device" \
  "${LETSASSIST_TEST_PORT:-45991}" > "$out/logs/mac-session-controller.log" 2>&1
printf 'PASS: persistent identity, queued controller, capability limits and cancellation\n'
