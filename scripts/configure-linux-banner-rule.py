#!/usr/bin/env python3
"""Manage only the explicitly authorized LetsAssist banner rule in KDE.

No broad Wayland window-management interface is requested. Other rules are
preserved, and a private backup is made before changes. Check by default.
"""
import argparse
import datetime
import os
from pathlib import Path
import shutil
import subprocess
import time

GROUP = 'letsassist-session-indicator'
RULE = {'Description': 'LetsAssist local session indicator capture exclusion',
    'Enabled': 'true', 'wmclass': 'org.letsassist.LetsAssist', 'wmclassmatch': '1',
    'wmclasscomplete': 'false', 'title': 'LetsAssist Session Indicator',
    'titlematch': '1', 'excludefromcapture': 'true', 'excludefromcapturerule': '2'}
PLACEMENT_KEYS = ('position', 'positionrule', 'size', 'sizerule', 'noborder',
    'noborderrule', 'above', 'aboverule', 'skiptaskbar', 'skiptaskbarrule',
    'skippager', 'skippagerrule')
EDGES = ('top', 'bottom', 'left', 'right')


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def read(group, key, default=''):
    return run('kreadconfig6', '--file', 'kwinrulesrc', '--group', group,
        '--key', key, '--default', default)


def write(group, key, value, delete=False):
    args = ['kwriteconfig6', '--file', 'kwinrulesrc', '--group', group, '--key', key]
    if delete:
        args.append('--delete')
    subprocess.run(args + [value], check=True)


def rule_ids():
    value = read('General', 'rules')
    if value:
        return [item for item in value.split(',') if item]
    count = int(read('General', 'count', '0'))
    return [str(i) for i in range(1, count + 1)]


def reload_kwin():
    subprocess.run(['qdbus6', 'org.kde.KWin', '/KWin', 'org.kde.KWin.reconfigure'], check=True)
    # KWin defers the reload. Mapping before then would expose the indicators.
    time.sleep(0.35)
    subprocess.run(['qdbus6', 'org.kde.KWin', '/KWin',
        'org.freedesktop.DBus.Peer.Ping'], check=True)


def indicator_rules():
    yield GROUP, RULE
    for edge in EDGES:
        yield 'letsassist-screen-border-' + edge, dict(RULE,
            Description='LetsAssist screen sharing border capture exclusion ' + edge,
            title='LetsAssist screen sharing border ' + edge,
            above='true', aboverule='2', skiptaskbar='true', skiptaskbarrule='2',
            skippager='true', skippagerrule='2')


def backup_rules():
    state_home = Path(os.environ.get('XDG_STATE_HOME', ''))
    if not state_home.is_absolute():
        state_home = Path.home() / '.local/state'
    backup = state_home / 'LetsAssist/private-backups/kde-banner-rule'
    backup.mkdir(parents=True, exist_ok=True, mode=0o700)
    backup.chmod(0o700)
    config_home = Path(os.environ.get('XDG_CONFIG_HOME', ''))
    if not config_home.is_absolute():
        config_home = Path.home() / '.config'
    source = config_home / 'kwinrulesrc'
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
    if source.exists():
        destination = backup / ('kwinrulesrc-' + stamp)
        shutil.copyfile(source, destination)
        destination.chmod(0o600)
    else:
        (backup / ('original-absent-' + stamp)).touch(mode=0o600)


def set_indicators(placement):
    rules = list(indicator_rules())
    ids = rule_ids()
    for group, rule in rules:
        present = read(group, 'Description')
        if present and present != rule['Description']:
            raise SystemExit('An unrelated rule already uses ' + group)
        if placement and (group not in ids or any(read(group, key) != value for key, value in rule.items())):
            raise SystemExit('The LetsAssist KDE capture-exclusion rule is missing for ' + group)
    if placement:
        x, y, w, h, bx, by, bw, bh = placement
        rects = [(bx, by, bw, bh), (x, y, w, 3), (x, y+h-3, w, 3),
                 (x, y+3, 3, h-6), (x+w-3, y+3, 3, h-6)]
        for index, (rx, ry, rw, rh) in enumerate(rects):
            if abs(rx) > 65535 or abs(ry) > 65535 or not (1 <= rw <= 32768 and 1 <= rh <= 32768):
                raise SystemExit('Invalid indicator geometry')
            group, rule = rules[index]
            rules[index] = group, dict(rule, position=f'{rx},{ry}', positionrule='2', size=f'{rw},{rh}', sizerule='2',
                noborder='true', noborderrule='2', above='true', aboverule='2',
                skiptaskbar='true', skiptaskbarrule='2', skippager='true', skippagerrule='2',
                acceptfocus='false', acceptfocusrule='2')

    changes = [(group, key, value) for group, rule in rules for key, value in rule.items()
               if read(group, key) != value]
    missing = [group for group, _ in rules if group not in ids]
    if changes or missing:
        backup_rules()
    for group, key, value in changes:
        write(group, key, value)
    if missing:
        ids = rule_ids()
        ids.extend(group for group in missing if group not in ids)
        write('General', 'rules', ','.join(ids))
        write('General', 'count', str(len(ids)))
    if placement or changes or missing:
        reload_kwin()


