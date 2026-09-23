"""Offline single-frame chroma experiment. Python standard library only."""
import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(argv, log, timeout=120):
    start = time.perf_counter()
    p = subprocess.run([str(a) for a in argv], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=timeout)
    log.write_text(json.dumps([str(a) for a in argv]) + '\n' +
                   p.stderr.decode('utf-8', 'replace'), encoding='utf-8')
    if p.returncode:
        raise RuntimeError(f'Command failed ({p.returncode}): {log.name}')
    return p.stdout, round((time.perf_counter() - start) * 1000, 2)


def probe(exe, path, log):
    raw, _ = run([exe, '-v', 'error', '-select_streams', 'v:0',
                  '-show_streams', '-of', 'json', path], log)
    return json.loads(raw)['streams'][0]


def tool(name, override):
    candidate = ROOT / 'bin' / (name + '.exe')
    value = override or (str(candidate) if os.name == 'nt' and candidate.exists()
                         else shutil.which(name))
    if not value:
        raise RuntimeError(f'{name} missing; install FFmpeg or use --{name} /path/to/{name}')
    return value


def decoded(ffmpeg, clip, fmt, dest, stem):
    raw, _ = run([ffmpeg, '-v', 'error', '-hwaccel', 'none', '-i', clip,
                  '-frames:v', '1', '-pix_fmt', fmt, '-f', 'rawvideo', '-'],
                 dest / f'{stem}-raw.log')
    # Explicit BT.601 limited -> full RGB, identical settings on both platforms.
    run([ffmpeg, '-v', 'error', '-y', '-hwaccel', 'none', '-i', clip,
         '-vf', 'scale=in_color_matrix=bt601:in_range=tv:out_range=pc:flags=bilinear+accurate_rnd,format=rgb24',
         '-frames:v', '1', '-threads', '1', dest / f'{stem}.png'],
        dest / f'{stem}-png.log')
    return hashlib.sha256(raw).hexdigest()


