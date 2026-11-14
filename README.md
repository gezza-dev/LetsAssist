# LetsAssist

LetsAssist is an open-source remote assistance application for Windows (`x64` and `ARM64`), macOS (`Universal`: Apple Silicon + Intel, macOS 13.0+) and Linux (`Ubuntu/Debian` `amd64` and `arm64`, Wayland and X11). Written in **Golang** with **Fyne (`fyne.io/fyne/v2`)** for the cross-platform UI, it lets you view another person’s screen, control their computer when needed, synchronize plain-text clipboard content, and exchange files during a support session — while maintaining full wire-protocol compatibility with LetsAssist `1.0.0`.

## Why LetsAssist exists

LetsAssist focuses on making remote assistance simple, fast, and transparent:

- **Zero-account peer-to-peer Internet connectivity via Tailcat.** LetsAssist embeds [Tailcat](https://github.com/tailscale/tailcat) directly in-process to negotiate WireGuard/magicsock peer-to-peer routes across NATs and automatically fall back to encrypted DERP relays when a direct route is unavailable — without requiring either user to open router ports, create accounts, or manage API tokens.
- **Direct LAN sessions without Internet access.** On a local network, LetsAssist discovers peers directly (`LA-LAN1` / `LA-ID1`) and connects over QUIC with zero external dependencies.
- **Free for personal and professional use.** LetsAssist has no subscription, paid tier, or usage cap.

## How a connection works

Finding the peer, establishing a network path, authenticating, and carrying media/control are cleanly separated:

- **Rendezvous ([Nostr](https://github.com/nostr-protocol/nostr) with [ntfy](https://ntfy.sh/) fallback):** Helps peers exchange ephemeral session descriptors over WSS/HTTPS using `pkg/httpws` and `pkg/proxy` (supporting HTTP `CONNECT`, HTTPS TLS proxies, SOCKS5 RFC 1928/1929, and PAC/WPAD). Signaling payloads are authenticated and encrypted end-to-end with **XChaCha20-Poly1305**.
- **Overlay Network (`internal/transport/tailcat`):** Establishes an ephemeral userspace WireGuard tunnel (`magicsock` + DERP fallback, including enterprise proxy tunneling via `pkg/proxy.LocalAdapter`).
- **Transport (`internal/transport/quic` via `quic-go`):** Carries all session streams (`LAS1` control, `LAV1` video, `LAI1` input, `LAC2` cursor, file transfer, and diagnostics) over **QUIC + TLS 1.3** (`ALPN = "letsassist-1.0.0"`).
- **Mutual Password-Authenticated Key Exchange (`internal/crypto`):** Authenticates the one-time password using **RFC 9807 OPAQUE** (Ristretto255 + Argon2 via static Rust `opaque-ke` `libletsassist_crypto.a`) bound to TLS 1.3 channel exporters before any screen, input, clipboard, or file stream is admitted.

## Key Features

- **Hardware-accelerated H.264 & HEVC screen sharing** with adaptive bitrate/FPS (`VideoToolbox` + `ScreenCaptureKit` on macOS, `DXGI OutputDuplication` + MediaFoundation/QSV/AMF/NVENC/D3D11VA on Windows, Wayland `ScreenCast` Portal/PipeWire + `XShm` X11 + `VAAPI` on Linux, plus `libx264` software fallback).
- **Local user control & safety:** Visible screen-sharing border and local pause/disconnect indicator (excluded from capture where supported by the OS), plus automatic 500 ms physical mouse priority override for the assisted user.
- **Bidirectional file transfer & plain-text clipboard sync** with strict path traversal, symlink/reparse-point, ADS, and filesystem safety checks.
- **Multi-language UI** (`English`, `Italiano`, `Deutsch`, `Español`, `Français`, `Português`) embedded directly in the binary.

## Start a session

1. Open LetsAssist on both computers (neither participant needs an account or token).
2. Ask the person receiving help to share their **12-digit LetsAssist ID** and **one-time password** privately.
3. On the computer providing help, enter the ID and password to connect.

## Building & Testing

```bash
# Build static Rust OPAQUE/Nostr crypto library
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Run unit & race tests across the workspace and independent proxy module
go test -race ./...
go test -C pkg/proxy -race ./...

# Build the desktop application
go build -trimpath ./cmd/letsassist
```

Platform packaging recipes live in `scripts/`:
- **macOS Universal (`.app` / `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` and `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` & `arm64`, Wayland + X11):** `scripts/build-linux-all.sh` and `scripts/package-linux-deb.py`
- **Windows (`x64` & `arm64` runtime + single-file Portable `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1`, and `scripts/package-portable.ps1`

LetsAssist is licensed under the [GNU Affero General Public License v3.0](LICENSE).
