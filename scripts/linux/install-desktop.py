#!/usr/bin/env python3
"""Install a user menu entry for this extracted bundle; never uses root."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--remove',action='store_true')
parser.add_argument('--launcher-only',action='store_true',help='Create only the adjacent Dolphin launcher')
parser.add_argument('--enable-receiver',action='store_true',
    help='Set up receiver integration: KDE banner rule or GNOME main-window controls')
args = parser.parse_args()
bundle = Path(__file__).resolve().parent
# Dolphin does not obtain file icons from ELF application window resources.
# A desktop launcher carries an explicit icon and points to this exact runtime.
local_entry = bundle/'bin/LetsAssist.desktop'
owner = 'X-LetsAssist-Bundle='+str(bundle)
if local_entry.exists() and owner not in local_entry.read_text():
    raise SystemExit('The adjacent launcher belongs to another installation')
if args.remove:
    local_entry.unlink(missing_ok=True)
else:
    def desktop_quote(value):
        if any(c in value for c in '\n\r'):
            raise SystemExit('Unsupported bundle path')
        return value.replace('\\','\\\\').replace('"','\\"').replace('`','\\`').replace('$','\\$').replace('%','%%')
    local_entry.write_text('[Desktop Entry]\nType=Application\nName=LetsAssist\n'
        'Comment=Remote assistance\nExec="'+desktop_quote(str(bundle/'letsassist'))+'"\n'
        'Icon='+str(bundle/'letsassist.svg')+'\nTerminal=false\nCategories=Network;RemoteAccess;\n'
        'StartupWMClass=org.letsassist.LetsAssist\n'+owner+'\n')
    local_entry.chmod(0o755)
    subprocess.run(['desktop-file-validate',str(local_entry)],check=True)
if args.launcher_only:
    print('Updated the adjacent LetsAssist Dolphin launcher')
    raise SystemExit(0)
data = Path(os.environ.get('XDG_DATA_HOME',''))
if not data.is_absolute():
    data = Path.home()/'.local/share'
entry = data/'applications/org.letsassist.LetsAssist.desktop'
icon = data/'icons/hicolor/scalable/apps/org.letsassist.LetsAssist.svg'
rasters = [(source,data/('icons/hicolor/'+source.stem+'x'+source.stem+'/apps/org.letsassist.LetsAssist.png'))
           for source in sorted((bundle/'icons').glob('*.png'))]
if args.remove:
    if entry.exists() and ('X-LetsAssist-Bundle='+str(bundle)) not in entry.read_text():
        raise SystemExit('The existing menu entry belongs to another installation')
    entry.unlink(missing_ok=True)
    for source,target in rasters:
        if target.exists() and target.read_bytes()==source.read_bytes():
            target.unlink()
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
    for source,target in rasters:
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(source,target)
    entry.write_text('[Desktop Entry]\nType=Application\nName=LetsAssist\n'
        'Comment=Remote assistance\nExec="'+launcher+'"\n'
        'Icon=org.letsassist.LetsAssist\nTerminal=false\nCategories=Network;RemoteAccess;\n'
        'StartupWMClass=org.letsassist.LetsAssist\nX-LetsAssist-Bundle='+str(bundle)+'\n')
    subprocess.run(['desktop-file-validate',str(entry)],check=True)
    if args.enable_receiver:
        if 'GNOME' in os.environ.get('XDG_CURRENT_DESKTOP','').upper().split(':'):
            print('GNOME receiver uses suspension in the main window; no compositor rule is installed')
        else:
            subprocess.run(['python3',str(bundle/'bin/configure-linux-banner-rule.py'),'--apply'],check=True)
print('Removed the owned user menu entry' if args.remove else 'Installed the LetsAssist user menu entry')
