#!/usr/bin/env bash
# Combine only the locally built/audited ARM64 and Intel candidates.
set -euo pipefail
cd "$(dirname "$0")/.."
base="${LETSASSIST_UNIVERSAL_BUILD_ROOT:-$HOME/Developer/Builds/LetsAssist}"
arm="$base/macos-arm64/LetsAssist.app"
intel="$base/macos-x86_64/LetsAssist.app"
out="${LETSASSIST_UNIVERSAL_OUTPUT:-$base/Universal}"
LETSASSIST_MACOS_ARCH=arm64 python3 scripts/audit-macos-bundle.py "$arm"
LETSASSIST_MACOS_ARCH=x86_64 python3 scripts/audit-macos-bundle.py "$intel"
python3 - "$arm" "$intel" "$out" <<'PY'
from pathlib import Path
import plistlib,shutil,subprocess,sys
arm,intel,out=map(Path,sys.argv[1:]);bundle=out/'LetsAssist.app'
info=plistlib.loads((arm/'Contents/Info.plist').read_bytes())
other=plistlib.loads((intel/'Contents/Info.plist').read_bytes())
if info!=other:raise SystemExit('Native bundle metadata differs; rebuild the same source/version')
files=lambda root:{p.relative_to(root) for p in root.rglob('*') if p.is_file() and '_CodeSignature' not in p.parts}
if files(arm)!=files(intel):raise SystemExit('Native bundle payload differs')
if bundle.exists():shutil.rmtree(bundle)
shutil.copytree(arm,bundle)
for relative in sorted(files(arm)):
 if relative.suffix!='.dylib' and relative!=Path('Contents/MacOS')/info['CFBundleExecutable']:
  if (arm/relative).read_bytes()!=(intel/relative).read_bytes():
   raise SystemExit('Native bundle resource differs: '+str(relative))
  continue
 subprocess.run(['lipo','-create',str(arm/relative),str(intel/relative),'-output',str(bundle/relative)],check=True)
PY
python3 scripts/sign-macos-bundle.py "$out/LetsAssist.app"
LETSASSIST_MACOS_ARCH=universal python3 scripts/audit-macos-bundle.py "$out/LetsAssist.app"
# Keep OS-managed relaunches pointed at the newly packaged application.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$out/LetsAssist.app"
printf 'Built universal candidate: %s/LetsAssist.app\n' "$out"
