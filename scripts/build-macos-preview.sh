#!/usr/bin/env bash
# Build the native Cocoa application (or an explicitly selected test bundle).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
python3 "$project_root/scripts/sign-macos-bundle.py" --check
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
out="$LETSASSIST_MACOS_ARTIFACTS/gui"
mkdir -p "$out"
"$project_root/scripts/build-macos-msquic.sh"
"$project_root/scripts/build-macos-capture.sh"
"$project_root/scripts/build-macos-network.sh"
"$project_root/scripts/build-macos-settings.sh"
"$lazbuild_bin" --build-all --ws=cocoa --build-mode="$LETSASSIST_MACOS_BUILD_MODE" --cpu="$LETSASSIST_MACOS_CPU" --os=darwin src/gui/macos/LetsAssistMac.lpi
"$project_root/scripts/prepare-macos-runtime.sh"
bundle_root="${LETSASSIST_MACOS_OUTPUT:-${LETSASSIST_UNIVERSAL_BUILD_ROOT:-$HOME/Developer/Builds/LetsAssist}/macos-$LETSASSIST_MACOS_ARCH}"
python3 - "$bundle_root" <<'PY'
from pathlib import Path
import os,plistlib,re,shutil,subprocess,sys
root=Path.cwd();out=Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'gui'
bundle=Path(sys.argv[1]).resolve()/'LetsAssist.app';macos=bundle/'Contents/MacOS';macos.mkdir(parents=True,exist_ok=True)
# Preserve the identity of an already validated bundle, including one promoted
# from a test directory. Changing it would discard continuity of privacy consent.
bundle_id=os.environ.get('LETSASSIST_MACOS_BUNDLE_ID')
if not bundle_id and (bundle/'Contents/Info.plist').exists():
    with (bundle/'Contents/Info.plist').open('rb') as f:
        bundle_id=plistlib.load(f).get('CFBundleIdentifier')
if not bundle_id: bundle_id='org.letsassist.LetsAssist.compatibility'
exe=macos/'LetsAssist'
if exe.is_symlink(): exe.unlink()
shutil.copy2(out/'LetsAssist',exe)
frameworks=bundle/'Contents/Frameworks';frameworks.mkdir(exist_ok=True)
# Dependency major upgrades must not leave obsolete libraries in a rebuilt app.
for pattern in ('libavcodec.*.dylib','libavutil.*.dylib','libswscale.*.dylib'):
    incoming={p.name for p in (Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'video-runtime').glob(pattern)}
    for old in frameworks.glob(pattern):
        if old.name not in incoming: old.unlink()
for source,name in [(Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'bin/libLetsAssistNetBird.dylib','libLetsAssistNetBird.dylib'),
                        (Path(os.environ.get('LETSASSIST_MSQUIC_LIBRARY',str(Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'msquic-macos-build/bin/Release/libmsquic.dylib'))),'libmsquic.dylib'),
                    (Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'bin/libletsassist_crypto.dylib','libletsassist_crypto.dylib')]:
    target=frameworks/name
    shutil.copy2(source,target)
    subprocess.run(['install_name_tool','-id','@rpath/'+name,str(target)],check=True)
for source in list((Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'video-runtime').glob('*.dylib')) + list((Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'network-runtime').glob('*.dylib')) + list((Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'http-runtime').glob('*.dylib')) + list((Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'settings-runtime').glob('*.dylib')) + list((Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'capture-runtime').glob('*.dylib')) + [Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'vault-runtime/libletsassist_user_vault.dylib']:
    shutil.copy2(source,frameworks/source.name)
version=re.search(r"LETSASSIST_VERSION = '([^']+)'",(root/'src/common/LetsAssistVersion.pas').read_text()).group(1)
# Keep application strings in English, but let Foundation/Finder resources use
# the peer's preferred system language (for example localized Home folders).
info={'CFBundleDevelopmentRegion':'en','CFBundleAllowMixedLocalizations':True,
      'CFBundleExecutable':'LetsAssist',
      'CFBundleIdentifier':bundle_id,'CFBundleName':'LetsAssist',
      'CFBundlePackageType':'APPL','CFBundleVersion':version,
      'CFBundleSupportedPlatforms':['MacOSX'],
      'CFBundleShortVersionString':version,'LSMinimumSystemVersion':'12.3',
      'NSHighResolutionCapable':True, 'NSLocalNetworkUsageDescription':'Find and connect to LetsAssist computers by ID on your local network.'}
with (bundle/'Contents/Info.plist').open('wb') as f: plistlib.dump(info,f)
# Finder metadata added by file providers prevents signing a generated bundle.
for path in [bundle, *bundle.rglob('*')]:
    for attribute in ('com.apple.FinderInfo', 'com.apple.ResourceFork'):
        if subprocess.run(['xattr', '-p', attribute, str(path)], capture_output=True).returncode == 0:
            subprocess.run(['xattr', '-d', attribute, str(path)], check=True)
PY
python3 "$project_root/scripts/install-macos-app-icon.py" "$bundle_root/LetsAssist.app"
python3 "$project_root/scripts/sign-macos-bundle.py" "$bundle_root/LetsAssist.app"
python3 "$project_root/scripts/audit-macos-bundle.py" "$bundle_root/LetsAssist.app"
# Refresh the application record after changing a test bundle identifier at an
# existing path. TCC's Settings UI resolves that record when granting access.
# Registration does not grant or reset any privacy permission.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$bundle_root/LetsAssist.app"
file "$bundle_root/LetsAssist.app/Contents/MacOS/LetsAssist"
printf 'Built local preview: %s/LetsAssist.app\n' "$bundle_root"
