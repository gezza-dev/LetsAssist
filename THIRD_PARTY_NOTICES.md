# Third-party notices

LetsAssist has no final project license yet. The following notices apply only to third-party
dependencies used by the application and isolated crypto prototype.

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
