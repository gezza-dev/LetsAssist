# LetsAssist 0.3.52 architecture

Version `0.3.52` retains the complete collaboration and low-latency H.264 behavior from
[0.3.51](architecture-0.3.51.md) and adds a Windows 10 22H2 x64 transport path.

The Windows platform layer reads the real OS build through `RtlGetVersion`. Windows 10 build 19045
selects the pinned MsQuic 2.5.8 OpenSSL DLL; Windows 11 selects the pinned Schannel DLL. Builds older
than 19045 fail before the transport is created. The application protocol and all common units remain
independent of this selection, and both DLLs ship beside the same `LetsAssist.exe`.

Schannel continues to load a non-exportable private key through a Windows certificate context.
MsQuic/OpenSSL cannot consume that context, so Windows 10 owns a separate persistent CNG RSA key whose
export policy permits the process to create a password-protected PKCS#12 blob. The blob and its
cryptographically random 256-bit password exist only in memory while `ConfigurationLoadCredential`
runs and are cleared immediately afterward. No certificate file, private key, or password is written
to the application directory or repository.

Both client backends request MsQuic portable peer certificates. MsQuic supplies the leaf certificate
as DER bytes, allowing the shared Windows transport adapter to calculate the same SHA-256 fingerprint
for Schannel and OpenSSL. The fingerprint remains bound to the OPAQUE transcript, so the Windows 10
path preserves the existing password-authenticated TLS certificate substitution protection.

Automated tests validate build-to-backend selection, both MsQuic ABI variants, Schannel certificate
context loading, OpenSSL in-memory PKCS#12 loading, portable-certificate hashing, and both cross-backend
directions. OPAQUE channel binding, control traffic, clipboard, video streaming, and disconnect are
exercised over loopback.
