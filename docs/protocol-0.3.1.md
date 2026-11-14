# LetsAssist application protocol 0.3.1

Version `0.3.1` retains the `LAS1` control framing, message numbers, role rules, separate `LAV1` video
stream, and OPAQUE transcript layout defined in [protocol 0.3.0](protocol-0.3.0.md). The negotiated
patch byte is now `1`, and the QUIC ALPN is `letsassist-0.3.1`; peers require an exact version match.

The temporary authentication value is normalized as exactly nine decimal digits and displayed as
three groups, for example `123 456 789`. Spaces and hyphens are accepted as input separators. It is
generated uniformly from the range 000,000,000 through 999,999,999 using rejection sampling over
operating-system random bytes. It is never transmitted as a control message or written to logs.

The receiver still sends `CONSENT_GRANTED` before either side enters the assistance phase. In the
development GUI this decision may be issued automatically by the visible test-mode option after
OPAQUE succeeds; this is local UI policy, not a new wire message and not unattended access.

`VIDEO_RECEIVE_READY` remains mandatory. The receiver records this readiness independently of GUI
event ordering and refuses to open the video stream until it has been received.

Nine decimal digits provide only about 30 bits of entropy. This temporary test choice requires
replacement with a stronger identifier, attempt throttling, and explicit consent before public or
Internet-facing use.
