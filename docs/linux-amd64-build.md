# Ubuntu 26.10 amd64 package

The `Linux amd64 Debian package` GitHub Actions workflow builds natively on an
`ubuntu-24.04` x86_64 runner inside an `ubuntu:26.10` container. The container
provides the Ubuntu 26.10 toolchain and runtime dependencies used by the package.

Workflow: `.github/workflows/linux-amd64-deb.yml`. It runs automatically for
relevant pushes to `main` and can also be started manually from Actions using
`workflow_dispatch`. Its concurrency group is separate from the
[ARM64 workflow](linux-arm64-build.md), so both architectures can build at once.

The workflow builds all native libraries and the Qt5 application, then generates
the Debian package. It checks the native architecture, GNOME and package-setup
fixtures, portable core tests, session indicator, video scaling and live-theme
fixtures. Package verification checks extraction, checksums, ELF dependencies,
corresponding sources and desktop integration.

The downloadable artifact `letsassist-ubuntu-26.10-amd64` contains the `.deb`, its
SHA-256 checksum and the native runtime audit report. Packages are retained for
14 days; separate build logs are retained for 7 days and uploaded even on failure.
The workflow does not publish a GitHub Release or install the app on a computer.

For a native build on Ubuntu 26.10 amd64:

```sh
sudo apt-get update
bash scripts/bootstrap-linux.sh --install
bash scripts/build-linux-all.sh
python3 scripts/verify-linux-deb.py
```

The generated package is
`artifacts/linux-x86_64/packages/letsassist_<version>_amd64.deb`.
CI has no real Wayland desktop or VAAPI device; real desktop, input, hardware
codec and GPU presentation checks remain separate from the automated build.
