#!/bin/bash
# Packaged Universal fixture: no screen permissions, network or user settings.
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/LetsAssist.app"
bench="$PWD/Tools/MacSoftwareCodecBenchmarks"
[[ -x "$bench" && -d "$app" ]] || { echo 'Extract the complete test package before running this command.'; exit 1; }
mkdir -p Results
run_dir=$(mktemp -d "$PWD/Results/software-rate-$(date +%Y%m%d-%H%M%S)-XXXXXX")
{
 sw_vers
 uname -m
 sysctl -n machdep.cpu.brand_string
 echo 'Software codecs only: synthetic moving desktop, 30 frames per case, 1280x720 and 2560x1440; targets 2 and 6 Mbps.'
 echo 'CPU capacity benchmark. These are not the delivered FPS of a network session.'
} > "$run_dir/system.txt"
echo 'Confronto H.264/H.265 software. Non viene letto lo schermo e non servono permessi macOS.'
echo 'Per dati confrontabili, chiudi LetsAssist e altre applicazioni che impegnano la CPU.'
"$bench" "$app/Contents/Frameworks/libletsassist_video.dylib" 30 > "$run_dir/rate.csv" 2> "$run_dir/native.log"
cat "$run_dir/rate.csv"
echo "Risultati salvati in: $run_dir"
if [[ -t 0 ]]; then read -r -p 'Premi Invio per chiudere.'; fi
