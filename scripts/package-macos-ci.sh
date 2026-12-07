#!/usr/bin/env bash
# Produce and verify the CI disk image without exposing signing credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${LETSASSIST_MACOS_SIGNING_IDENTITY:?Missing MACOS_SIGNING_IDENTITY}"
: "${MACOS_TEAM_ID:?Missing MACOS_TEAM_ID}"
[[ "$LETSASSIST_MACOS_SIGNING_IDENTITY" == 'Developer ID Application: '* ]]
[[ "$MACOS_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]
# The leading '=' tells codesign -R to compile a literal requirement.
requirement="=anchor apple generic and certificate leaf[subject.OU] = \"$MACOS_TEAM_ID\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
app="$LETSASSIST_UNIVERSAL_OUTPUT/LetsAssist.app"
distribution="$RUNNER_TEMP/distribution"
finder_layout="$PWD/scripts/assets/macos-dmg-layout.dsstore"

case "${1:-}" in
  sign)
    : "${MACOS_CERTIFICATE_P12_BASE64:?Missing MACOS_CERTIFICATE_P12_BASE64}"
    : "${MACOS_CERTIFICATE_PASSWORD:?Missing MACOS_CERTIFICATE_PASSWORD}"
    signing_dir="$(mktemp -d "$RUNNER_TEMP/letsassist-signing.XXXXXX")"
    keychain="$signing_dir/signing.keychain-db"
    cleanup_signing() {
      security delete-keychain "$keychain" >/dev/null 2>&1 || true
      rm -rf "$signing_dir"
    }
    trap cleanup_signing EXIT
    keychain_password="$(openssl rand -hex 32)"
    (umask 077; printf '%s' "$MACOS_CERTIFICATE_P12_BASE64" | base64 -D > "$signing_dir/certificate.p12")
    security create-keychain -p "$keychain_password" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$keychain_password" "$keychain"
    security import "$signing_dir/certificate.p12" -k "$keychain" \
      -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
    security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
    rm "$signing_dir/certificate.p12"
    unset MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD keychain_password

    LETSASSIST_MACOS_SIGNING_KEYCHAIN="$keychain" LETSASSIST_MACOS_DISTRIBUTION_SIGNING=1 \
      bash scripts/package-macos-universal.sh
    codesign --verify --deep --strict -R "$requirement" "$app"
    for library in "$app"/Contents/Frameworks/*.dylib; do
      codesign --verify --strict -R "$requirement" "$library"
    done

    version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
    stage="$RUNNER_TEMP/letsassist-dmg-content"
    mkdir -p "$stage" "$distribution"
    ditto "$app" "$stage/LetsAssist.app"
    ln -s /Applications "$stage/Applications"
    # Reuse the approved local Finder window and icon layout.
    cp "$finder_layout" "$stage/.DS_Store"
    dmg="$distribution/LetsAssist-$version-macOS-universal.dmg"
    hdiutil create -volname "LetsAssist $version" -fs HFS+ -format UDZO -srcfolder "$stage" "$dmg"

    LETSASSIST_MACOS_SIGNING_KEYCHAIN="$keychain" \
      python3 scripts/sign-macos-bundle.py --distribution --disk-image "$dmg"
    codesign --verify --strict -R "$requirement" "$dmg"
    ;;
  notarize)
    : "${MACOS_NOTARY_APPLE_ID:?Missing MACOS_NOTARY_APPLE_ID}"
    : "${MACOS_NOTARY_PASSWORD:?Missing MACOS_NOTARY_PASSWORD}"
    dmgs=("$distribution"/*.dmg)
    [[ ${#dmgs[@]} -eq 1 && -f "${dmgs[0]}" ]]
    dmg="${dmgs[0]}"
    report="$RUNNER_TEMP/letsassist-notarization.json"
    notary_args=(--apple-id "$MACOS_NOTARY_APPLE_ID" --team-id "$MACOS_TEAM_ID" --password "$MACOS_NOTARY_PASSWORD")
    submit_status=0
    xcrun notarytool submit "$dmg" "${notary_args[@]}" --wait --timeout 60m --output-format json > "$report" || submit_status=$?
    if ! python3 - "$report" <<'PY'
import json
import sys

with open(sys.argv[1]) as report:
    result = json.load(report)
print(f'Apple notarization: {result["status"]} ({result["id"]})')
sys.exit(0 if result["status"] == "Accepted" else 1)
PY
    then
      submission_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id", ""))' "$report" 2>/dev/null || true)"
      if [[ "$submission_id" =~ ^[a-fA-F0-9-]{36}$ ]]; then
        xcrun notarytool log "$submission_id" "${notary_args[@]}" || true
      fi
      exit 1
    fi
    [[ "$submit_status" -eq 0 ]]
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    codesign --verify --strict -R "$requirement" "$dmg"
    hdiutil verify "$dmg"
    mount="$(mktemp -d "$RUNNER_TEMP/letsassist-dmg.XXXXXX")"
    hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg"
    trap 'hdiutil detach "$mount"' EXIT
    [[ "$(readlink "$mount/Applications")" == /Applications ]]
    cmp "$finder_layout" "$mount/.DS_Store"
    LETSASSIST_MACOS_ARCH=universal python3 scripts/audit-macos-bundle.py "$mount/LetsAssist.app"
    codesign --verify --deep --strict -R "$requirement" "$mount/LetsAssist.app"
    (cd "$distribution" && shasum -a 256 "${dmg##*/}" > "${dmg##*/}.sha256")
    ;;
  *)
    echo 'Usage: package-macos-ci.sh sign|notarize' >&2
    exit 2
    ;;
esac
