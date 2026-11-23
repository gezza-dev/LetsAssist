# Third-party notices

The project license text is GNU Affero General Public License version 3.0 in `LICENSE`.
The following notices describe third-party libraries and dependencies used by LetsAssist (`Golang + Fyne`).

## Go runtime and primary Go modules (`go.mod` & `pkg/proxy/go.mod`)

- **Fyne (`fyne.io/fyne/v2` v2.8.2)** — BSD-3-Clause: <https://github.com/fyne-io/fyne>
  Cross-platform desktop GUI toolkit for Windows, macOS, and Linux (Wayland & X11).
- **quic-go (`github.com/quic-go/quic-go` v0.59.1)** — MIT: <https://github.com/quic-go/quic-go>
  Pure-Go QUIC + TLS 1.3 transport (`ALPN = "letsassist-1.0.0"`).
- **Tailcat (`github.com/tailscale/tailcat` v0.8.0) and Tailscale (`tailscale.com`)** — BSD-3-Clause: <https://github.com/tailscale/tailcat>
  In-process userspace WireGuard/magicsock + DERP overlay transport (`internal/transport/tailcat`). Upstream BSD license texts are included in `licenses/tailcat/Tailcat.txt` and `licenses/tailcat/Tailscale.txt` and accompany all distribution packages.
- **coder/websocket (`github.com/coder/websocket` v1.8.15)** — ISC: <https://github.com/coder/websocket>
  WebSocket client used by `pkg/httpws` for Nostr NIP-01 and MQTT-over-WSS rendezvous.
- **godbus/dbus (`github.com/godbus/dbus/v5`)** — BSD-2-Clause: <https://github.com/godbus/dbus>
  Linux D-Bus client used by `pkg/proxy` (`org.freedesktop.portal.ProxyResolver` and `org.freedesktop.secrets`).
- **golang.org/x/{crypto,net,sys,image,text}** — BSD-3-Clause: <https://cs.opensource.google/go/x>
  Ed25519, XChaCha20-Poly1305, HKDF/SHA-256, SOCKS5, and OS system bindings.

## Rust cryptographic static library (`native/crypto`)

Linked statically (`libletsassist_crypto.a`) into the LetsAssist binary:

- **opaque-ke 4.0.1** — Apache-2.0 OR MIT: <https://github.com/facebook/opaque-ke>
  RFC 9807 OPAQUE implementation (Ristretto255 + Argon2).
- **zeroize 1.9.0** — Apache-2.0 OR MIT: <https://github.com/RustCrypto/utils/tree/master/zeroize>
  Clearing sensitive buffers in memory.
- **rust-secp256k1 0.31.1 and secp256k1-sys 0.11.0** (CC0-1.0), with upstream `libsecp256k1` (MIT): <https://github.com/rust-bitcoin/rust-secp256k1>
  Nostr NIP-01 Schnorr event signing and verification.
- **serde_json 1.0.149** — MIT OR Apache-2.0: <https://github.com/serde-rs/json>

Exact transitive versions and checksums are pinned in `native/crypto/Cargo.lock`.

## FFmpeg, x264, and libyuv video runtime (Windows, macOS, and Linux)

LetsAssist uses pinned FFmpeg `9.0.2` (`8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`), `x264` (`0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee`), and `libyuv` (`0faf8dd0e004520a61a603a4d2996d5ecc80dc3f`, BSD-3-Clause):

- **FFmpeg 9.0.2**: <https://github.com/FFmpeg/FFmpeg/tree/n9.0.2>, GPL version 2 or later (`--enable-gpl --enable-libx264`).
  - macOS: `libavcodec.63.dylib`, `libavutil.61.dylib`, `libswscale.10.dylib`, and `libletsassist_video.dylib`.
  - Windows: `avcodec-63.dll`, `avutil-61.dll`, and `letsassist_ffmpeg.dll` (MediaFoundation, D3D11VA, QSV/AMF/NVENC headers where applicable, and `libx264`).
  - Linux: `libavcodec.so.63`, `libavutil.so.61`, `libswscale.so.10`, and `libletsassist_video.so` (NVENC/NVDEC, VAAPI, and `libx264`).
- **x264**: <https://code.videolan.org/videolan/x264/-/tree/0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee>, GPL version 2 or later (`COPYING`).
- **Intel libvpl** (optional Windows x64 dispatcher): <https://github.com/intel/libvpl/tree/674d015bcb294bc39fa276e99a652ea045423e82>, MIT.
- **AMD AMF v1.5.2** (MIT) and **FFmpeg nv-codec-headers n12.0.16.1** (MIT): header-only build inputs when enabled; GPU drivers are never redistributed.

## Linux PAC helper routines (`pkg/proxy/pac`)

`pkg/proxy/pac/pacutils.js` is the JavaScript helper source decoded from `libproxy 0.5.12` (`src/backend/pacutils.h`), originally Mozilla/Netscape code, used under `LGPL-2.1-or-later`. The original copyright/license header is retained in the file and the pinned source URL and SHA-256 hash are recorded in `pkg/proxy/pac/SOURCE.json`. Duktape is supplied by the system `libduktape207` package (MIT license) and is not redistributed as a private library. PipeWire, `libei`, `libsecret`, X11 (`XShm`/`XFixes`/`XTest`/`XRandR`), OpenGL/EGL, and VAAPI remain system dependencies.
