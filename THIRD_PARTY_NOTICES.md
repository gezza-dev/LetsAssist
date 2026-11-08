# Third-party notices

## Private Intel VPL dispatcher in application packages from 0.3.227

- Source: https://github.com/intel/libvpl/tree/674d015bcb294bc39fa276e99a652ea045423e82
- License: MIT; full text in sources/Intel-VPL-LICENSE.txt.
- Built from source by scripts/build-private-vpl.ps1 and distributed as
  ffmpeg/libvpl.dll alongside FFmpeg, with sources/libvpl-source.tar.gz.
- This dispatcher discovers driver implementations; GPU drivers are not bundled.
- Windows system libraries/UCRT remain OS dependencies. Compiler runtimes are
  linked statically; no system dispatcher is copied into the package.

## FFmpeg/QSV diagnostic tool (separate from application runtime)

- BtbN FFmpeg LGPL shared build `n8.1.2-51-g7ba069f4f1`, 2026-09-08.
- FFmpeg libraries report LGPL version 3 or later; the diagnostic ZIP includes
  the LGPL text and the GPLv3 text it incorporates.
- Source: <https://github.com/FFmpeg/FFmpeg/tree/7ba069f4f1>
- Binary build and dependency recipes: <https://github.com/BtbN/FFmpeg-Builds>
- Pinned archive/hash, runtime configuration and packaging are documented in
  `docs/ffmpeg-diagnostic-tool.md` and `scripts/build-ffmpeg-diagnostics.ps1`.
- Intel libvpl headers at `674d015bcb294bc39fa276e99a652ea045423e82` are used for
  the public QSV frame-pool structure; their license accompanies the diagnostic.
- No FFmpeg libraries are added to the LetsAssist application distribution by
  this diagnostic work.
- Diagnostic v2/v3/v4 additionally includes a separate minimal FFmpeg build from the
  same upstream revision, under LGPL 2.1 or later. Its source patch and build
  recipes accompany the package in `experiment/`. The patch adds a diagnostic
  output-allocation option and reports native synchronization/reset results. V4 also logs native negotiation and reads back frame-size limits and low-delay BRC at open and reset.
  This build uses the system Intel VPL dispatcher and does not distribute it.

The project license text is AGPL version 3 in LICENSE. The following notices
describe third-party dependencies and retained historical packages.

## MsQuic 2.5.8

- Source: <https://github.com/microsoft/msquic>
- License: MIT
- Use: QUIC/TLS transport through the Schannel and OpenSSL Windows packages

The OpenSSL package includes OpenSSL under the Apache License 2.0. Its complete upstream notices are
distributed in the pinned NuGet package and must accompany any future distributable release package.

## opaque-ke 4.0.1

- Source: <https://github.com/facebook/opaque-ke>
- License: Apache License 2.0 OR MIT License
- Use: RFC 9807 OPAQUE implementation

## zeroize 1.9.0

- Source: <https://github.com/RustCrypto/utils/tree/master/zeroize>
- License: Apache License 2.0 OR MIT License
- Use: clearing sensitive buffers

The full, exact Rust dependency graph and package checksums are recorded in
`native/crypto/Cargo.lock`. Distributable license-text packaging must be reviewed before any release.

