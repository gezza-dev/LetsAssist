#!/usr/bin/env bash
# Lazarus after-build step: prepare its development executable and bundle.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
project_root="$(cd "$(dirname "$0")/.." && pwd)"
"$project_root/scripts/build-macos-crypto.sh"
"$project_root/scripts/build-macos-msquic.sh"
"$project_root/scripts/build-macos-video.sh"
"$project_root/scripts/build-macos-network.sh"
"$project_root/scripts/build-macos-http.sh"
"$project_root/scripts/build-macos-settings.sh"
"$project_root/scripts/build-macos-capture.sh"
"$project_root/scripts/build-macos-netbird.sh"
python3 - "$project_root" <<'PY'
from pathlib import Path
import os,plistlib,re,shutil,subprocess,sys
root=Path(sys.argv[1]); out=Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])
bundle=out/'gui/LetsAssist.app'; contents=bundle/'Contents'
(contents/'MacOS').mkdir(parents=True,exist_ok=True)
exe=contents/'MacOS/LetsAssist'
if exe.is_symlink(): exe.unlink()
shutil.copy2(out/'gui/LetsAssist',exe)
for destination in (out/'Frameworks',contents/'Frameworks'):
    destination.mkdir(parents=True,exist_ok=True)
    # A diagnostic dependency version must not coexist with stale FFmpeg libs.
    for pattern in ('libavcodec.*.dylib','libavutil.*.dylib','libswscale.*.dylib'):
        incoming={p.name for p in (out/'video-runtime').glob(pattern)}
        for old in destination.glob(pattern):
            if old.name not in incoming:old.unlink()
    for source,name in [(out/'bin/libLetsAssistNetBird.dylib','libLetsAssistNetBird.dylib'),
                        (Path(os.environ.get('LETSASSIST_MSQUIC_LIBRARY',str(out/'msquic-macos-build/bin/Release/libmsquic.dylib'))),'libmsquic.dylib'),
                        (Path(os.environ['LETSASSIST_MACOS_ARTIFACTS'])/'bin/libletsassist_crypto.dylib','libletsassist_crypto.dylib'),
                        (out/'vault-runtime/libletsassist_user_vault.dylib','libletsassist_user_vault.dylib')]:
        target=destination/name
        shutil.copy2(source,target)
        subprocess.run(['install_name_tool','-id','@rpath/'+name,str(target)],check=True)
        subprocess.run(['codesign','--force','--sign','-',str(target)],check=True)
    for source in list((out/'video-runtime').glob('*.dylib')) + list((out/'network-runtime').glob('*.dylib')) + list((out/'http-runtime').glob('*.dylib')) + list((out/'settings-runtime').glob('*.dylib')) + list((out/'capture-runtime').glob('*.dylib')):
        shutil.copy2(source,destination/source.name)
version=re.search(r"LETSASSIST_VERSION = '([^']+)'",(root/'src/common/LetsAssistVersion.pas').read_text()).group(1)
info={'CFBundleAllowMixedLocalizations':True,'CFBundleExecutable':'LetsAssist','CFBundleIdentifier':'org.letsassist.LetsAssist.development',
      'CFBundleName':'LetsAssist','CFBundlePackageType':'APPL','CFBundleVersion':version,
      'CFBundleSupportedPlatforms':['MacOSX'],
      'CFBundleShortVersionString':version,'LSMinimumSystemVersion':'12.3','NSHighResolutionCapable':True, 'NSLocalNetworkUsageDescription':'Find and connect to LetsAssist computers by ID on your local network.'}
with (contents/'Info.plist').open('wb') as f: plistlib.dump(info,f)
# An old locally signed build must not leave a stale bundle signature behind.
if (contents/'_CodeSignature').exists(): shutil.rmtree(contents/'_CodeSignature')
print('Prepared Lazarus macOS development runtime.')
PY
python3 "$project_root/scripts/install-macos-app-icon.py" "$LETSASSIST_MACOS_ARTIFACTS/gui/LetsAssist.app"
python3 "$project_root/scripts/audit-macos-bundle.py" --unsigned "$LETSASSIST_MACOS_ARTIFACTS/gui/LetsAssist.app"
