#!/usr/bin/env bash
# Original Lazarus forms, synthetic input/video and loopback transport.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/macos-build-environment.sh"
cd "$(dirname "$0")/.."
out="$LETSASSIST_MACOS_ARTIFACTS/universal-tests"
runtime="${LETSASSIST_MACOS_OUTPUT:-${LETSASSIST_UNIVERSAL_BUILD_ROOT:-$HOME/Developer/Builds/LetsAssist}/macos-$LETSASSIST_MACOS_ARCH}/LetsAssist.app/Contents/Frameworks"
mkdir -p "$out/tests" "$out/units/gui"
for name in MacTransportPumpTests ScreenResolutionMenuTests SessionCodecMenuTests MacRemoteInputSessionTests MacFileChannelTests MacDiagnosticChannelTests MacGpuVideoFormTests;do
 lazbuild --ws=cocoa --cpu="$LETSASSIST_MACOS_CPU" --os=darwin \
  --opt=-WM12.3 --opt=-k-no_fixup_chains --opt=-k-no_objc_relative_method_lists \
  --opt="-FU$out/units/gui" --opt="-o$out/tests/$name" "tests/$name.lpi" > "$out/$name-build.log" 2>&1
done
clang -arch "$LETSASSIST_MACOS_ARCH" -mmacosx-version-min=12.3 -O2 -Wall -Wextra -Werror \
 tests/MacGpuDecodedSurfaceTests.c -L"$runtime" -lletsassist_video -framework CoreVideo -framework CoreFoundation \
 -Wl,-rpath,"$runtime" -o "$out/tests/MacGpuDecodedSurfaceTests"
python3 - "$out" "$runtime" "$LETSASSIST_MACOS_ARCH" <<'PY'
from pathlib import Path
import subprocess,tempfile,sys,plistlib,shutil
out,runtime=map(Path,sys.argv[1:3]);arch=sys.argv[3]
for name in ('MacTransportPumpTests','ScreenResolutionMenuTests','SessionCodecMenuTests','MacRemoteInputSessionTests','MacFileChannelTests','MacDiagnosticChannelTests'):
 with tempfile.TemporaryDirectory(prefix='letsassist-universal-gui-') as fixture:
  args=[str(out/'tests'/name)]
  if name=='MacTransportPumpTests':args.append(str(runtime))
  if name=='MacRemoteInputSessionTests':args.extend([str(runtime),fixture,'46002'])
  if name=='MacFileChannelTests':args.extend([str(runtime),fixture,'46003'])
  if name=='MacDiagnosticChannelTests':args.extend([str(runtime),fixture,'46004'])
  with (out/(name+'-tests.log')).open('w') as log:
   r=subprocess.run(args,stdout=log,stderr=subprocess.STDOUT,timeout=120)
 if r.returncode:raise SystemExit(r.returncode)
 print('PASS',name,flush=True)
# Give the renderer fixture the same Cocoa application lifecycle as the app.
# A bare CLI executable has no LaunchServices bundle identity.
gpu_app=out/'tests/MacGpuVideoFormTests.app'
exe=gpu_app/'Contents/MacOS/MacGpuVideoFormTests';exe.parent.mkdir(parents=True,exist_ok=True)
shutil.copy2(out/'tests/MacGpuVideoFormTests',exe)
(gpu_app/'Contents/Info.plist').write_bytes(plistlib.dumps({
 'CFBundleExecutable':'MacGpuVideoFormTests','CFBundleIdentifier':'org.letsassist.tests.gpu-video-form',
 'CFBundleName':'MacGpuVideoFormTests','CFBundlePackageType':'APPL','NSHighResolutionCapable':True,
 'LSMinimumSystemVersion':'12.3'}))
subprocess.run(['codesign','--force','--sign','-',str(gpu_app)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
for codec in ('h264','hevc'):
 frames=out/(codec+'.frames')
 if arch=='arm64':
  with (out/('surfaces-'+codec+'-tests.log')).open('w') as log:
   r=subprocess.run([str(out/'tests/MacGpuDecodedSurfaceTests'),str(frames),codec],stdout=log,stderr=subprocess.STDOUT,timeout=120)
  if r.returncode:raise SystemExit(r.returncode)
 else:
  import shutil
  source=out.parents[1]/'macos-arm64/universal-tests'/(codec+'.frames')
  shutil.copy2(source,frames)
 with (out/('Metal-'+codec+'-tests.log')).open('w') as log:
  r=subprocess.run([str(exe),str(runtime/'libletsassist_video.dylib'),str(runtime/'libletsassist_gpu_video.dylib'),str(frames)],stdout=log,stderr=subprocess.STDOUT,timeout=120)
 if r.returncode:raise SystemExit(r.returncode)
 print('PASS Metal',codec,'DPI/fullscreen/toolbar/five resets/CPU fallback',flush=True)
PY
