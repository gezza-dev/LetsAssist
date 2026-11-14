# LetsAssist 0.3.49 architecture

Version `0.3.49` retains the verified application behavior from
[0.3.48](architecture-0.3.48.md) and adds an end-to-end decoder gate for every locally enumerated
hardware H.264 encoder.

The isolated hardware probe exposes each nonempty synthetic output to a test-only sink. The sink
configures the same Media Foundation decoder used by the assistant, submits the H.264 access unit,
drains it, and requires at least one validated 1280x720 BGRA frame. Thus activation, asynchronous
events, input acceptance, output stream-change handling, H.264 production, drain completion, and
decoder interoperability are now tested together for every detected encoder.

The production worker remains on the synchronous software encoder. The next gate is a reusable
event-driven multi-frame encoder adapter with bounded waits, reset semantics, and automatic software
fallback. Hardware must not become the session default until that adapter passes worker and real
peer tests.
