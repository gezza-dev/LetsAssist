#!/usr/bin/env bash
# Real QUIC, synthetic payloads, disposable certificate, loopback only.
set -euo pipefail
[[ $(uname -s) == Linux ]] || exit 1
cd "$(dirname "$0")/.."
out="$PWD/artifacts/linux-$(uname -m)"
mkdir -p "$out/bin" "$out/units/session" "$out/logs"
flags=(-B -gl -FU"$out/units/session" -FE"$out/bin")
for dir in common capture video session security protocol input transport/msquic; do flags+=(-Fu"src/$dir"); done
fpc "${flags[@]}" tests/MsQuicSessionIntegrationTests.lpr >"$out/logs/session-build.log" 2>&1
cc -I"$out/msquic-source/src/inc" tests/MsQuicPlatformAbiProbe.c -o "$out/bin/msquic-abi-c"
fpc "${flags[@]}" tests/MsQuicPlatformAbiProbe.lpr >"$out/logs/msquic-abi-build.log" 2>&1
"$out/bin/msquic-abi-c" >"$out/logs/msquic-abi-c.txt"
"$out/bin/MsQuicPlatformAbiProbe" >"$out/logs/msquic-abi-pascal.txt"
diff -u "$out/logs/msquic-abi-c.txt" "$out/logs/msquic-abi-pascal.txt"
umask 077
identity=$(mktemp -d "$out/test-identity.XXXXXX")
trap 'rm -rf "$identity"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
  -keyout "$identity/cert.pem.key" -out "$identity/cert.pem" >"$out/logs/session-certificate.log" 2>&1
for scenario in success auth-rejection consent-rejection binding-rejection; do
  args=(); [[ $scenario == success ]] || args+=("--expect-$scenario")
  timeout 90 "$out/bin/MsQuicSessionIntegrationTests" "$out/bin/libmsquic.so" \
    "$identity/cert.pem" "${LETSASSIST_TEST_PORT:-45991}" 127.0.0.1 "${args[@]}" \
    >"$out/logs/session-$scenario.log" 2>&1
  printf 'PASS QUIC %s\n' "$scenario"
done
python3 scripts/test-preauth-loss.py "$out/bin/MsQuicSessionIntegrationTests" \
  "$out/bin/libmsquic.so" "$identity/cert.pem" >"$out/logs/session-preauth-loss.log" 2>&1
echo 'PASS QUIC pre-authentication silent loss'
