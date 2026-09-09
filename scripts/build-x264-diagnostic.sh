#!/usr/bin/env bash
set -euo pipefail
cd "$1"
if [ ! -f config.mak ]; then
 ./configure --host=x86_64-w64-mingw32 --prefix="$2" --enable-static --disable-cli --disable-opencl --bit-depth=8
fi
shell_path=$(cygpath -ms "$(command -v bash)")
mingw32-make -j8 "SHELL=$shell_path"
mingw32-make "SHELL=$shell_path" install-lib-static install-lib-dev