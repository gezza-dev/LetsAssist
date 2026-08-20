# LetsAssist 0.3.13 architecture

Version `0.3.13` retains the password-authenticated TLS channel binding and collaboration path from
[0.3.12](architecture-0.3.12.md). It adds transport-independent, directional capability negotiation.

Before OPAQUE authentication starts, each endpoint sends a 64-bit capability set. A receiver advertises
screen capture and remote-input receive only when their corresponding runtime interfaces are available.
An assistant advertises screen view only when its video transport is available and advertises the
protocol-level remote-input send path. Both roles currently support explicit UTF-8 clipboard text.

The session layer waits for `HELLO`, `PROTOCOL_VERSION`, `SESSION_CAPABILITIES`, and `AUTH_NONCE` before
starting OPAQUE. Both locally sent and remotely observed capability sets are included in the canonical
OPAQUE transcript in receiver/assistant order. Removing, adding, or changing a capability in transit
therefore produces different transcripts and rejects authentication before consent.

Video, remote control, and clipboard operations verify the applicable local and peer capabilities.
Unknown capability bits are retained and reported diagnostically but do not enable a feature. This
permits future protocol versions to add audio, file transfer, multiple monitors, or platform-specific
backends without coupling the common session layer to MsQuic or Windows.
