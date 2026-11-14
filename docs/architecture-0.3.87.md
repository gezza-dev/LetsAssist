# LetsAssist 0.3.87 architecture

Version `0.3.87` fixes an assistant-side freeze in which the remote desktop
stopped updating for the rest of the session and only restarting the
application recovered it.

## What happened

The presenter worker counters tell the story exactly:

```
queued/presented/replaced   522/519/3
queued/presented/replaced   625/588/36     last time it advanced
queued/presented/replaced   697/588/108
...
queued/presented/replaced  1328/588/739
```

`presented` stopped at 588 and never moved again while `queued` reached 1328.
Every later frame became a replacement in the presenter's mailbox. Decoding,
the GUI mirror and remote input all kept working, which is why a window
dragged inside the assistant view really did move on the assisted machine
while the picture stayed frozen: only presentation had died, and its absence
reads as if control were disabled.

## Why

The worker waited on the DXGI frame-latency waitable object with no timeout:

```pascal
WaitForMultipleObjects(2, @Handles[0], False, INFINITE);
```

Microsoft documents that object as signalling "when the DXGI adapter has
finished presenting a new frame". If presentation stops, it is never signalled
again and an unbounded wait parks the worker permanently. There was no
exception, no log line and no CPU use — the thread was simply blocked, and the
only evidence was a counter that had stopped moving.

A second detail kept it invisible. `IDXGISwapChain::Present` was validated with
`if AResult < 0`, but `DXGI_STATUS_OCCLUDED` is a *success* code. A swap chain
whose window is no longer composed therefore reported success while presenting
nothing.

The session that exposed this was the first with the assistant running inside
a Remote Desktop session, where a window is not composed the way it is on the
console. The defect predates the surrounding work; the configuration made it
reachable.

## The fix

The latency wait is bounded, and a timeout presents anyway. Losing the latency
gate costs a little smoothness; losing the worker costs the session. A stalled
swap chain now degrades to a slower picture that recovers on its own when the
window becomes visible again, instead of a freeze that outlives the session.

Occlusion is detected rather than swallowed: the presenter counts occluded
presents and exposes them, and the worker counts latency waits that timed out.
Both appear in the assistant telemetry.

The stall is also reported directly. A presenter that accepts frames and shows
none is silent by nature, so when frames are queued between two samples and
none is presented, the log says so rather than leaving it to be inferred from
a counter that stopped moving.

## Wire format

Unchanged. This release touches only assistant-side presentation.
