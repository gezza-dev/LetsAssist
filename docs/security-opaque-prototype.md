# OPAQUE security prototype

## Status and scope

The OPAQUE wrapper is integrated into the private `0.3.32` LAN prototype through a small Pascal facade.
The receiver certificate fingerprint is part of the authenticated OPAQUE transcript, and successful
temporary-password authentication is required before the session reaches `Ready`.

The private `0.3.32` baseline uses an eight-character password from `a-k`, `m-z`, and `0-9` (about 41
bits of search space). The ambiguous lowercase `l` is neither generated nor accepted. The baseline
enables a visible automatic-consent option by default. OPAQUE prevents the password from being
transmitted directly. The receiver now limits consecutive authentication handshakes that end before
OPAQUE verification completes, using process-local progressive delays of 2, 5, 15, 30, and at most
60 seconds. A completed authentication resets the counter. Before any public or Internet-facing build,
add durable per-ID and per-source throttling, abuse monitoring, and require explicit local consent.
The separate nine-digit device ID is public local metadata and never enters OPAQUE.

The local user can rotate the password only while the session is idle. Generation is bounded to 16
attempts and returns a value different from the previous password. The previous application-owned
string is cleared before replacement. UI control storage and operating-system memory copies remain
outside that best-effort guarantee. Rotation does not reset the receiver authentication throttle.

Copying the password is an explicit local action. LetsAssist schedules clipboard clearing after 60
seconds and performs it only while the clipboard still equals the current password. Password rotation
and normal shutdown perform the same equality-guarded clearing immediately. Copy events, but never
clipboard values, are included in the fixed-vocabulary local security audit.

The prototype uses `opaque-ke` `4.0.1`, pinned by `native/crypto/Cargo.lock` and
`dependencies/opaque-ke.lock.json`, with:

- the RFC 9807 Ristretto255 OPRF;
- TripleDH over Ristretto255 and SHA-512;
- Argon2 as the key-stretching function;
- operating-system randomness;
- `zeroize` for temporary password copies and returned buffer destruction.

No password, private key, or generated credential is stored in the repository.

## Boundary

`native/crypto/include/letsassist_crypto.h` is the complete ABI exposed to Pascal. The header hides
Rust and `opaque-ke` types behind opaque handles. ABI version `2` supports operating-system random
bytes, an ephemeral receiver credential, client/server login, 64-byte session-key export, explicit
buffer destruction, and single-use login states.

The server identity is included in OPAQUE identifiers. A caller-supplied session context is included
in the authenticated key exchange on both peers. Protocol `0.3.32` constructs that context from a
canonical transcript containing the protocol version, receiver certificate SHA-256, role assignment,
peer names, fresh nonces, and both directional capability sets. Tests verify that both roles produce
identical bytes and that certificate, capability, or other transcript mismatches are rejected.

The current `la_opaque_server_create` performs registration locally from a temporary receiver
password. This is suitable for a supervised temporary-password prototype, not for persistent
accounts or unattended access.

## Build and test

Required in addition to the original `0.1` toolchain:

- Rust `1.85` or later with Cargo and the `x86_64-pc-windows-msvc` target;
- network access on the first dependency build and on the first RFC-vector source fetch.

The Rust DLL statically links the MSVC C runtime. Normal Windows system libraries, including
`bcrypt.dll`, remain runtime dependencies and are not copied into the repository.

Build only the DLL and C ABI test:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-crypto.ps1
```

Run formatting, linting, Rust tests, C ABI tests, and the pinned upstream RFC 9807 vectors:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-crypto.ps1
```

Runtime/test outputs are kept outside Git:

```text
artifacts\bin\letsassist_crypto.dll
artifacts\bin\LetsAssistCryptoCAbiTest.exe
```

The C ABI test covers successful authentication and equal session keys, wrong-password rejection
without sensitive output, authenticated session-context mismatch, and rejection of a reused
server-login state. Rust tests verify the zeroization and returned-buffer reset paths. The upstream
pinned source test runs the RFC 9807 vectors supplied by the library maintainers.

## Required gates before expanding authenticated capabilities

- Add Pascal declarations with ABI size tests for both Windows x64 and Windows ARM64.
- Decide whether authentication success yields only an authorization key or also binds an explicit
  consent decision; OPAQUE alone does not provide user consent.
- Perform an independent security review of the LetsAssist wrapper and integration. Passing upstream
  vectors does not audit this wrapper.
- Retain the explicit TLS-OPAQUE channel-binding tests and obtain an independent review before relying
  on this prototype for an Internet-facing service.

Persistent authentication credentials, globally claimed device identity, unattended access,
rendezvous, relay, audio, and file transfer remain out of scope. The current device ID is only a
locally persisted provisional identifier. Clipboard text is available only after successful
authentication and consent, and its content is excluded from diagnostics.
