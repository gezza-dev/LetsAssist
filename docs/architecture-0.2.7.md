# LetsAssist 0.2.7 architecture

## Scope

Version `0.2.7` adds a dedicated reliable QUIC stream for encoded-video bytes. The control wire
protocol and ALPN remain `0.2.1`; control messages and video data use separate streams in the same
encrypted QUIC connection. The production GUI does not start capture or transmit video yet.

## Transport and session boundaries

`ILetsAssistVideoTransport` and `ILetsAssistVideoTransportObserver` are transport-neutral Object
Pascal interfaces. `TSessionController` is the security gate: only a receiver in `Ready` state may
open and send on the video stream, and only a ready assistant may install its video receiver. The
`Ready` state is reached only after OPAQUE authentication and explicit local receiver consent.

The MsQuic implementation permits two peer-initiated bidirectional streams: the original control
stream and one video stream. Unexpected additional streams are aborted. Video send buffers remain
owned until MsQuic reports completion, and pending work is bounded to eight sends and 16 MiB. The
session exposes pending byte count so the later capture/encoding pipeline can apply backpressure.
Graceful finish sends end-of-stream semantics without closing the control stream.

Receive callbacks accept fragmented and coalesced buffers, validate their aggregate layout, and
handle zero-buffer events without unsigned-loop underflow. Session reset, disconnect, and destruction
disable the video observer and abort any remaining video stream.

## Verification and next increment

Unit tests prove that video send and receive cannot be enabled before consent and that the correct
roles can use them after both sessions are ready. The real MsQuic loopback test then transfers a
deterministic 256 KiB video payload, waits for send ownership to drain, completes the video stream,
and verifies PING/PONG still works on the independent control stream. Certificate mismatch, wrong
support code, consent denial, and disconnect scenarios remain covered.

The next increment should connect the existing video framing to this stream and implement an isolated
receiver-side H.264 decoder boundary. Rendering is still required before the next manual two-peer
screen-video gate.
