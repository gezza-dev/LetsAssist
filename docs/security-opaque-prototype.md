# OPAQUE security prototype

## Status and scope

This is an isolated post-`0.1` security prototype. It proves a small C ABI around OPAQUE and is not
yet called by the Pascal application, the session state machine, or the QUIC transport. Version `0.1`
therefore retains its certificate-pinning workflow and must not be described as password
authenticated.

The prototype uses `opaque-ke` `4.0.1`, pinned by `native/crypto/Cargo.lock` and
`dependencies/opaque-ke.lock.json`, with:

- the RFC 9807 Ristretto255 OPRF;
- TripleDH over Ristretto255 and SHA-512;
- Argon2 as the key-stretching function;
- operating-system randomness;
- `zeroize` for temporary password copies and returned buffer destruction.

No password, private key, or generated credential is stored in the repository.

## Boundary

`native/crypto/include/letsassist_crypto.h` is the complete ABI exposed to Pascal in a later
increment. The header deliberately hides Rust and `opaque-ke` types behind opaque handles. ABI
version `1` supports an ephemeral receiver credential, client/server login, 64-byte session-key
export, explicit buffer destruction, and single-use login states.

The server identity is included in OPAQUE identifiers. A caller-supplied session context is included
in the authenticated key exchange on both peers. Future protocol integration must construct that
context from a canonical transcript that includes the LetsAssist protocol version, role assignment,
and fresh connection data. It must not reuse a constant test context.

The current `la_opaque_server_create` performs registration locally from a temporary receiver
password. This is suitable for a supervised one-time support code prototype, not for persistent
accounts or unattended access.

## Build and test

Required in addition to the `0.1` toolchain:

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

## Required gates before protocol integration

- Define the exact protocol messages and canonical transcript used as session context.
- Define password/support-code generation, entropy, display, expiry, retry, and rate-limit rules.
- Add Pascal declarations with ABI size tests for both Windows x64 and Windows ARM64.
- Decide whether authentication success yields only an authorization key or also binds an explicit
  consent decision; OPAQUE alone does not provide user consent.
- Perform an independent security review of the LetsAssist wrapper and integration. Passing upstream
  vectors does not audit this wrapper.
- Keep certificate validation and TLS channel binding decisions explicit; do not silently replace
  the current trust model.

Persistent credentials, device identity, unattended access, rendezvous, relay, screen, audio, input,
clipboard, and file transfer remain out of scope.
