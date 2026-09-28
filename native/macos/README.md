# macOS video decoder

## User credentials in Settings.json

`letsassist_user_vault.swift` retains its bounded C ABI as the macOS user-session
protection backend. Shared Settings/proxy policies decide when credentials are
needed. Windows retains its existing protection backend. This user store is
separate from any future pre-login service; the TLS certificate/key store is
unchanged.

`~/Library/Application Support/LetsAssist/settings.json` contains the
`macosUserSecrets` version 2 section: the opaque Secure Enclave key representation,
encrypted signing identity, separately encrypted NetBird PAT/Setup Key values,
and an authenticated index. Proxy passwords remain in the original shared proxy
fields as `mac-se-v2:` ciphertexts. There is no separate `credentials.vault` or
persistent intermediate AES master key in this format.

Each value uses ephemeral P-256 ECDH with the hardware protector, HKDF-SHA256 and
AES-256-GCM, with independent salt/nonce and authenticated record name/protector.
The private hardware scalar is not exported. The index digest is itself encrypted
and authenticated, covering the version, scope, opaque key, records, migration
aliases and predecessor digest. Corruption fails closed and never triggers a new
identity or plaintext fallback. Nonsecret GUI settings remain independently
editable and are not included in that index. Valid old ciphertexts/documents can
be replayed: this is integrity protection, not an anti-rollback counter.

The protector uses `WhenUnlockedThisDeviceOnly`, private-key usage, no biometric
or user-presence requirement, and a context that disallows authentication UI.
Copying Settings.json to another Mac does not transfer the hardware protector.
It does not protect against code with access to the same user's files on the
original unlocked Mac: the opaque blob is not an application access-control ACL.
No guarantee is made for FileVault preboot, a future machine daemon, or retaining
access after an OS/keybag reset. Credentials already acquired for a session may
remain in memory.

The shared Pascal writer and native backend serialize read/modify/rename using
the same `.settings.lock`. They preserve unknown JSON sections, use private
0700/0600 directory/file permissions, reject symlinks, special files, extra hard
links, foreign ownership and extended ACLs, and commit via fsync/atomic rename.
No credential material is logged. Fixture-only code is excluded from the shipped
library and its test library is not packaged in the app.

On the first credential access, a previous hardware-protected v1 archive is
verified and migrated as one transaction. The signing bytes are preserved,
NetBird configuration is split internally without changing the Pascal interface,
and all saved proxy profiles are converted using their old AES key transiently.
The new store is reread before deleting the predecessor. A digest allows safe
completion after interruption between commit and deletion. Authenticated hashes
of old proxy ciphertexts map to their new ciphertexts so the configuration already
loaded at startup remains usable; the old AES key is not persisted.

Older plaintext signing seeds and legacy Keychain records are also supported.
The seed file is removed only after a verified encrypted write. Legacy Keychain
migration remains on demand and can require one last authorization; background
proxy requests cannot initiate that authorization. Keychain originals remain for
recovery and are not read after migration. Empty encrypted records are tombstones
that prevent reimport after deletion. Removing a predecessor file does not erase
APFS snapshots or backups.

Build: `scripts/build-macos-user-vault.sh`. Tests:
`scripts/test-macos-user-vault.sh` covers real hardware crypto with synthetic
fixtures, v1/Keychain/file migration, corruption and concurrent Pascal/native
writes. `scripts/test-macos-lazy-secrets.sh` covers shared Settings, proxy and GUI
regressions. Physical second-Mac and locked-session tests remain separate.

## Video decoder

`letsassist_video.c` is a C ABI boundary around the pinned FFmpeg build. Pascal
never depends on FFmpeg structure layouts. Codec 0 is H.264, codec 1 is HEVC.
The ABI version is 1. `open` and `send`/`drain` return 0 on success, 1 for
send-side backpressure, and -1 for errors. `receive` returns 1 for a frame, 0
for EAGAIN/EOF, and -1 for errors. Error text belongs to the decoder. Received
BGRA memory also belongs to the decoder and expires on the next receive/close;
Pascal copies it before delivering a frame. The decoder has one owning thread.

