# LetsAssist 0.3.85 architecture

Version `0.3.85` keeps the 0.3.84 video pipeline and corrects the cadence at
which the sender consumes receiver pressure.

Since 0.3.82 the assistant reports every second, because the receiver feedback
is a control signal rather than telemetry. The sender, however, still read only
the last stored report inside its five-second telemetry block. Two consequences
followed, both invisible in a healthy session and both undermining the control
loop when it was needed:

- reports arriving between two telemetry samples were discarded, so a receiver
  that struggled for four seconds and recovered on the sample boundary was
  never seen;
- `SetExternalCongestionLevel` advanced once per five seconds, so the three
  consecutive severe samples behind the deeper 75 ms capture step spanned
  fifteen seconds instead of three.

Receiver pressure is now applied as each report arrives. Sender pressure stays
measured on the five-second sample, since it is a local measurement tied to
that window, and is carried forward so the faster path can combine the two.

No wire format change: the message and its cadence are unchanged, only the
moment at which the sender acts on it. Both peers still require the same
negotiated patch.
