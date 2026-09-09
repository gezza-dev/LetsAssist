#!/usr/bin/env bash
set -euo pipefail
cd "$1"

 ./configure --host=x86_64-w64-mingw32 --prefix="$2" --enable-static --disable-cli --disable-opencl --bit-depth=8
shell_path=$(cygpath -ms "$(command -v bash)")
mingw32-make -j8 "SHELL=$shell_path"
mingw32-make "SHELL=$shell_path" install-lib-static install-lib-dev