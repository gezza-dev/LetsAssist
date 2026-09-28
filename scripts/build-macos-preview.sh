#!/usr/bin/env bash
# Build the native Cocoa application (or an explicitly selected test bundle).
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  echo 'Native macOS ARM64 is required.' >&2; exit 1;
}
python3 "$project_root/scripts/sign-macos-bundle.py" --check
lazbuild_bin="${LAZBUILD:-$(command -v lazbuild)}"
out="$project_root/artifacts/macos-arm64/gui"
mkdir -p "$out"
"$project_root/scripts/build-macos-msquic.sh"
"$project_root/scripts/build-macos-capture.sh"
"$project_root/scripts/build-macos-network.sh"
"$project_root/scripts/build-macos-settings.sh"
"$lazbuild_bin" --ws=cocoa --cpu=aarch64 --os=darwin src/gui/macos/LetsAssistMac.lpi
bundle_root="${LETSASSIST_MACOS_OUTPUT:-$HOME/Developer/Builds/LetsAssist/macos-arm64}"
python3 - "$bundle_root" <<'PY'
from pathlib import Path
import os,plistlib,re,shutil,subprocess,sys
root=Path.cwd();out=root/'artifacts/macos-arm64/gui'
bundle=Path(sys.argv[1]).resolve()/'LetsAssist.app';macos=bundle/'Contents/MacOS';macos.mkdir(parents=True,exist_ok=True)
# Preserve the identity of an already validated bundle, including one promoted
# from a test directory. Changing it would discard continuity of privacy consent.
bundle_id=os.environ.get('LETSASSIST_MACOS_BUNDLE_ID')
if not bundle_id and (bundle/'Contents/Info.plist').exists():
    with (bundle/'Contents/Info.plist').open('rb') as f:
        bundle_id=plistlib.load(f).get('CFBundleIdentifier')
if not bundle_id: bundle_id='org.letsassist.LetsAssist'
exe=macos/'LetsAssist'
if exe.is_symlink(): exe.unlink()
shutil.copy2(out/'LetsAssist',exe)
frameworks=bundle/'Contents/Frameworks';frameworks.mkdir(exist_ok=True)
for source,name in [(root/'artifacts/macos-arm64/bin/libLetsAssistNetBird.dylib','libLetsAssistNetBird.dylib'),
                        (Path(os.environ.get('LETSASSIST_MSQUIC_LIBRARY',str(root/'artifacts/macos-arm64/msquic-macos-build/bin/Release/libmsquic.dylib'))),'libmsquic.dylib'),
                    (root/'native/crypto/target/release/libletsassist_crypto.dylib','libletsassist_crypto.dylib')]:
    target=frameworks/name
    shutil.copy2(source,target)
    subprocess.run(['install_name_tool','-id','@rpath/'+name,str(target)],check=True)
for source in list((root/'artifacts/macos-arm64/video-runtime').glob('*.dylib')) + list((root/'artifacts/macos-arm64/network-runtime').glob('*.dylib')) + list((root/'artifacts/macos-arm64/http-runtime').glob('*.dylib')) + list((root/'artifacts/macos-arm64/settings-runtime').glob('*.dylib')) + list((root/'artifacts/macos-arm64/capture-runtime').glob('*.dylib')) + [root/'artifacts/macos-arm64/vault-runtime/libletsassist_user_vault.dylib']:
    shutil.copy2(source,frameworks/source.name)
version=re.search(r"LETSASSIST_VERSION = '([^']+)'",(root/'src/common/LetsAssistVersion.pas').read_text()).group(1)
info={'CFBundleDevelopmentRegion':'en','CFBundleExecutable':'LetsAssist',
      'CFBundleIdentifier':bundle_id,'CFBundleName':'LetsAssist',
      'CFBundlePackageType':'APPL','CFBundleVersion':version,
      'CFBundleShortVersionString':version,'LSMinimumSystemVersion':'11.0',
      'NSHighResolutionCapable':True, 'NSLocalNetworkUsageDescription':'Find and connect to LetsAssist computers by ID on your local network.'}
# Do not advertise compatibility below the actual native library deployment targets.
minimum=(11,0)
for library in (bundle/'Contents/Frameworks').glob('*.dylib'):
    load_commands=subprocess.check_output(['otool','-l',str(library)],text=True)
    for value in re.findall(r'\bminos\s+([0-9.]+)',load_commands):
        minimum=max(minimum,tuple(map(int,value.split('.'))))
info['LSMinimumSystemVersion']='.'.join(map(str,minimum))
with (bundle/'Contents/Info.plist').open('wb') as f: plistlib.dump(info,f)
# Finder metadata added by file providers prevents signing a generated bundle.
for path in [bundle, *bundle.rglob('*')]:
    for attribute in ('com.apple.FinderInfo', 'com.apple.ResourceFork'):
        if subprocess.run(['xattr', '-p', attribute, str(path)], capture_output=True).returncode == 0:
            subprocess.run(['xattr', '-d', attribute, str(path)], check=True)
PY
python3 "$project_root/scripts/sign-macos-bundle.py" "$bundle_root/LetsAssist.app"
# Refresh the application record after changing a test bundle identifier at an
# existing path. TCC's Settings UI resolves that record when granting access.
# Registration does not grant or reset any privacy permission.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$bundle_root/LetsAssist.app"
file "$bundle_root/LetsAssist.app/Contents/MacOS/LetsAssist"
printf 'Built local preview: %s/LetsAssist.app\n' "$bundle_root"
