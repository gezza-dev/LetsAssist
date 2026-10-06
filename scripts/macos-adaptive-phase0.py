#!/usr/bin/env python3
"""Run the separate native benchmark with a process watchdog; never alter settings."""
import datetime, hashlib, json, os, platform, subprocess, sys
from pathlib import Path
root=Path(__file__).resolve().parent
if subprocess.run(['/usr/bin/pgrep','-x','LetsAssist'],stdout=subprocess.DEVNULL).returncode==0:
    raise SystemExit('Chiudi tutte le copie di LetsAssist prima del benchmark, poi ripeti.')
results=root/'Results'/datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
results.mkdir(parents=True)
context={'macOS':platform.mac_ver()[0],'process_arch':platform.machine(),
         'cpu':subprocess.check_output(['/usr/sbin/sysctl','-n','machdep.cpu.brand_string'],text=True).strip(),
         'phase':'0 diagnostic only','resolution':'2304x1440','target_bps':2000000,'nominal_fps':60,
         'pictures':180,'async_capacity':16,'process_timeout_seconds':45,'results':[]}
paths=[root/'Native-VT-Benchmark']+list((root/'LetsAssist.app/Contents/Frameworks').glob('*.dylib'))
context['sha256']={p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
print('Fase 0: benchmark sintetico VideoToolbox. Non viene acquisito lo schermo.',flush=True)
for codec in ('h264','hevc'):
    for mode in ('serial','async'):
        log=results/f'{codec}-{mode}.txt'
        print(f'{codec} / {mode} ...',flush=True)
        with log.open('w') as output:
            try:
                status=subprocess.run([str(root/'Native-VT-Benchmark'),codec,mode],stdout=output,stderr=subprocess.STDOUT,timeout=45).returncode
            except subprocess.TimeoutExpired:
                output.write('\nRESULT PROCESS WATCHDOG 45s: subprocess terminated; synchronous driver calls cannot be canceled safely in-process.\n')
                status='timeout'
        context['results'].append({'codec':codec,'mode':mode,'status':status,'log':log.name})
        explanation='completo, senza scarti' if status==0 else 'verificare scarti, configurazione o timeout nel log'
        print(f'  Esito {status} ({explanation}); log {log.name}',flush=True)
(results/'context.json').write_text(json.dumps(context,indent=2)+'\n')
print(f'Risultati: {results}',flush=True)
print('Ora esegui la sessione diagnostica tra i due Mac con le copie incluse nei pacchetti Fase 0.',flush=True)
