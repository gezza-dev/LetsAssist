#!/usr/bin/env python3
"""Verify a native Debian artifact without installing or accessing a desktop."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
sys.path.insert(0, str(Path(__file__).resolve().parent/'linux'))
from linux_arch import architecture

ROOT = Path(__file__).resolve().parents[1]
arch = architecture()
packages = ROOT/'artifacts'/('linux-'+arch['machine'])/'packages'
package = max(packages.glob(f'LetsAssist-*-linux-ubuntu-{arch["deb"]}.deb'), key=lambda p: p.stat().st_mtime)
fields = subprocess.check_output(['dpkg-deb', '-f', str(package), 'Architecture'], text=True).strip()
assert fields == arch['deb'], fields
expected = package.with_suffix('.deb.sha256').read_text().split()[0]
assert hashlib.file_digest(package.open('rb'), 'sha256').hexdigest() == expected
with tempfile.TemporaryDirectory(prefix='letsassist-deb-verify-') as temporary:
    root = Path(temporary)
    subprocess.run(['dpkg-deb', '-x', str(package), str(root)], check=True)
    subprocess.run(['dpkg-deb', '-e', str(package), str(root/'control')], check=True)
    for line in (root/'control/md5sums').read_text().splitlines():
        digest, relative = line.split('  ', 1)
        assert hashlib.md5((root/relative).read_bytes()).hexdigest() == digest, relative
    private = root/'usr/lib/letsassist'
    for path in private.rglob('*'):
        if path.is_symlink():
            assert path.resolve().is_relative_to(private.resolve()), path
    for relative in ('usr/bin/letsassist', 'usr/share/applications/org.letsassist.LetsAssist.desktop',
                     'usr/share/icons/hicolor/scalable/apps/org.letsassist.LetsAssist.svg'):
        assert (root/relative).is_file(), relative
    assert not any((root/'control'/n).exists() for n in ('preinst','prerm','postrm'))
    assert (root/'control/postinst').stat().st_mode & 0o111
    assert (root/'control/conffiles').read_text().strip() == '/etc/xdg/autostart/org.letsassist.LetsAssist.receiver-setup.desktop'
    for relative in ('usr/lib/letsassist/bin/setup-linux-receiver.py',
                     'etc/xdg/autostart/org.letsassist.LetsAssist.receiver-setup.desktop'):
        assert (root/relative).is_file(), relative
    for script in (root/'control/postinst',root/'usr/bin/letsassist'):
        subprocess.run(['/bin/sh','-n',str(script)],check=True)
    subprocess.run(['desktop-file-validate',str(root/'etc/xdg/autostart/org.letsassist.LetsAssist.receiver-setup.desktop')],check=True)
    with tarfile.open(next((private/'sources').glob('*-sources.tar.gz'))) as source:
        names = set(source.getnames())
        assert 'app/scripts/package-linux-deb.py' in names
        assert 'app/scripts/build-linux-source-snapshot.sh' in names
        assert 'third-party/nv-codec-headers/include/ffnvcodec/nvEncodeAPI.h' in names
        assert 'third-party/nv-codec-headers/include/ffnvcodec/dynlink_cuviddec.h' in names
        assert not any(n.startswith('app/artifacts/') or '/.git/' in n for n in names)
    subprocess.run([sys.executable, str(ROOT/'scripts/audit-linux-runtime.py'), '--application',
                    '--bin-dir', str(private/'bin'), '--report', str(root/'audit.json')], check=True)
print('PASS native Debian architecture, checksums, ELF dependencies, source archive and desktop integration')
