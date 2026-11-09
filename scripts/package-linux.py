#!/usr/bin/env python3
"""Package only the audited Linux app/runtime and its corresponding sources.

All source inputs are local. Vendoring is a separate explicit build step, never
an implicit dependency update. Private artifacts, logs and .git are excluded.
"""
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent/'linux'))
from linux_arch import architecture

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT/'artifacts'/('linux-'+platform.machine())

def run(*args, cwd=ROOT):
    return subprocess.check_output(args,cwd=cwd,text=True)

def add_bytes(archive,name,data):
    entry=tarfile.TarInfo(name)
    entry.size=len(data);entry.mode=0o644
    archive.addfile(entry,io.BytesIO(data))

def tracked_source(archive,directory,prefix,recursive=False):
    command=['git','ls-files','-z']
    if recursive:
        command.append('--recurse-submodules')
    paths=subprocess.check_output(command,cwd=directory).split(b'\0')
    for value in sorted(set(paths)):
        if not value:
            continue
        relative=Path(os.fsdecode(value));source=directory/relative
        if source.is_file():
            archive.add(source,arcname=str(Path(prefix)/relative),recursive=False)

def main(deb=False):
    os.chdir(ROOT)
    arch=architecture()
    run('python3','scripts/audit-linux-runtime.py','--application')
    version=re.search(r"LETSASSIST_VERSION = '([^']+)'",(ROOT/'src/common/LetsAssistVersion.pas').read_text())[1]
    name='LetsAssist-'+version+'-linux-'+arch['machine']
    packages=OUT/'packages';packages.mkdir(exist_ok=True)
    for vendor in ('netbird-vendor','crypto-vendor'):
        if not (OUT/vendor).is_dir():
            raise RuntimeError('Prepare the pinned '+vendor+' source before packaging')
    with tempfile.TemporaryDirectory(prefix='package-',dir=packages) as temporary:
        bundle=Path(temporary)/name;binary=bundle/'bin';licenses=bundle/'licenses';sources=bundle/'sources'
        for directory in (binary,licenses,sources):
            directory.mkdir(parents=True)
        shutil.copy2(OUT/'bin/LetsAssist',binary/'LetsAssist')
        subprocess.run(['strip','--strip-debug',str(binary/'LetsAssist')],check=True)
        for source in sorted((OUT/'bin').glob('*.so*')):
            if source.is_symlink():
                if source.resolve().parent!=OUT/'bin':
                    raise RuntimeError('Runtime symlink escapes bin')
                (binary/source.name).symlink_to(os.readlink(source))
            elif source.is_file():
                shutil.copy2(source,binary/source.name)
        shutil.copy2(ROOT/'scripts/configure-linux-banner-rule.py',binary)
        shutil.copy2(ROOT/'scripts/linux/setup-linux-receiver.py',binary)
        shutil.copytree(ROOT/'src/gui/assets/controls',binary/'controls',ignore=shutil.ignore_patterns('*.svg','README.md'))
        for source in (ROOT/'scripts/linux').iterdir():
            if source.is_file() and source.name not in ('letsassist-pac.py','letsassist-gnome.py'):
                shutil.copy2(source,bundle/source.name)
        for leaf in ('letsassist','check-runtime.py','install-desktop.py'):
            (bundle/leaf).chmod(0o755)
        shutil.copy2(ROOT/'src/gui/assets/app-icon/letsassist.svg',bundle/'letsassist.svg')
        shutil.copy2(ROOT/'src/gui/LetsAssist.ico',binary/'LetsAssist.ico')
        shutil.copy2(ROOT/'scripts/linux/letsassist-pac.py',binary/'letsassist-pac.py')
        shutil.copy2(ROOT/'scripts/linux/letsassist-gnome.py',binary/'letsassist-gnome.py')
        shutil.copy2(ROOT/'native/linux/pac/pacutils.js',binary/'pacutils.js')
        shutil.copytree(ROOT/'src/gui/assets/app-icon/linux',bundle/'icons')
        shutil.copy2(ROOT/'LICENSE',bundle/'LICENSE')
        shutil.copy2(ROOT/'THIRD_PARTY_NOTICES.md',bundle/'THIRD_PARTY_NOTICES.md')
        run('python3','scripts/audit-linux-runtime.py','--application','--bin-dir',str(binary),
            '--report',str(bundle/'runtime-audit.json'))
        # These are copied license texts, not redistributed system libraries.
        for package in ('fp-units-rtl-3.2.2','fp-units-fcl-3.2.2','lcl-units-4.8','libqt5pas1',
                        'golang-1.27-go','rustc','libstdc++6','libduktape207','libqt5gui5t64','libqt5widgets5t64'):
            source=Path('/usr/share/doc')/package/'copyright'
            if not source.is_file():
                raise RuntimeError('Missing system/runtime notice: '+package)
            shutil.copyfile(source,licenses/(package+'-copyright.txt'))
        for leaf in ('GPL-2','GPL-3','LGPL-2.1','LGPL-3','Apache-2.0','CC0-1.0'):
            shutil.copyfile(Path('/usr/share/common-licenses')/leaf,licenses/(leaf+'.txt'))
        crypto=json.loads(run('cargo','metadata','--manifest-path','native/crypto/Cargo.toml',
            '--locked','--offline','--format-version','1','--filter-platform',arch['rust']))
        texts=[]
        for package in sorted(crypto['packages'],key=lambda p:(p['name'],p['version'])):
            if not package['source']:
                continue
            directory=Path(package['manifest_path']).parent
            files=[p for p in directory.iterdir() if p.is_file() and re.match(r'^(LICENSE|COPYING|COPYRIGHT|UNLICENSE)',p.name,re.I)]
            if package['name']=='secp256k1-sys':
                files.append(directory/'depend/secp256k1/COPYING')
            if not files and package['license']=='CC0-1.0':
                files=[Path('/usr/share/common-licenses/CC0-1.0')]
            if not files:
                raise RuntimeError('Missing Rust license: '+package['name'])
            texts.append('\n===== '+package['name']+' '+package['version']+': '+str(package['license'])+' =====\n')
            texts.extend(p.read_text() for p in sorted(files))
        (licenses/'CRYPTO-DEPENDENCIES.txt').write_text('\n'.join(texts))
        third_party={'msquic':OUT/'msquic-source','ffmpeg':OUT/'ffmpeg-git-source',
                     'x264':OUT/'x264-source','libyuv':OUT/'libyuv-source'}
        for key,directory in third_party.items():
            for source in directory.iterdir():
                if source.is_file() and re.match(r'^(LICENSE|COPYING|COPYRIGHT|NOTICE|PATENTS)',source.name,re.I):
                    shutil.copyfile(source,licenses/(key+'-'+source.name+'.txt'))
        shutil.copyfile(OUT/'msquic-source/submodules/quictls/LICENSE.txt',licenses/'quictls-LICENSE.txt')
        go_notices=[]
        for source in sorted((OUT/'netbird-vendor').rglob('*')):
            if source.is_file() and re.match(r'^(LICENSE|COPYING|COPYRIGHT|NOTICE|PATENTS)',source.name,re.I):
                go_notices.append('\n===== '+str(source.relative_to(OUT/'netbird-vendor'))+' =====\n'+source.read_text(errors='replace'))
        if not go_notices:
            raise RuntimeError('Missing Go dependency notices')
        (licenses/'NETBIRD-DEPENDENCIES.txt').write_text('\n'.join(go_notices))
        source_archive=sources/(name+'-sources.tar.gz')
        with tarfile.open(source_archive,'w:gz') as archive:
            paths=run('git','ls-files','-co','--exclude-standard','-z').split('\0')
            for relative in sorted(set(paths)):
                if relative and (ROOT/relative).is_file():
                    archive.add(ROOT/relative,arcname='app/'+relative,recursive=False)
            for key,directory in third_party.items():
                tracked_source(archive,directory,'third-party/'+key,recursive=key=='msquic')
            archive.add(OUT/'crypto-vendor',arcname='third-party/crypto-vendor')
            archive.add(OUT/'netbird-vendor',arcname='third-party/netbird-vendor')
            add_bytes(archive,'BUILD-OFFLINE.txt',b'''This source snapshot matches the accompanying Linux candidate.
The app directory contains the modified application, lockfiles and build recipes.
No developer .git directory, identity, credential or log is included.

Toolchains/system development libraries: app/scripts/bootstrap-linux.sh.
Versions are recorded in app/docs/linux-porting.md and the package audit.
With those development packages installed, run:
  bash app/scripts/build-linux-source-snapshot.sh
This recipe uses the included source trees and vendors, disables Go dependency
downloads and uses Cargo offline/locked. It builds the private native libraries,
codecs and original Qt5 application in app/artifacts/linux-<native-machine>/bin, then audits
their ELF dependencies. Source snapshots have no Git metadata; the ordinary Git
fetch/build scripts remain alongside this offline snapshot recipe.
The tracked NetBird proxy overlay is included in both the app and exact vendors.

The vendored dependencies retain original upstream copyright/license files.
No system toolchain, Qt/Wayland library or GPU driver is redistributed.
''')
        manifest=[]
        for path in sorted(bundle.rglob('*')):
            if path.is_file() and not path.is_symlink():
                manifest.append(hashlib.file_digest(path.open('rb'),'sha256').hexdigest()+'  '+str(path.relative_to(bundle)))
        (bundle/'SHA256SUMS').write_text('\n'.join(manifest)+'\n')
        if deb:
            import importlib.util
            spec=importlib.util.spec_from_file_location('letsassist_deb',ROOT/'scripts/package-linux-deb.py')
            packager=importlib.util.module_from_spec(spec)
            spec.loader.exec_module(packager)
            packager.build_deb(bundle,version,packages)
            return
        candidate=Path(temporary)/(name+'.tar.gz')
        with tarfile.open(candidate,'w:gz') as archive:
            archive.add(bundle,arcname=name)
        destination=packages/candidate.name
        os.replace(candidate,destination)
        checksum=hashlib.file_digest(destination.open('rb'),'sha256').hexdigest()
        (packages/(destination.name+'.sha256')).write_text(checksum+'  '+destination.name+'\n')
        print(str(destination)+' ('+str(destination.stat().st_size)+' bytes)')

if __name__=='__main__':
    main()
