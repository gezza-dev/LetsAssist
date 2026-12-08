# LetsAssist

<p align="center">
  <kbd>&nbsp;<strong>English</strong>&nbsp;</kbd>
  <a href="docs/README.it.md"><kbd>&nbsp;Italiano&nbsp;</kbd></a>
  <a href="docs/README.de.md"><kbd>&nbsp;Deutsch&nbsp;</kbd></a>
  <a href="docs/README.es.md"><kbd>&nbsp;Español&nbsp;</kbd></a>
  <a href="docs/README.fr.md"><kbd>&nbsp;Français&nbsp;</kbd></a>
  <a href="docs/README.pt.md"><kbd>&nbsp;Português&nbsp;</kbd></a>
</p>

LetsAssist is an open-source remote assistance app written in Go with Fyne for Windows (x64 and ARM64), macOS (Universal for Apple Silicon and Intel, macOS 13.0+), and Linux (Ubuntu/Debian amd64 and arm64, Wayland and X11).

## Screenshots

| Windows | macOS | Linux |
| :---: | :---: | :---: |
| ![LetsAssist main window on Windows](docs/screenshots/windows.png) | ![LetsAssist main window on macOS](docs/screenshots/macos.png) | ![LetsAssist main window on Linux](docs/screenshots/linux.png) |

## Why LetsAssist exists

Remote assistance should be straightforward to start and easy to understand. LetsAssist embeds [Tailcat](https://github.com/tailscale/tailcat) directly inside the app so two computers can reach each other over the internet without opening router ports, creating accounts, or managing API keys. It tries a direct peer-to-peer connection first and automatically falls back to encrypted DERP relays when a direct route is not available.

On a local network, LetsAssist finds peers directly and connects over QUIC without needing internet access at all.

## Free to use, without a subscription

LetsAssist is free for both personal and professional use, with no subscription, paid tier, or usage limit.

Because LetsAssist relies on peer-to-peer connections and existing open infrastructure rather than operating its own central media servers, you can run support sessions without signing up for an account or paying per seat.

## How a connection works

Finding the other computer, creating a network path, authenticating the session, and carrying screen and control data are handled as separate steps:

- **Discovery ([Nostr](https://github.com/nostr-protocol/nostr), with [MQTT](https://mqtt.org/) over WSS as a fallback):** Helps the two apps find each other and exchange temporary connection details over WebSockets (TLS), including through HTTP/HTTPS, SOCKS5, and PAC/WPAD proxies. Built-in public Nostr relays and MQTT-over-WSS brokers are used by default, and custom relays can be added in Settings. Signaling messages are signed and encrypted end to end with XChaCha20-Poly1305. Screen updates and files never travel over this channel.
- **Network path ([Tailcat](https://github.com/tailscale/tailcat)):** Sets up a temporary WireGuard tunnel between the two computers, using a direct peer-to-peer route whenever possible and falling back to encrypted DERP relays behind strict NATs or corporate proxies.
- **Session transport (QUIC with TLS 1.3):** Carries screen video, keyboard and mouse input, cursor updates, clipboard text, and file transfers over an encrypted QUIC connection, whether over a LAN or across the internet.
- **Password authentication (OPAQUE, RFC 9807):** Verifies the one-time password using a mutual password-authenticated key exchange bound to the TLS session before any screen, input, clipboard, or file channel is opened.

## What you can do with LetsAssist

- **Share a screen and give remote control.** Troubleshoot an issue, change a setting, or walk someone through a task using hardware-accelerated H.264 and HEVC video with adaptive quality, plus a software fallback when hardware encoding is unavailable.
- **Stay in control of your session.** The person receiving help sees a clear border and status indicator while their screen is shared, keeps automatic priority whenever they move their physical mouse, and can end the session locally at any time by pressing `Escape`.
- **Send and receive files.** Transfer one or more files in either direction and track progress from the file transfer window.
- **Copy and paste text.** Share links, commands, or short notes through plain-text clipboard sync.
- **Adjust the remote view.** Switch to full screen, adjust display scaling and video quality, open the session monitor to inspect connection stats, and use the interface in English, Italiano, Deutsch, Español, Français, or Português.

## Start a session

1. Open LetsAssist on both computers. Neither person needs an account or a token.
2. Ask the person receiving help to share their **12-digit LetsAssist ID** and **one-time password** privately.
3. On the computer providing help, enter the ID and then the password when prompted.

## Building from source

```bash
# Build the static Rust cryptography library (OPAQUE / Nostr)
cargo build --manifest-path native/crypto/Cargo.toml --release --locked

# Run tests across the workspace and proxy module
go test -race ./...
go test -C pkg/proxy -race ./...

# Build the desktop application
go build -trimpath ./cmd/letsassist
```

Packaging scripts for each platform are located in `scripts/`:

- **macOS Universal (`.app` and `.dmg`, macOS 13.0+):** `scripts/build-macos-preview.sh` and `scripts/package-macos-universal.sh`
- **Linux Ubuntu/Debian (`.deb`, `amd64` and `arm64`, Wayland and X11):** `scripts/build-linux-all.sh` and `scripts/package-linux-deb.py`
- **Windows (`x64` and `arm64` runtime and single-file portable `.exe`):** `scripts/build-windows-x64.ps1`, `scripts/build-windows-arm64.ps1`, and `scripts/package-portable.ps1`

## License

LetsAssist is licensed under the [GNU Affero General Public License v3.0](LICENSE). Third-party license notices are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
