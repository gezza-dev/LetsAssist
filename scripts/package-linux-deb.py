#!/usr/bin/env python3
"""Build a native amd64/arm64 Debian package from the same audited, source-inclusive bundle."""
import hashlib
import importlib.util
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/'scripts/linux'))
from linux_arch import architecture


def build_deb(bundle, version, packages):
    """Called by package-linux.py while its complete staging bundle exists."""
    for program in ('dpkg-deb', 'dpkg-shlibdeps'):
        if shutil.which(program) is None:
            raise RuntimeError(f'Install dpkg-dev before packaging: missing {program}')
    arch = architecture()['deb']
    if subprocess.check_output(['dpkg', '--print-architecture'], text=True).strip() != arch:
        raise RuntimeError('Native compiler and Debian host architecture differ')
    with tempfile.TemporaryDirectory(prefix='deb-', dir=packages) as temporary:
        work = Path(temporary)
        stage = work/'root'
        private = stage/'usr/lib/letsassist'
        private.parent.mkdir(parents=True)
        shutil.copytree(bundle, private, symlinks=True)
        (stage/'usr/bin').mkdir(parents=True)
        launcher = stage/'usr/bin/letsassist'
        shutil.copy2(ROOT/'scripts/linux/debian/letsassist', launcher)
        launcher.chmod(0o755)
        autostart = stage/'etc/xdg/autostart'
        autostart.mkdir(parents=True)
        shutil.copy2(ROOT/'scripts/linux/debian/org.letsassist.LetsAssist.receiver-setup.desktop', autostart)
        applications = stage/'usr/share/applications'
        applications.mkdir(parents=True)
        (applications/'org.letsassist.LetsAssist.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=LetsAssist\n'
            'Comment=Remote assistance\nExec=/usr/bin/letsassist\n'
            'Icon=org.letsassist.LetsAssist\nTerminal=false\nCategories=Network;RemoteAccess;\n'
            'StartupWMClass=org.letsassist.LetsAssist\n')
        icons = stage/'usr/share/icons/hicolor'
        scalable = icons/'scalable/apps'
        scalable.mkdir(parents=True)
        shutil.copy2(bundle/'letsassist.svg', scalable/'org.letsassist.LetsAssist.svg')
        for image in (bundle/'icons').glob('*.png'):
            size = int(image.stem)
            target = icons/f'{size}x{size}/apps'
            target.mkdir(parents=True)
            shutil.copy2(image, target/'org.letsassist.LetsAssist.png')
        docs = stage/'usr/share/doc/letsassist'
        docs.mkdir(parents=True)
        shutil.copy2(bundle/'LICENSE', docs/'copyright')
        shutil.copy2(bundle/'THIRD_PARTY_NOTICES.md', docs/'THIRD_PARTY_NOTICES.md')
        shutil.copy2(bundle/'README-LINUX.txt', docs/'README-LINUX.txt')
        # Private libraries have no distro shlibs records. Audit already checked
        # every ELF dependency; scan all ELFs to retain distro version constraints.
        metadata = work/'metadata/debian'
        metadata.mkdir(parents=True)
        header = ('Source: letsassist\nSection: net\nPriority: optional\n'
                  'Maintainer: LetsAssist Project <info@letsassist.net>\n\n'
                  f'Package: letsassist\nArchitecture: {arch}\nDescription: Remote assistance\n')
        (metadata/'control').write_text(header)
        control = stage/'DEBIAN'
        control.mkdir()
        shutil.copy2(ROOT/'scripts/linux/debian/postinst', control/'postinst')
        (control/'postinst').chmod(0o755)
        (control/'conffiles').write_text('/etc/xdg/autostart/org.letsassist.LetsAssist.receiver-setup.desktop\n')
        (control/'control').write_text(f'Package: letsassist\nVersion: {version}\nArchitecture: {arch}\nMaintainer: LetsAssist Project <info@letsassist.net>\nDescription: Remote assistance\n')
        binary = private/'bin'
        elfs = sorted({p.resolve() for p in binary.glob('*.so*') if p.is_file()})
        elfs.append(binary/'LetsAssist')
        result = subprocess.run(
            ['dpkg-shlibdeps', '-O', '--ignore-missing-info', '-S'+str(stage), '-xletsassist', '-l'+str(binary),
             *['-e'+str(p) for p in elfs]], cwd=metadata.parent,
            check=True, capture_output=True, text=True)
        if result.stderr:
            print(result.stderr, end='', file=sys.stderr)
        dependencies = next(line.split('=', 1)[1] for line in result.stdout.splitlines()
                            if line.startswith('shlibs:Depends='))
        dynamic = ['python3', 'python3-gi', 'libqt5pas1', 'qtwayland5',
                   'libxcursor1', 'libduktape207', 'xdg-desktop-portal',
                   'qdbus-qt6', 'libkf6config-bin', 'systemd', 'util-linux']
        known = {re.match(r'[a-zA-Z0-9+.-]+', part.strip())[0]
                 for part in dependencies.split(',') if part.strip()}
        depends = ', '.join(filter(None, [dependencies, *[p for p in dynamic if p not in known]]))
        for path in stage.rglob('*'):
            if not path.is_symlink():
                path.chmod(0o755 if path.is_dir() or path.stat().st_mode & 0o111 else 0o644)
        installed_kib = sum(p.stat().st_size for p in stage.rglob('*')
                            if p.is_file() and not p.is_symlink()) // 1024 + 1
        (control/'control').write_text(
            f'Package: letsassist\nVersion: {version}\nArchitecture: {arch}\n'
            'Section: net\nPriority: optional\n'
            'Maintainer: LetsAssist Project <info@letsassist.net>\n'
            'Homepage: https://github.com/LetsAssistProject/LetsAssist\n'
            f'Installed-Size: {installed_kib}\nDepends: {depends}\n'
            'Recommends: xdg-desktop-portal-kde | xdg-desktop-portal-gnome\n'
            'Suggests: kscreen\n'
            'Description: Remote desktop assistance for Wayland\n'
            ' Screen sharing, remote control, clipboard and file transfer.\n'
            ' Includes private runtime libraries and corresponding source archives.\n')
        (control/'md5sums').write_text(''.join(
            hashlib.md5(p.read_bytes()).hexdigest()+'  '+str(p.relative_to(stage))+'\n'
            for p in sorted(stage.rglob('*'))
            if p.is_file() and not p.is_symlink() and control not in p.parents))
        candidate = work/f'letsassist_{version}_{arch}.deb'
        subprocess.run(['dpkg-deb', '--root-owner-group', '-Zxz', '-z3',
                        '--build', str(stage), str(candidate)], check=True)
        destination = packages/candidate.name
        os.replace(candidate, destination)
        digest = hashlib.file_digest(destination.open('rb'), 'sha256').hexdigest()
        destination.with_suffix('.deb.sha256').write_text(digest+'  '+destination.name+'\n')
        print(f'{destination} ({destination.stat().st_size} bytes)')
        return destination


def main():
    spec = importlib.util.spec_from_file_location('package_linux', ROOT/'scripts/package-linux.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.main(deb=True)


if __name__ == '__main__':
    main()
