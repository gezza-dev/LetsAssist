#!/usr/bin/env python3
"""Package Phase 0 using compiled GUI and known-good r2 thin runtimes.
Only the video shim gains a timing export. FFmpeg and other runtimes stay intact.
Run the usual ARM64/Intel GUI builds first; this does not compile Windows.
"""
from pathlib import Path
import importlib.util,os,shutil,subprocess,sys,hashlib
repo=Path(__file__).resolve().parent.parent;os.chdir(repo)
base=Path.home()/'Developer/Builds/LetsAssist-Universal'
work=base/'adaptive-phase0'
spec=importlib.util.spec_from_file_location('sign',repo/'scripts/sign-macos-bundle.py')
sign=importlib.util.module_from_spec(spec);spec.loader.exec_module(sign)
config=sign.configuration();args=sign.prepare(config)
for arch in ('arm64','x86_64'):
    out=repo/'artifacts/phase0-rate'/arch;out.mkdir(parents=True,exist_ok=True)
    original=base/f'macos-{arch}/LetsAssist.app';bundle=work/f'macos-{arch}/LetsAssist.app'
    if bundle.exists():raise SystemExit('Phase 0 output already exists; preserve the tested build or choose a fresh output')
    exe=repo/f'artifacts/macos-{arch}/gui/LetsAssist'
    if b'VideoToolbox counters cumulative:' not in exe.read_bytes():raise SystemExit('Build the diagnostic GUI first: '+arch)
    libs=original/'Contents/Frameworks'
    source=repo/f'artifacts/macos-{arch}/ffmpeg-7.1.1'
    subprocess.run(['clang','-dynamiclib','-arch',arch,'-mmacosx-version-min=12.3','-O2','-Wall','-Wextra','-Werror',f'-I{source}',
      'native/macos/letsassist_video.c','native/macos/letsassist_encoder.c',f'artifacts/macos-{arch}/libyuv/libyuv.a',f'-L{libs}',
      '-lavcodec.61','-lavutil.59','-lswscale.8','-lc++','-framework','CoreVideo','-framework','VideoToolbox','-framework','CoreFoundation',
      '-Wl,-install_name,@rpath/libletsassist_video.dylib','-o',str(out/'libletsassist_video.dylib')],check=True)
    subprocess.run(['clang','-arch',arch,'-mmacosx-version-min=12.3','-O2','-Wall','-Wextra','-Werror',
      'tests/MacVideoToolboxRateBenchmark.c','-framework','VideoToolbox','-framework','CoreVideo','-framework','CoreMedia','-framework','CoreFoundation',
      '-o',str(out/'Native-VT-Benchmark')],check=True)
    shutil.copytree(original,bundle)
    shutil.copy2(exe,bundle/'Contents/MacOS/LetsAssist')
    video=bundle/'Contents/Frameworks/libletsassist_video.dylib';shutil.copy2(out/video.name,video)
    for line in subprocess.check_output(['otool','-L',str(video)],text=True).splitlines()[2:]:
        dep=line.strip().split(' (')[0];name=Path(dep).name
        if (libs/name).exists():subprocess.run(['install_name_tool','-change',dep,'@loader_path/'+name,str(video)],check=True)
    for p in libs.glob('*.dylib'):
        if p.name!=video.name:
            assert hashlib.sha256(p.read_bytes()).digest()==hashlib.sha256((bundle/'Contents/Frameworks'/p.name).read_bytes()).digest()
    with sign.signing_search_path(config):
        for p in (video,bundle):subprocess.run(['codesign','--force',*args,str(p)],check=True)
    subprocess.run(['codesign','--verify','--deep','--strict',str(bundle)],check=True)
env=os.environ.copy();env['LETSASSIST_UNIVERSAL_BUILD_ROOT']=str(work)
env['LETSASSIST_UNIVERSAL_OUTPUT']=str(work/'universal')
subprocess.run(['bash','scripts/package-macos-universal.sh'],env=env,check=True)
version='0.6.0';delivery=Path.home()/f'Downloads/LetsAssist-{version}-adaptive-phase0'
if delivery.exists():raise SystemExit('Delivery already exists; do not overwrite')
delivery.mkdir();subprocess.run(['ditto',str(work/'universal/LetsAssist.app'),str(delivery/'LetsAssist.app')],check=True)
subprocess.run(['lipo','-create',str(repo/'artifacts/phase0-rate/arm64/Native-VT-Benchmark'),str(repo/'artifacts/phase0-rate/x86_64/Native-VT-Benchmark'),'-output',str(delivery/'Native-VT-Benchmark')],check=True)
with sign.signing_search_path(config):subprocess.run(['codesign','--force',*args,str(delivery/'Native-VT-Benchmark')],check=True)
shutil.copy2(repo/'scripts/macos-adaptive-phase0.py',delivery/'Phase-0.py')
shutil.copy2(repo/'scripts/macos-adaptive-phase0.command',delivery/'Phase-0.command')
shutil.copy2(repo/'docs/macos-adaptive-phase0.md',delivery/'LEGGIMI.md')
print('Phase 0 delivery prepared:',delivery)
