#!/usr/bin/env bash
set -euo pipefail
cd "$1"
shell_path=$(cygpath -ms "$(command -v bash)")
mingw32-make -j8 "SHELL=$shell_path" "${@:2}"
