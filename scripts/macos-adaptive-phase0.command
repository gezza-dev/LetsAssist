#!/bin/bash
set -eu
cd "$(dirname "$0")"
if ! command -v python3 >/dev/null 2>&1; then
  echo 'Per il benchmark serve Python 3. LetsAssist.app può comunque essere aperta direttamente.'
  read -r -p 'Premi Invio per terminare. ' answer
  exit 1
fi
python3 Phase-0.py
read -r -p 'Premi Invio per terminare. ' answer
