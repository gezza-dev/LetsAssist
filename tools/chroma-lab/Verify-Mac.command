#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
python3 ./lab.py verify . "$@"
echo "Open compare-mac.html and compare the same text in all four images."
