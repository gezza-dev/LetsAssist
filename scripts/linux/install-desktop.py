#!/usr/bin/env python3
"""Install a user menu entry for this extracted bundle; never uses root."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--remove',action='store_true')
parser.add_argument('--enable-receiver',action='store_true',
    help='Explicitly install the narrow persistent KDE banner rule')
args = parser.parse_args()
bundle = Path(__file__).resolve().parent
data = Path(os.environ.get('XDG_DATA_HOME',''))
if not data.is_absolute():
    data = Path.home()/'.local/share'
entry = data/'applications/org.letsassist.LetsAssist.desktop'
icon = data/'icons/hicolor/scalable/apps/org.letsassist.LetsAssist.svg'
if args.remove:
    if entry.exists() and ('X-LetsAssist-Bundle='+str(bundle)) not in entry.read_text():
        raise SystemExit('The existing menu entry belongs to another installation')
    entry.unlink(missing_ok=True)
    # Icons may be shared with a different build; remove only this exact file.
    if icon.exists() and icon.read_bytes() == (bundle/'letsassist.svg').read_bytes():
        icon.unlink()
else:
    if entry.exists() and ('X-LetsAssist-Bundle='+str(bundle)) not in entry.read_text():
        raise SystemExit('The existing menu entry belongs to another installation')
    # Desktop Exec uses its own quoting and percent-expansion rules.
    launcher = str(bundle/'letsassist')
    if any(c in launcher for c in '\n\r'):
        raise SystemExit('Unsupported bundle path')
    launcher = launcher.replace('\\','\\\\').replace('"','\\"').replace('`','\\`').replace('$','\\$').replace('%','%%')
    entry.parent.mkdir(parents=True,exist_ok=True)
    icon.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(bundle/'letsassist.svg',icon)
    entry.write_text('[Desktop Entry]\nType=Application\nName=LetsAssist\n'
        'Comment=Remote assistance\nExec="'+launcher+'"\n'
        'Icon=org.letsassist.LetsAssist\nTerminal=false\nCategories=Network;RemoteAccess;\n'
        'StartupWMClass=org.letsassist.LetsAssist\nX-LetsAssist-Bundle='+str(bundle)+'\n')
    subprocess.run(['desktop-file-validate',str(entry)],check=True)
    if args.enable_receiver:
        subprocess.run(['python3',str(bundle/'bin/configure-linux-banner-rule.py'),'--apply'],check=True)
print('Removed the owned user menu entry' if args.remove else 'Installed the LetsAssist user menu entry')
