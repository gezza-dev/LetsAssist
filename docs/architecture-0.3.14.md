# LetsAssist 0.3.14 architecture

Version `0.3.14` retains authenticated capability negotiation and the collaboration path from
[0.3.13](architecture-0.3.13.md). It removes lowercase `l` from the temporary-password alphabet to
avoid its visual ambiguity with uppercase `I` in common interface fonts.

Passwords remain eight characters and are generated from 35 symbols: lowercase `a-k`, lowercase
`m-z`, and digits `0-9`. Generation still uses operating-system cryptographic random bytes with
unbiased rejection sampling. Byte values 245 through 255 are discarded, leaving 245 accepted values,
which is exactly seven complete mappings of the 35-symbol alphabet.

Validation uses the same alphabet and rejects lowercase `l`; no password or rejected value is logged.
The resulting search space remains approximately 41 bits. OPAQUE, TLS channel binding, capabilities,
consent, and session permissions are otherwise unchanged.
