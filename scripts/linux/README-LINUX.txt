LetsAssist 0.7.0 — Linux x86_64 / ARM64 development candidate

Validated desktop: Ubuntu 26.10, KDE Plasma/KWin 6.7.5, Wayland, Qt5.
GNOME Wayland adapters are implemented; field validation is in progress.
This candidate is for the remaining Windows/macOS peer verification. It is not
an assertion of compatibility with older Ubuntu releases or other compositors.

Extract the complete directory and run ./letsassist. Run ./letsassist --check
for a read-only dependency check. The executable and private libraries must
remain together in bin/. The launcher uses the native Wayland Qt backend.

System runtime packages on the validated Ubuntu release (the application links
OpenSSL 4 / libcrypto.so.4 and this host uses glibc 2.44):
  python3 libqt5pas1 qtwayland5 libssl4 libsecret-1-0 libpipewire-0.3-0t64
  libei1 libva2 libva-drm2 libdrm2 libstdc++6 libxcursor1 kscreen qdbus-qt6
  libkf6config-bin desktop-file-utils python3-gi gsettings-desktop-schemas
  libduktape207 libegl1 libgles2
Install the free VAAPI driver appropriate to your GPU through Ubuntu. No GPU
driver, system library, daemon, device permission or firewall rule is bundled.
The app can use software H.264 when hardware encoding is unavailable.

Optional user menu entry (keep the extracted bundle at its chosen location):
  python3 install-desktop.py
Receiver setup for an extracted bundle on KDE requires an explicitly enabled rule
(the Debian package enables this automatically):
  python3 install-desktop.py --enable-receiver
This persistent rule applies only to the LetsAssist Session Indicator window,
so the local suspension button is excluded from screen capture. Private backups
are kept in XDG_STATE_HOME/LetsAssist/private-backups/kde-banner-rule.
GNOME uses suspension/reactivation from the main window, without an overlay
banner or persistent compositor rule. The main window minimizes during a session
and restores after cleanup, including diagnostic-log delivery. GNOME resolution changes preserve logical/physical layout mode; mirrored
monitor groups are not changed. GNOME wallpaper settings apply to the desktop
as a whole; temporary image overrides are restored without overwriting newer
user choices.
Removing the menu entry does not delete identities/settings or the banner rule:
  python3 install-desktop.py --remove
To remove only the owned KDE rule:
  python3 bin/configure-linux-banner-rule.py --remove

Each receiver session requires approval in the desktop screen-sharing dialog after
authentication. Choose the same monitor selected in LetsAssist's settings.
Remote clicks and wheel events over the local banner are ignored. A local click
suspends/reactivates control. A Wayland drag may retain the pointer until release.
Plain-text clipboard uses the OS portal on the receiver and Qt on the assistant;
Wayland limits clipboard offers according to focus. No clipboard text injection
is substituted for keyboard input. Cursor metadata is transmitted separately.

File transfer accepts ordinary files on known local filesystems. Network, FUSE
and unknown filesystem types are unavailable under the local-files-only policy.
Display-mode and wallpaper controls use KDE's public interfaces. Unsupported
controls are unavailable. A selected monitor's wallpaper is restored only while
the temporary override still belongs to this session. An interrupted override
has a private recovery journal and is recovered at the next app startup.
The Linux viewer opens in a window and fits the complete remote desktop
proportionally; fullscreen and remote resolution commands remain available.
Text fields have a light-blue outline when focused.
On GNOME with Qt5, video uses a separate native OpenGL surface while window
controls remain raster based, avoiding the fullscreen composition failure.
On GNOME and KDE, supported VAAPI NV12 frames can be displayed directly through
EGL DMA-BUF without CPU readback. Unsupported formats/devices or renderer failures
use bitmap presentation. LETSASSIST_LINUX_CPU_PRESENTATION=1 forces the compatible
bitmap path from startup while retaining hardware decoding.
The Linux presenter creates its native OpenGL child only when an actual decoded
GPU surface arrives. Software-decoded frames use the Qt bitmap path; resetting
the session releases the native child before the next session's frames.
H.264 and HEVC hardware plus H.264 software follow
the same encoder policy as Windows/macOS; HEVC software is intentionally absent.
Custom HTTP/HTTPS PAC scripts are supported with verified TLS, bounded download
size, isolated Duktape evaluation, DNS helpers, time/memory limits and exactly
one selected route. Script/route errors never fall back to a direct connection. Internet/NetBird requires the usual
application credentials entered in its UI; never place credentials in this file.

LICENSE contains the project AGPLv3 text. licenses/ contains dependency notices;
sources/ contains this candidate's application, dependency sources and recipes.
SHA256SUMS covers regular package files. No test identity, password, clipboard
contents, session log, desktop capture or developer credential is packaged.

Dolphin: after install-desktop.py, open bin/LetsAssist.desktop for the application
icon and launcher. The raw bin/LetsAssist ELF file can retain Dolphin's generic
executable icon. Running install-desktop.py --launcher-only creates just the
adjacent launcher, without a menu entry. Regenerate it if you move the bundle.

Assisted-screen status border: red #FF0000 while remote control is active,
green #00B400 while suspended, 3 logical pixels thick and input-transparent.
KDE uses four separate thin edge windows, never a fullscreen overlay.
The application prepares exact-title KWin placement/capture-exclusion rules
for the four edges of the authorized monitor before displaying them.
GNOME does not show a border, because it would also appear in the shared video.

Debian package: bash scripts/build-linux-app.sh automatically builds
artifacts/linux-<native-machine>/packages/letsassist_<version>_<deb-arch>.deb after a successful
compile. Requires dpkg-dev on the build machine. To package an existing build:
  python3 scripts/package-linux-deb.py
The package includes the audited runtime, desktop entry, icons, licenses and
corresponding source archives. Install with apt install ./letsassist_<version>_<deb-arch>.deb.
System dependencies/version bounds are derived from the actual binaries; this
build is not a general-purpose package for older Ubuntu releases.
On KDE, the Debian postinst enables only the owned local banner rule for active
users, with their privileges and session environment. Other profiles are handled
at KDE login or installed-app launch. The existing helper preserves other KWin
rules and private backups; repeat installs do not duplicate the rule. GNOME
settings and application credentials are unchanged. Headless/offline installation
defers this session step without failing. Package removal retains user rules.
To repair the KDE rule manually if needed:
  python3 /usr/lib/letsassist/bin/configure-linux-banner-rule.py --apply
For source-snapshot reconstruction only, LETSASSIST_SKIP_DEB=1 disables recursive
packaging; normal developer builds generate the .deb by default.

ARM64 CI/build and Ubuntu 26.10 GNOME VM test instructions: docs/linux-arm64-build.md.
ARM64 build support is separate from real desktop/hardware acceptance.
