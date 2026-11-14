#!/usr/bin/env bash
# Build the native macOS Go + Fyne application bundle.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
python3 "$project_root/scripts/sign-macos-bundle.py" --check
out="$LETSASSIST_MACOS_ARTIFACTS/gui"
mkdir -p "$out"

"$project_root/scripts/build-macos-crypto.sh"
"$project_root/scripts/build-macos-user-vault.sh"
"$project_root/scripts/build-macos-video.sh"

CGO_ENABLED=1 GOOS=darwin GOARCH="$LETSASSIST_MACOS_GOARCH" \
  CC="clang -arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=13.0" \
  CGO_CFLAGS="-mmacosx-version-min=13.0" \
  CGO_LDFLAGS="-arch $LETSASSIST_MACOS_ARCH -mmacosx-version-min=13.0" \
  go build -trimpath -ldflags="-s -w -extldflags=-Wl,-rpath,@executable_path/../Frameworks" -o "$out/LetsAssist" ./cmd/letsassist

bundle_root="${LETSASSIST_MACOS_OUTPUT:-${LETSASSIST_UNIVERSAL_BUILD_ROOT:-$HOME/Developer/Builds/LetsAssist}/macos-$LETSASSIST_MACOS_ARCH}"
python3 - "$bundle_root" <<'PY'
from pathlib import Path
import os,plistlib,re,shutil,subprocess,sys
root=Path.cwd();out=Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'gui'
bundle=Path(sys.argv[1]).resolve()/'LetsAssist.app'
if bundle.exists():
    bundle_id=None
    if (bundle/'Contents/Info.plist').exists():
        with (bundle/'Contents/Info.plist').open('rb') as f:
            bundle_id=plistlib.load(f).get('CFBundleIdentifier')
    shutil.rmtree(bundle)
else:
    bundle_id=None
macos=bundle/'Contents/MacOS';macos.mkdir(parents=True,exist_ok=True)
bundle_id=os.environ.get('LETSASSIST_MACOS_BUNDLE_ID') or bundle_id or 'org.letsassist.LetsAssist.compatibility'
shutil.copy2(out/'LetsAssist',macos/'LetsAssist')

licenses=bundle/'Contents/Resources/Licenses'
licenses.mkdir(parents=True,exist_ok=True)
for license_file in (root/'licenses/tailcat').glob('*.txt'):
    shutil.copyfile(license_file,licenses/license_file.name)

frameworks=bundle/'Contents/Frameworks';frameworks.mkdir(exist_ok=True)
artifacts=Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])
for source in list((artifacts/'video-runtime').glob('*.dylib')) + [artifacts/'vault-runtime/libletsassist_user_vault.dylib']:
    shutil.copy2(source,frameworks/source.name)

version=re.search(r'Version\s*=\s*"([^"]+)"',(root/'internal/version/version.go').read_text()).group(1)
info={'CFBundleDevelopmentRegion':'en','CFBundleAllowMixedLocalizations':True,
      'CFBundleExecutable':'LetsAssist',
      'CFBundleIdentifier':bundle_id,'CFBundleName':'LetsAssist',
      'CFBundlePackageType':'APPL','CFBundleVersion':version,
      'CFBundleSupportedPlatforms':['MacOSX'],
      'CFBundleShortVersionString':version,'LSMinimumSystemVersion':'13.0',
      'NSHighResolutionCapable':True,
      'NSLocalNetworkUsageDescription':'Find and connect to LetsAssist computers by ID on your local network.'}
with (bundle/'Contents/Info.plist').open('wb') as f: plistlib.dump(info,f)
for path in [bundle, *bundle.rglob('*')]:
    for attribute in ('com.apple.FinderInfo', 'com.apple.ResourceFork'):
        if subprocess.run(['xattr', '-p', attribute, str(path)], capture_output=True).returncode == 0:
            subprocess.run(['xattr', '-d', attribute, str(path)], check=True)
PY
python3 "$project_root/scripts/install-macos-app-icon.py" "$bundle_root/LetsAssist.app"
python3 "$project_root/scripts/sign-macos-bundle.py" "$bundle_root/LetsAssist.app"
python3 "$project_root/scripts/audit-macos-bundle.py" "$bundle_root/LetsAssist.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$bundle_root/LetsAssist.app" 2>/dev/null || true
file "$bundle_root/LetsAssist.app/Contents/MacOS/LetsAssist"
printf 'Built local preview: %s/LetsAssist.app\n' "$bundle_root"
