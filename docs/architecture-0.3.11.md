# LetsAssist 0.3.11 architecture

Version `0.3.11` retains the verified identity, password, video, remote-input, clipboard, and emergency
stop behavior from [0.3.10](architecture-0.3.10.md). It removes manual certificate provisioning from
the ordinary application flow.

On first start, the Windows-specific certificate unit creates a 2048-bit RSA key with the Microsoft
Software Key Storage Provider and a five-year SHA-256 self-signed certificate. The private key is
persistent and non-exportable by default. The certificate is added to the current user's `MY` store,
so neither elevation nor a certificate file beside the executable is required. Later starts find and
reuse the valid certificate associated with the persistent nine-digit device ID.

The GUI keeps the store lookup thumbprint internal and displays the certificate's 64-hex SHA-256
fingerprint as the only value to share. The listener passes the certificate context to MsQuic;
Schannel accesses the associated private key without exposing it to common protocol or session units.
The assistant continues to pin the displayed SHA-256 fingerprint before accepting the TLS peer.

Certificate creation and Windows store access remain isolated in `src/platform/windows`. The common
protocol, session, video, input, and transport interfaces contain no Windows certificate dependency.
Certificate renewal, protected identity backup, and rendezvous-mediated identity binding remain future
work. Until that binding exists, the fingerprint must still be exchanged through a trusted out-of-band
channel.
