#!/usr/bin/env bash
# Lazarus after-build step: prepare its development executable and bundle.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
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
root=Path(sys.argv[1]); out=root/'artifacts/macos-arm64'
bundle=out/'gui/LetsAssist.app'; contents=bundle/'Contents'
(contents/'MacOS').mkdir(parents=True,exist_ok=True)
exe=contents/'MacOS/LetsAssist'
if exe.is_symlink(): exe.unlink()
shutil.copy2(out/'gui/LetsAssist',exe)
for destination in (out/'Frameworks',contents/'Frameworks'):
    destination.mkdir(parents=True,exist_ok=True)
    for source,name in [(out/'bin/libLetsAssistNetBird.dylib','libLetsAssistNetBird.dylib'),
                        (Path(os.environ.get('LETSASSIST_MSQUIC_LIBRARY',str(out/'msquic-macos-build/bin/Release/libmsquic.dylib'))),'libmsquic.dylib'),
                        (root/'native/crypto/target/release/libletsassist_crypto.dylib','libletsassist_crypto.dylib')]:
        shutil.copy2(source,destination/name)
    for source in list((out/'video-runtime').glob('*.dylib')) + list((out/'network-runtime').glob('*.dylib')) + list((out/'http-runtime').glob('*.dylib')) + list((out/'settings-runtime').glob('*.dylib')) + list((out/'capture-runtime').glob('*.dylib')):
        shutil.copy2(source,destination/source.name)
version=re.search(r"LETSASSIST_VERSION = '([^']+)'",(root/'src/common/LetsAssistVersion.pas').read_text()).group(1)
info={'CFBundleExecutable':'LetsAssist','CFBundleIdentifier':'org.letsassist.LetsAssist.development',
      'CFBundleName':'LetsAssist','CFBundlePackageType':'APPL','CFBundleVersion':version,
      'CFBundleShortVersionString':version,'LSMinimumSystemVersion':'11.0','NSHighResolutionCapable':True, 'NSLocalNetworkUsageDescription':'Find and connect to LetsAssist computers by ID on your local network.'}
# Do not advertise compatibility below the actual native library deployment targets.
minimum=(11,0)
for library in (bundle/'Contents/Frameworks').glob('*.dylib'):
    load_commands=subprocess.check_output(['otool','-l',str(library)],text=True)
    for value in re.findall(r'\bminos\s+([0-9.]+)',load_commands):
        minimum=max(minimum,tuple(map(int,value.split('.'))))
info['LSMinimumSystemVersion']='.'.join(map(str,minimum))
with (contents/'Info.plist').open('wb') as f: plistlib.dump(info,f)
# An old locally signed build must not leave a stale bundle signature behind.
if (contents/'_CodeSignature').exists(): shutil.rmtree(contents/'_CodeSignature')
print('Prepared Lazarus macOS development runtime.')
PY
