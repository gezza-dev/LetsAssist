# LetsAssist application protocol 0.3.106

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.106`.

No wire-format change. What changes is **when** the assistant sends
`OPAQUE_CREDENTIAL_REQUEST`: previously immediately after the authentication
transcript was built, now only once a temporary password has been supplied.
Everything the transcript binds — both names, both nonces, both capability
sets, both versions and the TLS channel binding — is settled before the pause,
so nothing about the authentication itself is affected.

A receiver sees no difference beyond timing: it is already required to tolerate
an assistant that never completes authentication, and the throttle that counts
incomplete attempts is unchanged.
