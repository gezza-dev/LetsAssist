# LetsAssist application protocol 0.3.10

Version `0.3.10` retains every application message and wire layout from
[protocol 0.3.9](protocol-0.3.9.md). It changes the local credential semantics without sending a new
message: the OPAQUE password is now an eight-character lowercase alphanumeric temporary password.

The persistent nine-digit device ID is local metadata in this baseline. It is neither transmitted nor
used as an OPAQUE password, certificate identity, transport address, or authorization decision.

The negotiated patch byte is `10`, and the QUIC ALPN is `letsassist-0.3.10`; peers require an exact
version match so both endpoints agree on credential validation.
