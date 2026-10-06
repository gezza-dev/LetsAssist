#!/usr/bin/env bash
# Opt-in desktop capture regression. Requires an already authorized test bundle;
# never requests or resets TCC grants. Temporary window; counters only, no images.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
[[ $# -ge 1 && $# -le 2 && -f "$1/Contents/Info.plist" ]] || {
 echo "Usage: $0 /absolute/path/to/authorized/LetsAssist.app [both|h264|hevc]" >&2; exit 2;
}
case "${2:-both}" in
 both) codecs=(h264 hevc);;
 h264|hevc) codecs=("$2");;
 *) echo 'Select both, h264 or hevc.' >&2;exit 2;;
esac
bundle="$(cd "$1" && pwd)"
out="$LETSASSIST_MACOS_ARTIFACTS/capture-live-tests"
mkdir -p "$out/units" "$out/LetsAssist.app/Contents/MacOS"
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
"$lazbuild_bin" --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
 --opt="-WM12.3 -k-no_fixup_chains -k-no_objc_relative_method_lists -FU$out/units -o$out/MacCapturePipelineLiveTests" \
 tests/MacCapturePipelineLiveTests.lpi > "$out/build.log" 2>&1
cp "$out/MacCapturePipelineLiveTests" "$out/LetsAssist.app/Contents/MacOS/LetsAssist"
cp "$bundle/Contents/Info.plist" "$out/LetsAssist.app/Contents/Info.plist"
python3 scripts/sign-macos-bundle.py "$out/LetsAssist.app"
for codec in "${codecs[@]}";do
 "$out/LetsAssist.app/Contents/MacOS/LetsAssist" "$bundle/Contents/Frameworks" "$codec" \
  > "$out/$codec-tests.log" 2>&1
 printf 'PASS live ScreenCaptureKit + excluded indicator + async Surface pipeline: %s\n' "$codec"
done
