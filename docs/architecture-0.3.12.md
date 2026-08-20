# LetsAssist 0.3.12 architecture

Version `0.3.12` retains the automatic certificate management and complete collaboration path from
[0.3.11](architecture-0.3.11.md). It removes manual certificate-fingerprint entry from the ordinary
LAN workflow.

The MsQuic client obtains the SHA-256 fingerprint of the certificate presented by the receiver during
the deferred Schannel validation callback. The receiver obtains the same fingerprint from its local
managed certificate. The transport exposes it to the session as an opaque 32-byte authentication
channel binding through the platform-neutral interface.

Before OPAQUE login, the session layer includes the 32-byte binding in the canonical
OPAQUE transcript together with the protocol version, roles, peer names, and fresh nonces. A relay that
substitutes another TLS certificate gives the assistant and receiver different transcripts, so OPAQUE
authentication fails before consent, video, input, or clipboard access can be enabled. The existing
manual fingerprint-pin path has been removed from both the GUI and the session API. Automated tests
instead verify that different channel-binding values cause authentication rejection.

This removes a long hexadecimal value from the user workflow without treating the LAN as trusted. It
does not yet bind the provisional nine-digit ID to a globally claimed identity, provide online attempt
throttling, or replace the future rendezvous security design. Those remain mandatory before Internet
exposure.
