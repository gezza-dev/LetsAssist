LetsAssist 1.0.1 — Linux x86_64 / ARM64 (Wayland and X11)

Desktop support:
- Wayland (KDE Plasma / KWin, GNOME, wlroots compositors supporting XDG Desktop Portal ScreenCast + RemoteDesktop/libei)
- X11 (XShm screen capture, XFixes cursor capture, XTest + XKB input injection, XRandR display modes, XShape click-through border & Xlib local indicator)
- Built with Golang + Fyne (zero Qt5 dependency).

Extract the complete directory and run ./letsassist, or install the native .deb package:
  sudo apt install ./LetsAssist-1.0.1-linux-ubuntu-<amd64|arm64>.deb
Run ./letsassist --check for a read-only ELF and runtime dependency preflight.

System runtime packages on Ubuntu/Debian:
  python3 python3-gi libsecret-1-0 libpipewire-0.3-0t64 libei1 libva2
  libva-drm2 libdrm2 libstdc++6 libx11-6 libxext6 libxfixes3 libxtst6
  libxrandr2 libxcursor1 libxinerama1 libxi6 libxxf86vm1 libgl1 libegl1
  libpango-1.0-0 libpangocairo-1.0-0 libcairo2
  libduktape207 xdg-desktop-portal qdbus-qt6 libkf6config-bin
AMD and Intel hardware video uses the system VAAPI driver. NVIDIA hardware
video uses NVENC and NVDEC through the system NVIDIA driver libraries.
The app automatically falls back to software H.264 (libx264) when hardware encoding is unavailable.

Optional user menu entry for an extracted archive:
  python3 install-desktop.py
Receiver KWin capture-exclusion rule setup on KDE (enabled automatically by the .deb package):
  python3 install-desktop.py --enable-receiver
To remove the desktop menu entry:
  python3 install-desktop.py --remove
To remove only the owned KDE KWin rule:
  python3 bin/configure-linux-banner-rule.py --remove

Connectivity & Proxy:
- Internet overlay connectivity uses embedded Tailcat (WireGuard + DERP fallback) with Nostr/MQTT rendezvous — no external account or setup key is required.
- Direct LAN connectivity works without Internet access.
- Custom HTTP/HTTPS PAC scripts are evaluated in an isolated Duktape process with bounded download size, strict timeouts, and fail-closed single-route selection.

LICENSE contains the GNU AGPLv3 text. THIRD_PARTY_NOTICES.md and licenses/ contain complete third-party dependency notices, and sources/ contains the corresponding source archive and offline build recipe (scripts/build-linux-source-snapshot.sh).
