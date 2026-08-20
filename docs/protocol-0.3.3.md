# LetsAssist application protocol 0.3.3

Version `0.3.3` adds four control-permission messages:

- `CONTROL_REQUEST`: assistant to receiver, empty payload;
- `CONTROL_GRANTED`: receiver to assistant, empty payload;
- `CONTROL_DENIED`: receiver to assistant, optional UTF-8 reason up to 256 bytes;
- `CONTROL_REVOKED`: either endpoint, optional UTF-8 reason up to 256 bytes.

These messages are valid only in an authenticated, consented `Ready` session. A grant must correspond
to a pending request. Duplicate, unsolicited, or role-invalid messages fail the session protocol.
Permission state is cleared when the connection closes.

The negotiated patch byte is `3`, and the QUIC ALPN is `letsassist-0.3.3`; peers require an exact
version match. Video and authentication behavior otherwise remain as documented in
[protocol 0.3.2](protocol-0.3.2.md).
