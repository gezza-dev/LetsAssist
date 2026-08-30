# LetsAssist application protocol 0.3.112

Peers require major `0` and a minor at or above `3`; ALPN `letsassist-0.3.112`.

The version on the wire is now taken from the same constant as the build, so
`PROTOCOL_VERSION` reports the version actually running. It reported `0.3.109`
from 0.3.109 through 0.3.111.

The local authentication nonce and the capability set are built immediately
before they are sent rather than when the session was asked to connect. The
bytes on the wire are unchanged; what changed is that they are no longer
sometimes empty.
