LetsAssist 0.6.3 — Linux x86_64 development candidate

Validated desktop: Ubuntu 26.10, KDE Plasma/KWin 6.7.5, Wayland, Qt5.
This candidate is for the remaining Windows/macOS peer verification. It is not
an assertion of compatibility with older Ubuntu releases or other compositors.

Extract the complete directory and run ./letsassist. Run ./letsassist --check
for a read-only dependency check. The executable and private libraries must
remain together in bin/. The launcher uses the native Wayland Qt backend.

System runtime packages on the validated Ubuntu release (the application links
OpenSSL 4 / libcrypto.so.4 and this host uses glibc 2.44):
  python3 libqt5pas1 qtwayland5 libssl4 libsecret-1-0 libpipewire-0.3-0t64
  libei1 libva2 libva-drm2 libdrm2 libstdc++6 libxcursor1 kscreen qdbus-qt6
  libkf6config-bin desktop-file-utils
Install the free VAAPI driver appropriate to your GPU through Ubuntu. No GPU
driver, system library, daemon, device permission or firewall rule is bundled.
The app can use software H.264 when hardware encoding is unavailable.

Optional user menu entry (keep the extracted bundle at its chosen location):
  python3 install-desktop.py
Receiver setup on KDE additionally requires an explicitly enabled rule:
  python3 install-desktop.py --enable-receiver
This persistent rule applies only to the LetsAssist Session Indicator window,
so the local suspension button is excluded from screen capture. Private backups
are kept in XDG_STATE_HOME/LetsAssist/private-backups/kde-banner-rule.
Removing the menu entry does not delete identities/settings or the banner rule:
  python3 install-desktop.py --remove
To remove only the owned KDE rule:
  python3 bin/configure-linux-banner-rule.py --remove

Each receiver session requires approval in KDE's screen-sharing dialog after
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
The Linux viewer starts maximized and uses smooth scaling in fit mode. Under
Display, choose "100% (actual size)" to read a larger desktop without shrinking
its text; use the scrollbars to reach the rest. "Fit to window" restores the
complete-desktop view. Text fields have a light-blue outline when focused.
The Linux decoder currently reads hardware frames back to CPU bitmap display;
there is no GPU presentation path. Custom PAC scripts are not supported by the
system proxy portal and fail explicitly. Internet/NetBird requires the usual
application credentials entered in its UI; never place credentials in this file.

LICENSE contains the project AGPLv3 text. licenses/ contains dependency notices;
sources/ contains this candidate's application, dependency sources and recipes.
SHA256SUMS covers regular package files. No test identity, password, clipboard
contents, session log, desktop capture or developer credential is packaged.

Dolphin: after install-desktop.py, open bin/LetsAssist.desktop for the application
icon and launcher. The raw bin/LetsAssist ELF file can retain Dolphin's generic
executable icon. Running install-desktop.py --launcher-only creates just the
adjacent launcher, without a menu entry. Regenerate it if you move the bundle.