### AMD AMF and NVIDIA encoder headers (0.3.229)
The FFmpeg build enables AMD AMF and NVIDIA NVENC using pinned header packages:
AMF v1.4.36 (MIT, LICENSE.txt) and FFmpeg nv-codec-headers n12.0.16.1
(per-file MIT license notices). The full distribution includes these headers,
AMD's license and the nv-codec-headers README in sources/encoder-headers.tar.gz
and the accompanying sources/* notice files. GPU driver libraries are loaded
at runtime from the user's driver installation and are not redistributed.

### Experimental Quick Tunnel rendezvous

- cloudflared 2026.9.1: https://github.com/cloudflare/cloudflared/tree/2026.9.1
  (Apache-2.0). Included only in the Quick Tunnel preview, with its license.
- gorilla/websocket v1.5.3: https://github.com/gorilla/websocket/tree/v1.5.3
  (BSD-2-Clause). Used by the local experimental rendezvous server in the Go
  bridge. Its license is included in the preview's sources directory.

## Public rendezvous native support (0.5.2 preview)

- rust-secp256k1 0.31.1 and secp256k1-sys 0.11.0 (CC0-1.0), with
  upstream libsecp256k1 (MIT): https://github.com/rust-bitcoin/rust-secp256k1
- serde_json 1.0.149 (MIT OR Apache-2.0): https://github.com/serde-rs/json
- Integrated in letsassist_crypto.dll, not additional runtime DLLs. Exact
  transitive versions/checksums are in native/crypto/Cargo.lock.
- License texts for the compiled Rust dependency graph accompany the preview
  in sources/CRYPTO-DEPENDENCIES.txt.
- Cloudflared is not included or used by the 0.5.2 runtime. Its older notice
  above describes the retained historical packages only.

## Current FFmpeg runtime (Windows and macOS)

The current FFmpeg 9.0.2 build recipes for Windows and macOS include libx264 as a private static dependency,
in addition to VideoToolbox and the H.264/HEVC CPU decoders. x265 is not built
or linked; HEVC software decoding uses FFmpeg's native decoder.

- FFmpeg: https://github.com/FFmpeg/FFmpeg/tree/n9.0.2, GPL version 2 or later
  with --enable-gpl --enable-libx264 (formerly LGPL-only).
- x264: https://code.videolan.org/videolan/x264/-/tree/0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee,
  GPL version 2 or later; upstream COPYING.

The local test package includes license texts and pinned sources alongside the
app, including the FFmpeg adaptations and reproduction scripts:
scripts/build-macos-software-codecs.sh, scripts/build-macos-ffmpeg.sh and
scripts/prepare-macos-vt-rate.py. Source and notice obligations continue to apply
to future distributions.

The official release archive is pinned by SHA256
`8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e`.
macOS: libavcodec 63.1.102, libavutil 61.1.102 and libswscale 10.1.102.
Windows: avcodec-63.dll and avutil-61.dll, with the existing QSV/AMF/NVENC
rate adaptations and private VPL dispatcher. Historical diagnostic notices
above describe their original packages, not the current runtime.

The Windows 0.6.3 build uses AMF v1.5.2 headers (MIT, LICENSE.txt), pinned to
eadd00804d5f7e5cd8c85d540073198312870776, as required by FFmpeg 9.0.2.
The NVIDIA header revision remains n12.0.16.1. Both header packages and their
notices are included in the distribution's sources directory.


## Linux 0.6.3 candidate

The Linux runtime uses the same pinned FFmpeg 9.0.2/x264 versions, plus the
pinned libyuv source in dependencies/linux-video.lock.json (BSD-3-Clause).
FFmpeg is built with --enable-gpl --enable-libx264; VAAPI uses the system GPU
driver. MsQuic 2.5.8 uses its pinned quictls submodule (Apache-2.0), statically
linked into the private transport library. No GPU driver is redistributed.

The candidate package includes complete dependency license/notice texts,
the exact application source snapshot and build recipes, Rust vendored sources,
Go vendored packages with the tracked NetBird overlay, and the pinned
MsQuic/quictls, FFmpeg, x264 and libyuv sources. FPC/Lazarus runtime notices and
linking exceptions accompany the application. Qt5Pas, Qt, PipeWire, libei,
libsecret, OpenSSL, VAAPI and the C/C++ runtimes remain system dependencies.
The development package is assembled by scripts/package-linux.py; no test
identity, credentials, clipboard contents, desktop images or session logs are
included. See its README-LINUX.txt for the validated desktop and remaining
cross-platform peer checks.

### Linux PAC helper routines

`native/linux/pac/pacutils.js` is the JavaScript helper source decoded from
libproxy 0.5.12's `src/backend/pacutils.h`, originally Mozilla/Netscape code,
used under LGPL-2.1-or-later. The original copyright/license header is retained
in the file and the pinned source URL and hash are in `SOURCE.json`. The
package includes the LGPL-2.1 text. Duktape is supplied by Ubuntu's system
`libduktape207` package (MIT license); it is not redistributed as a private
library. Qt/OpenGL/EGL and VAAPI remain system dependencies.
