# Ubuntu 26.10 ARM64 package

The `Linux ARM64 Debian package` GitHub Actions workflow builds on a native
`ubuntu-24.04-arm` runner inside an `ubuntu:26.10` ARM64 container. The host runner
provides ARM64 execution; the container provides the Ubuntu 26.10 compiler and
runtime dependencies used by the package. No x86_64 runtime library is reused.

Workflow: `.github/workflows/linux-arm64-deb.yml`. It runs for relevant pushes to
main and the validation branch `codex/linux-arm64-deb`, and supports manual
`workflow_dispatch` once the workflow is available on the default branch.
Artifacts are named `letsassist-ubuntu-26.10-arm64` and retained for 14 days.
They contain the `.deb`, SHA-256 checksum and native ELF audit report. Build logs
are uploaded separately, including on failure. The workflow does not publish a
GitHub Release or install anything on a user's computer.

For a native build on an Ubuntu 26.10 ARM64 machine:

```sh
sudo apt-get update
bash scripts/bootstrap-linux.sh --install
bash scripts/build-linux-all.sh
python3 scripts/verify-linux-deb.py
```

The package is generated at
`artifacts/linux-aarch64/packages/letsassist_<version>_arm64.deb`.
The same scripts continue to generate amd64 packages on x86_64. Architecture
mapping lives in `scripts/linux/linux_arch.py`. Unsupported native architectures
or a mismatch with Debian's host architecture fail rather than relabeling a
binary. Qt include/plugin paths use the native multiarch directory, audit checks
ELF64/AArch64 for ARM64, and Cargo source metadata uses the matching Rust target.

`build-linux-all.sh` builds locked crypto, MsQuic, NetBird/proxy, network,
credential storage, FFmpeg/x264/libyuv, video and PipeWire/input components,
prepares the corresponding source vendors, then compiles the original Qt5 app
and produces the Debian package. `JOBS`, `CARGO_BUILD_JOBS` and `GOMAXPROCS` can
limit memory usage. CI uses two compilation jobs. System packages come from
Ubuntu 26.10; dependency versions are extracted from the resulting ELF files.
No API token, NetBird Setup Key or application identity is needed to compile.

## VM acceptance

Install the downloaded package in an Ubuntu 26.10 ARM64 GNOME Wayland VM on
Apple Silicon:

```sh
sha256sum -c letsassist_<version>_arm64.deb.sha256
sudo apt install ./letsassist_<version>_arm64.deb
letsassist --check
```

On KDE/Plasma, package installation automatically enables the existing banner
capture-exclusion rule for users with an active desktop session. The root
`postinst` drops privileges and requests a transient service from each user's
systemd manager, preserving their environment and custom XDG directories.
The existing rule helper makes a private backup and preserves other KWin rules.
Repeated configuration is idempotent. No rule is written in root's profile.

If no desktop is open during installation, setup is retried at the next KDE
login and before launching the installed app. GNOME requires no KWin rule and
is left unchanged. The package includes the KDE command-line dependencies.
For manual recovery only:

```sh
python3 /usr/lib/letsassist/bin/configure-linux-banner-rule.py --apply
```

Setup does not grant portal consent or start a remote session. Existing user
rules and credentials survive removal of the package. Offline/headless package
installation does not fail merely because a desktop session is unavailable.
The package/session fixtures use a private D-Bus KWin stub and temporary config
directories; they never reconfigure the real compositor or capture the desktop.
The hooks follow the [Debian maintainer-script lifecycle](https://www.debian.org/doc/debian-policy/ch-maintainerscripts.html)
and use [systemd-run user services](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html).

Verify the application menu entry, credentials/settings, a session with Linux
as assistant and as assisted, desktop portal consent, mouse/keyboard Unicode
and AltGr, cursor, clipboard/files in both directions, fullscreen and resolution
changes, suspension/reactivation, diagnostic cleanup and Internet/NetBird.
GNOME does not display a local border, as previously selected for the Linux port.
Configure NetBird credentials in the assistant app when testing Internet access.

CI runs portable core and GNOME adapter fixtures plus package extraction,
checksums, private symlink, desktop entry and native ELF checks. It has no real
Wayland desktop or VAAPI device. Hardware encoder/decoder and GPU presentation
success are not implied by a successful ARM64 build; the VM's exposed graphics
capabilities determine whether those paths are available. Software H.264 and
bitmap presentation must remain usable when VAAPI is unavailable.

The CPU video regression constructs the actual Qt viewer with dense synthetic
text, transfers the decoder's CPU frame lease, clears its source storage and
checks repeated bitmap updates and fullscreen/reset. It also checks that no
OpenGL widget/window is created before an actual GPU frame exists. Qt 5 notes
that adding a QOpenGLWidget enables composition for the whole parent window;
see the [Qt 5 implementation/documentation](https://github.com/qt/qtbase/blob/5.15/src/widgets/kernel/qopenglwidget.cpp#L420).
The presenter therefore defers native creation until its first GPU surface,
and releases the native child on reset. This does not change codec selection.

## ARM64 file-opening flags

Free Pascal 3.2.2 exposes the generic Linux `O_NOFOLLOW` value on aarch64, but
Linux arm64 overrides it to `0x8000` in `arch/arm64/include/uapi/asm/fcntl.h`.
`LetsAssistLinuxFileFlags` supplies the architecture-correct flag for settings,
file reads and wallpaper files/locks. The existing unsafe-path settings test
must pass on ARM64 as well as amd64; this protection is not skipped in CI.
