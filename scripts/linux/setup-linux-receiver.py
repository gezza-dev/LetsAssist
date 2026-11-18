#!/usr/bin/env python3
"""Enable the installed KDE receiver rule in its owning user's session."""
import argparse
import os
from pathlib import Path
import pwd
import stat
import subprocess
import sys

RULE_HELPER = Path(__file__).with_name('configure-linux-banner-rule.py')
INSTALLED_HELPER = '/usr/lib/letsassist/bin/setup-linux-receiver.py'


def kwin_running():
    from gi.repository import Gio, GLib
    try:
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        return bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus',
            'org.freedesktop.DBus', 'NameHasOwner',
            GLib.Variant('(s)', ('org.kde.KWin',)), None,
            Gio.DBusCallFlags.NONE, 2000, None).unpack()[0]
    except GLib.Error:
        return False


def setup_session():
    # A package manager's root environment must never create a user's rule.
    if os.geteuid() == 0 or not kwin_running():
        return
    subprocess.run(['/usr/bin/python3', '-I', str(RULE_HELPER), '--apply-indicators'],
        env=dict(os.environ, XDG_CURRENT_DESKTOP='KDE'), check=True, timeout=30)


def active_accounts(runtime_root=Path('/run/user')):
    if not runtime_root.is_dir():
        return
    for runtime in sorted(runtime_root.iterdir()):
        if not runtime.name.isdecimal() or int(runtime.name) == 0:
            continue
        uid = int(runtime.name)
        try:
            info = runtime.lstat()
            bus = (runtime/'bus').lstat()
            account = pwd.getpwuid(uid)
        except (OSError, KeyError):
            continue
        if (stat.S_ISDIR(info.st_mode) and info.st_uid == uid and
                not info.st_mode & 0o077 and stat.S_ISSOCK(bus.st_mode) and
                bus.st_uid == uid):
            yield account, runtime


def setup_installed_users():
    if os.geteuid() != 0:
        raise RuntimeError('Package configuration requires root')
    for account, runtime in active_accounts():
        # Drop privileges before contacting the user bus. The transient service
        # inherits that user's manager environment, including custom XDG paths;
        # no root HOME, desktop settings or installer proxy environment is used.
        environment = {'PATH': '/usr/sbin:/usr/bin:/sbin:/bin',
            'HOME': account.pw_dir, 'USER': account.pw_name,
            'LOGNAME': account.pw_name, 'XDG_RUNTIME_DIR': str(runtime),
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path='+str(runtime/'bus')}
        command = ['/usr/sbin/runuser', '-u', account.pw_name, '--',
            '/usr/bin/systemd-run', '--user', '--wait', '--pipe', '--collect',
            '--quiet', '--service-type=exec', '--property=RuntimeMaxSec=40s',
            '/usr/bin/python3', '-I', INSTALLED_HELPER, '--session']
        try:
            subprocess.run(command, env=environment, cwd='/', stdin=subprocess.DEVNULL,
                check=True, timeout=50)
        except (OSError, subprocess.SubprocessError) as error:
            print('LetsAssist: receiver setup deferred for '+account.pw_name+
                '; it will be retried at desktop login or application launch: '+str(error),
                file=sys.stderr)


def main():
    parser = argparse.ArgumentParser()
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--session', action='store_true')
    modes.add_argument('--installed-users', action='store_true')
    args = parser.parse_args()
    try:
        if args.session:
            setup_session()
        else:
            setup_installed_users()
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print('LetsAssist KDE receiver setup: '+str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