def main():
    parser = argparse.ArgumentParser()
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--apply', action='store_true')
    modes.add_argument('--remove', action='store_true')
    modes.add_argument('--apply-indicators', action='store_true')
    modes.add_argument('--place-indicators', type=int, nargs=8)
    modes.add_argument('--update-placement', action='store_true',
        help='Update an already enabled banner rule; never install one implicitly')
    parser.add_argument('--position', nargs=2, type=int, metavar=('X', 'Y'),
        help='Force only the owned banner position in compositor logical coordinates')
    parser.add_argument('--size', nargs=2, type=int, metavar=('WIDTH', 'HEIGHT'))
    parser.add_argument('--border', action='store_true',help='Manage only the screen-sharing border rule')
    parser.add_argument('--border-edge',choices=('top','bottom','left','right'))
    args = parser.parse_args()
    args.border = args.border or bool(args.border_edge)
    global GROUP
    if args.border:
        GROUP = 'letsassist-screen-border'
        RULE.update(Description='LetsAssist screen sharing border capture exclusion',
            title='LetsAssist screen sharing border',above='true',aboverule='2',
            skiptaskbar='true',skiptaskbarrule='2',skippager='true',skippagerrule='2')
        if args.border_edge:
            GROUP += '-'+args.border_edge
            RULE['title'] += ' '+args.border_edge
            RULE['Description'] += ' '+args.border_edge
    updating = args.update_placement
    base_rule = dict(RULE)
    args.apply = args.apply or updating
    if args.position:
        if not args.apply or any(abs(v) > 65535 for v in args.position):
            parser.error('--position requires --apply and valid compositor coordinates')
        RULE.update(position=','.join(map(str, args.position)), positionrule='2',
            noborder='true', noborderrule='2', above='true', aboverule='2',
            skiptaskbar='true', skiptaskbarrule='2', skippager='true', skippagerrule='2')
    if args.size:
        if not args.position or any(v < 1 or v > 8192 for v in args.size):
            parser.error('--size requires --position and valid banner dimensions')
        RULE.update(size=','.join(map(str, args.size)), sizerule='2')
    if 'KDE' not in os.environ.get('XDG_CURRENT_DESKTOP', ''):
        raise SystemExit('This rule is only supported on the validated KDE desktop')
    version = run('dpkg-query', '-W', '-f=${Version}', 'kwin-wayland').split(':')[-1]
    if not version.startswith('6.7.5'):
        raise SystemExit('Review the KWin rule schema before using a different compositor version')
    if args.apply_indicators or args.place_indicators:
        set_indicators(args.place_indicators)
        return
    present = read(GROUP, 'Description')
    if present and present != RULE['Description']:
        raise SystemExit('An unrelated rule already uses this group; nothing changed')
    ids = rule_ids()
    if updating and (GROUP not in ids or any(read(GROUP,key) != value for key,value in base_rule.items())):
        raise SystemExit('Enable the receiver banner rule explicitly before sharing: configure-linux-banner-rule.py --apply')
    matches = GROUP in ids and all(read(GROUP, key) == value for key, value in RULE.items())
    if not args.apply and not args.remove:
        print('Banner capture-exclusion rule: ' + ('installed' if matches else 'not installed'))
        return
    if args.apply and matches:
        print('Banner rule already matches; no changes')
        return
    if args.remove and GROUP not in ids and not present:
        print('Banner rule is absent; no changes')
        return
    backup_rules()
    original_ids = list(ids)
    if args.apply:
        for key, value in RULE.items():
            write(GROUP, key, value)
        # Read again immediately before updating the ordered list.
        ids = rule_ids()
        if GROUP not in ids:
            ids.append(GROUP)
    else:
        write(GROUP, 'Enabled', 'false')
        ids = [item for item in rule_ids() if item != GROUP]
    write('General', 'rules', ','.join(ids))
    write('General', 'count', str(len(ids)))
    if not set(original_ids).difference({GROUP}).issubset(rule_ids()):
        raise SystemExit('Rule list verification failed; private backup retained')
    if args.remove:
        for key in set(RULE).union(PLACEMENT_KEYS):
            write(GROUP, key, '', delete=True)
    reload_kwin()
    if args.apply and not all(read(GROUP, key) == value for key, value in RULE.items()):
        raise SystemExit('Rule verification failed; private backup retained')
    print('Installed only the LetsAssist banner capture-exclusion rule' if args.apply else 'Removed only the LetsAssist banner rule')


if __name__ == '__main__':
    main()
