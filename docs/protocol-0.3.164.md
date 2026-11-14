# LetsAssist application protocol 0.3.164

Peers require major `0` and a minor at or above `3`; ALPN
`letsassist-0.3.164`.

The control plane is unchanged from [0.3.151](protocol-0.3.151.md): the
identity claim, the attachment to the rendezvous, the OPAQUE admission, the
sealed network credential and the two address envelopes are all exactly as
that document describes them. Nothing was added to the rendezvous and nothing
removed.

The session protocol over QUIC, which had been unchanged since 0.3.122, gained
one message.

## LOG_LINES

    25  LOG_LINES

Diagnostic log lines from the assisted machine to the technician, so that one
file can tell the whole story of a session instead of two that have to be put
side by side by hand.

The payload is UTF-8 text, validated on both sides exactly as `CLIPBOARD_TEXT`
is - well-formed UTF-8, no overlong encodings, no surrogates - and bounded at
`LETSASSIST_MAX_LOG_BATCH_SIZE`, eight kilobytes. A batch that exceeds it is
refused rather than truncated, and the sender never builds one: it takes whole
lines up to the limit and cuts an over-long single line itself, marking it.

### Why a stream and not a datagram

A datagram was what was asked for, and it is the wrong carrier. QUIC datagrams
are unreliable and unordered by design: a lost line vanishes without trace,
which is the opposite of what a diagnostic is for. `LOG_LINES` sits on the
authenticated control stream beside `CLIPBOARD_TEXT` - reliable, ordered,
encrypted and already gated by consent - and its bound is what stops a batch
sitting in front of a video frame on a slow uplink.

### The batch header

The first line of a batch is not a log line:

    #at yyyy-mm-dd hh:nn:ss.zzz

It is the moment the sender let the batch go, and it is the only way the two
clocks can be compared. The receiver takes the difference from the moment the
batch arrived; that difference is the offset plus one trip's latency, and the
smallest seen across a session is the one kept, being the one least inflated
by a batch that waited.

A peer older than 0.3.156 sends no such line. That is not an error: the
receiver notices, and the merged file then says it could not measure the
offset rather than claiming an order it does not know.

### Direction and gating

Sending is allowed in `Ready` and also in `Disconnecting`. The last thing an
assisted machine has to say is written in the moments around a session
closing, and the stream is usually still good for one more batch; if it is
not, the attempt costs nothing, because every one of those lines is already in
the sender's own file.

Receiving is refused outside a ready session. The direction - assisted machine
to technician, never the reverse - is enforced by the collector, which drops a
batch that arrives in a session where this machine is not the technician. An
assisted machine has no business keeping the technician's log.

Nothing here is secret. The lines are the same ones written to the local file,
which is bounded by a fixed vocabulary and carries no password, no address, no
clipboard content and no pixels; `DEBUG` is excluded from what is shared by
default, because that is where the per-frame chatter lives.

A failure to send is never reported through the log. A message about a failure
to send the log would itself be logged, queued, and sent - or fail to be, and
be logged again.

## The version fields

Since 0.3.145 the version announced in `PROTOCOL_VERSION` and the version in
the ALPN are checked against each other by a test. They are written twice
because the compiler can make neither form from the other, and they had
drifted once: 0.3.144 agreed an ALPN of `letsassist-0.3.144` and told its peer
it was 0.3.143. The ALPN is what has to match and it did, so nothing failed -
but the field a person reads when diagnosing a mismatched pair was wrong.

## Compatibility

The ALPN carries the exact version, so two peers on different builds do not
meet at all. That is deliberate while the protocol is still moving, and it is
why every build meant for a physical test gets its own number.

Within that, `LOG_LINES` is additive: a peer that never sends it produces a
session in which the technician writes no merged file and says so, which is an
ordinary outcome rather than a failure.
