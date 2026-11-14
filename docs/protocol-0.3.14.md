# LetsAssist application protocol 0.3.14

Version `0.3.14` retains every message and wire layout from
[protocol 0.3.13](protocol-0.3.13.md). It changes the temporary-password alphabet from 36 to 35 symbols:

```text
abcdefghijkmnopqrstuvwxyz0123456789
```

Lowercase `l` is not valid. Passwords remain exactly eight characters and continue to authenticate the
OPAQUE exchange without being transmitted directly. The persistent nine-digit device ID remains
separate from the authentication secret.

The negotiated patch byte is `14`, and the QUIC ALPN is `letsassist-0.3.14`; peers require an exact
version match so both endpoints enforce the same credential alphabet and authenticated transcript.