def viewer(folder, prefix=''):
    options = '<option value="original.bmp">Original BGRA</option>'
    for quality in ('qp0', 'crf18'):
        for chroma in ('420', '444'):
            name = f'{chroma}-{quality}'
            options += f'<option value="{prefix}{name}.png">{name}</option>'
    # One selected image, same scroll position and pixel coordinates for A/B.
    html = '''<!doctype html><meta charset="utf-8"><title>LetsAssist Chroma Lab</title>
<style>body{margin:0;background:#252525;color:white;font:16px sans-serif}header{position:sticky;top:0;background:#252525;padding:12px;z-index:2}canvas{display:block}button,select{font:inherit;margin:4px}</style>
<header>Image <select id="choice">OPTIONS</select> Zoom <select id="zoom"><option value="1">1:1 physical pixels</option><option value="4">4x nearest neighbour</option></select>
<div>Compare identical text at identical coordinates. QP0 is lossless in YUV, not RGB. Use CRF18 for the lossy comparison.</div></header>
<canvas id="c"></canvas><script>
const c=document.getElementById('c'),choice=document.getElementById('choice'),zoom=document.getElementById('zoom');let current;
function size(){if(current){c.style.width=(current.naturalWidth*Number(zoom.value)/devicePixelRatio)+'px';c.style.height=(current.naturalHeight*Number(zoom.value)/devicePixelRatio)+'px';c.style.imageRendering=Number(zoom.value)>1?'pixelated':'auto';}}
function load(){let im=new Image();im.onload=()=>{current=im;c.width=im.naturalWidth;c.height=im.naturalHeight;c.getContext('2d').drawImage(im,0,0);size();};im.onerror=()=>alert('Image missing: '+choice.value);im.src=choice.value;}
choice.onchange=load;zoom.onchange=size;window.onresize=size;load();</script>'''.replace('OPTIONS', options)
    (folder / ('compare-mac.html' if prefix else 'compare.html')).write_text(html, encoding='utf-8')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('mode', choices=['encode', 'verify'])
    ap.add_argument('folder', type=Path)
    ap.add_argument('--ffmpeg')
    ap.add_argument('--ffprobe')
    args = ap.parse_args()
    folder = args.folder.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    report = {'schema': 1, 'mode': args.mode, 'platform': platform.platform(),
              'machine': platform.machine(), 'status': 'FAIL', 'cases': []}
    report_name = 'report-windows.json' if args.mode == 'encode' else 'report-mac.json'
    if args.mode == 'encode' and (folder / report_name).exists():
        print('Refusing to replace an existing report; use a new capture directory', file=sys.stderr)
        return 1
    try:
        ffmpeg, ffprobe = tool('ffmpeg', args.ffmpeg), tool('ffprobe', args.ffprobe)
        version, _ = run([ffmpeg, '-version'], folder / ('ffmpeg-' + args.mode + '.log'))
        report['ffmpeg'] = version.decode('utf-8', 'replace')
        original = folder / 'original.bmp'
        if args.mode == 'encode':
            info = probe(ffprobe, original, folder / 'source-probe.log')
            w, h = info['width'], info['height']
            if w % 2 or h % 2:
                raise RuntimeError('Source dimensions must be even; capture script crops at most one edge pixel')
            report.update(width=w, height=h, source_sha256=digest(original),
                          conversion='BGRA -> BT.601 limited YUV directly; same bilinear swscale flags',
                          timing_note='Single-frame process wall time, including startup/conversion/I/O. Not live FPS or encode-only latency.',
                          quality_note='QP0 isolates chroma loss; CRF18 is same CRF, NOT equal bitrate or guaranteed equal visual quality. This standalone CLI does not reproduce the production bridge exactly.')
            for quality in ('qp0', 'crf18'):
                for chroma in ('420', '444'):
                    name, fmt = f'{chroma}-{quality}', f'yuv{chroma}p'
                    clip = folder / f'{name}.mkv'
                    q = ['-qp', '0'] if quality == 'qp0' else ['-crf', '18']
                    _, elapsed = run([ffmpeg, '-hide_banner', '-y', '-benchmark', '-i', original,
                        '-vf', f'scale=in_range=pc:out_range=tv:out_color_matrix=bt601:flags=bilinear+accurate_rnd,format={fmt}',
                        '-frames:v', '1', '-an', '-c:v', 'libx264', '-preset', 'veryfast',
                        '-tune', 'zerolatency', '-threads', '1', '-bf', '0', '-g', '1',
                        *q, '-color_range', 'tv', '-colorspace', 'smpte170m',
                        '-color_primaries', 'smpte170m', '-color_trc', 'smpte170m', clip],
                        folder / f'{name}-encode.log')
                    actual = probe(ffprobe, clip, folder / f'{name}-probe.log')
                    if (actual['pix_fmt'] != fmt or actual.get('color_range') != 'tv'
                            or actual.get('color_space') != 'smpte170m'
                            or actual['width'] != w or actual['height'] != h):
                        raise RuntimeError(f'Unexpected stream format: {actual}')
                    yuv_hash = decoded(ffmpeg, clip, fmt, folder, name)
                    report['cases'].append(dict(name=name, pix_fmt=fmt, stream=actual,
                        file_bytes=clip.stat().st_size, process_ms=elapsed,
                        clip_sha256=digest(clip), decoded_yuv_sha256=yuv_hash,
                        png_sha256=digest(folder / f'{name}.png')))
            viewer(folder)
            for name in ('lab.py', 'Verify-Mac.command'):
                shutil.copy2(ROOT / name, folder / name)
            shutil.copy2(ROOT / 'README.md', folder / 'README.md')
        else:
            baseline = json.loads((folder / 'report-windows.json').read_text(encoding='utf-8'))
            if baseline['status'] != 'PASS' or digest(original) != baseline['source_sha256']:
                raise RuntimeError('Incomplete report or source integrity failure')
            expected = [('420-qp0', 'yuv420p'), ('444-qp0', 'yuv444p'),
                        ('420-crf18', 'yuv420p'), ('444-crf18', 'yuv444p')]
            if [(c['name'], c['pix_fmt']) for c in baseline['cases']] != expected:
                raise RuntimeError('Unexpected case list in baseline report')
            for case in baseline['cases']:
                name, fmt = case['name'], case['pix_fmt']
                clip = folder / f'{name}.mkv'
                if digest(clip) != case['clip_sha256']:
                    raise RuntimeError(f'Clip integrity failure: {name}')
                raw_hash = decoded(ffmpeg, clip, fmt, folder, 'mac-' + name)
                report['cases'].append(dict(name=name, decoded_yuv_sha256=raw_hash,
                    decoded_yuv_matches_windows=raw_hash == case['decoded_yuv_sha256']))
            if not all(c['decoded_yuv_matches_windows'] for c in report['cases']):
                raise RuntimeError('Decoded YUV differs from Windows; inspect decoder versions/logs before visual conclusions')
            viewer(folder, 'mac-')
        report['status'] = 'PASS'
    except Exception as exc:
        report['error'] = str(exc)
        print('FAIL:', exc, file=sys.stderr)
    (folder / report_name).write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(report['status'], folder)
    return 0 if report['status'] == 'PASS' else 1


if __name__ == '__main__':
    sys.exit(main())
