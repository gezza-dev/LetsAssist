#!/usr/bin/env python3
"""Compare logged payload and transport rates with confirmed native targets.

Transport counters include framing and are not encoded-payload measurements.
Intervals crossing a codec or target change are excluded. Five-second payload
samples cannot establish a hard one-second encoder limit.
"""
import argparse
from datetime import datetime
import json
from pathlib import Path
import re


def analyze(path):
    codec = None
    target = 0
    changed = None
    previous_flow = None
    samples = {}
    for line in path.read_text(errors='replace').splitlines():
        try:
            now = datetime.strptime(line[:23], '%Y-%m-%d %H:%M:%S.%f')
        except ValueError:
            continue
        selection = re.search(r'Session codec selected: (H\.264|H\.265/HEVC)', line)
        opened = re.search(r'Video encoder active: FFmpeg (h264|hevc)_videotoolbox', line)
        selected = selection[1] if selection else ('H.264' if opened[1] == 'h264' else 'H.265/HEVC') if opened else None
        if selected and selected != codec:
            codec = selected
            changed = now
        rate = re.search(r'requested_bps=(\d+) accepted_bps=(\d+)', line)
        if rate:
            confirmed = int(rate[2])
            if confirmed != target:
                target = confirmed
                changed = now
        flow = re.search(r'Video flow 1s:.*submitted/completed (\d+)/(\d+) KiB', line)
        if flow:
            if codec and target and previous_flow and changed <= previous_flow:
                elapsed = (now - previous_flow).total_seconds()
                if 0.5 <= elapsed <= 2:
                    entry = samples.setdefault(codec, {'payload_5s': [], 'transport_1s': []})
                    entry['transport_1s'].append({
                        'time': line[:23], 'target_mbps': target / 1e6,
                        'submitted_mbps': int(flow[1]) * 8192 / elapsed / 1e6,
                        'completed_mbps': int(flow[2]) * 8192 / elapsed / 1e6,
                    })
            previous_flow = now
        payload = re.search(r'Video rate: capture [\d.]+ FPS, encoded ([\d.]+) FPS, (H\.264|H\.265/HEVC) payload (\d+) kbit/s', line)
        if payload and codec == payload[2] and target and changed and (now - changed).total_seconds() >= 5:
            entry = samples.setdefault(codec, {'payload_5s': [], 'transport_1s': []})
            entry['payload_5s'].append({'time': line[:23], 'target_mbps': target / 1e6,
                                      'payload_mbps': int(payload[3]) / 1000,
                                      'encoded_fps': float(payload[1])})
    for entry in samples.values():
        entry['summary'] = {}
        for key, field in [('payload_5s', 'payload_mbps'), ('transport_1s', 'submitted_mbps')]:
            values = entry[key]
            if values:
                entry['summary'][key] = {
                    'samples': len(values), 'peak_mbps': max(v[field] for v in values),
                    'peak_target_ratio': max(v[field] / v['target_mbps'] for v in values),
                    'samples_over_150_percent': sum(v[field] > 1.5 * v['target_mbps'] for v in values),
                }
    return {'file': path.name, 'codecs': samples}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('logs', nargs='+', type=Path)
    args = parser.parse_args()
    print(json.dumps([analyze(path) for path in args.logs], indent=2))
