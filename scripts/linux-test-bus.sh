#!/usr/bin/env bash
# Source from a local fixture after setting its private build output directory.
if ! command -v dbus-daemon >/dev/null; then
  # The desktop can use dbus-broker. Extract the official daemon only for the
  # private fixture, without installing it or replacing the desktop bus.
  mkdir -p "$out/dbus-fixture"
  if [[ ! -x "$out/dbus-fixture/root/usr/bin/dbus-daemon" ]]; then
    (
      cd "$out/dbus-fixture"
      apt-get download dbus-daemon
      packages=(dbus-daemon_*.deb)
      [[ ${#packages[@]} == 1 ]]
      dpkg-deb -x "${packages[0]}" root
    )
  fi
  export PATH="$out/dbus-fixture/root/usr/bin:$PATH"
fi