The backend prefers VideoToolbox when FFmpeg offers it. If hardware initialization
or format selection is unavailable, FFmpeg software decoding is used. It does
not promise recovery from every runtime hardware error; those errors end the
video session visibly. Hardware surfaces are read back and converted with
libswscale into BGRA. Presentation uses LCL TImage on Cocoa; this is not a
zero-copy Metal renderer and HDR color management has not been implemented.

Dimensions are limited to 8192 per side and 33,554,432 pixels. Packets are limited
to 32 MiB. The session protocol and the async decoder apply their own tighter
bounds where applicable. Configuration changes drain delayed frames before
resetting the native decoder. The decoder uses one thread and low-delay mode
to deliver the final frame even when the remote desktop becomes idle. The C
bridge also preserves the caller's floating-point environment across FFmpeg
and VideoToolbox calls.

Build with `scripts/build-macos-video.sh` after preparing FFmpeg at revision
`7ba069f4f11d126f52a740156dbab6476a8a865a` under
`artifacts/macos-arm64/ffmpeg-source`. The existing configured build must include
H.264/HEVC decoders, VideoToolbox hwaccels and libswscale. The script packages
libavcodec.62, libavutil.60 and libswscale.9, replaces sibling dependency paths
with `@loader_path`, and applies local ad hoc signatures. Nothing is installed
in `/usr/local/lib`.

Run `scripts/test-macos-video.sh`. It generates synthetic moving color patterns
using the built FFmpeg VideoToolbox encoders, validates software and hardware
BGRA output against FFmpeg CLI reference pixels, and sends real encoded packets
through authenticated QUIC sessions into the Pascal async decoder. Both codecs,
configuration changes from 640x360 to 320x180, orientation/colors, frame counts,
FIN and teardown are checked. These are local tests, not Windows interoperability
or real screen-capture tests. Runtime libraries must not be rebuilt while tests
have them loaded.

## HTTP/WebSocket bridge (development, ABI 1)

`letsassist_http.m` uses Foundation NSURLSession with a serial delegate queue and
ARC. `MacHttpTransport.pas` implements the existing `IHttpClient`,
`IRendezvousTransport` and `IRendezvousSocket` contracts. Calls block on the
calling worker; `Cancel` may run on another thread. No GUI/run-loop callbacks
are required. Socket objects retain their owning transport, and cancellation
covers active HTTP calls, handshakes and pending WebSocket reads.

Build/test: `scripts/test-macos-http.sh`; append `--public` for read-only Nostr
and ntfy probes. Output: `artifacts/macos-arm64/http-runtime/libletsassist_http.dylib`.
No additional downloaded libraries are needed for this helper. It is now
packaged in the preview and used by NetBird token verification and the
MacInternetSession/MacPublicDial Internet connection path.

TLS uses default platform trust and hostname verification. Only HTTPS/WSS are
accepted outside literal loopback addresses. Redirects are returned without
following them, so authorization headers and admission payloads cannot be
forwarded to another destination. Cookies, shared credential storage and caches
are disabled. HTTP bodies are capped incrementally; WebSocket message limits
include continuation frames; binary messages are rejected. Receive timeouts
preserve the pending native read. Close allows one second for its handshake;
Abort wakes readers immediately. Error strings do not include URLs, headers or
payloads. The library remains mapped until process exit because Foundation can
deliver invalidation/completion callbacks after the last Pascal object closes.
Never rebuild a library while a process using it is alive.

The current API exposes system proxy selection (Foundation defaults) or explicit
direct mode. Direct TLS/HTTP/WebSocket paths are tested. Custom HTTP CONNECT,
TLS-to-proxy, SOCKS5, proxy credentials, PAC and WPAD have NOT been validated or
wired to LetsAssist proxy settings. Do not treat this as complete proxy support.
Apple documents the default system proxy behavior at
https://developer.apple.com/documentation/foundation/urlsessionconfiguration/connectionproxydictionary
and the receive limit at
https://developer.apple.com/documentation/foundation/urlsessionwebsockettask/maximummessagesize.
