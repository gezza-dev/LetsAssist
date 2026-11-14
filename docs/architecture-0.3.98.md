# LetsAssist 0.3.98 architecture

Version `0.3.98` removes the presentation pacing built across 0.3.93 to 0.3.97
and restores the frame-latency object to the job it was always doing.

## Why the pacing had to go

The 0.3.97 measurements refute its premise outright.

**Timeouts kept arriving no matter how slowly we presented.** With 200 ms
between presents the counter still moved — 26 to 29 in a single sample. If
slowing down does not stop them, they were never a measure of our own
overpressure. They are the Remote Desktop session's own retirement cadence.

**They were rare to begin with.** 35 expiries in 167 seconds, one every five,
so the object signalled promptly for all but a handful of frames. Yet the
pacing held the session to 1414 presents out of 3073 frames: three minutes of
throttling in response to thirty-five isolated events.

**It bought nothing.** The decoder counters were *worse* with pacing than
without it — 79 overflow drops and 24 key-frame requests against 0.3.92's 52
and 15.

Five versions of tuning could not fix a control loop reacting to the wrong
signal, and the project owner's judgement was the correct one: the window can
move faster than this without blocks or blockiness.

## The actual mistake, and it was in 0.3.87

Waiting on the frame-latency object *is* the right pacing. It means blitting
only into a back buffer that is free, so the blit never blocks and never holds
the D3D11 context that the DXVA decoder shares with it — which is exactly what
keeps a slow display from starving decoding.

0.3.86 waited on it with no bound and froze forever when it fell silent.
0.3.87 bounded the wait, which was right, but set the bound at 250 ms and later
100 — short enough that *presenting anyway* stopped being the exception and
became the normal path. Every one of those presents blocked the blit. The
pacing layers were then built to undo damage that a shorter constant had
caused.

## The correction

The bound is now one second, and there is no pacing. The object signals, we
present; it stays silent for a whole second, we present once anyway so a
surface that has quietly gone away can still recover. That single blit may
block, which is the price of proving liveness and is rare by construction.

Roughly two hundred lines go with it: `NextPresentInterval`,
`UpdatePresentPacing`, six constants, the worker's pacing state, the
`present pacing` telemetry, and their tests.

## What can and cannot be verified here

`D3D11VideoPresenterTests` asserts the console guarantee: a real swap chain
must never reach the liveness bound at all, so `FrameLatencyWaitTimeouts` has
to be zero after a live worker run.

It cannot verify the improvement. Setting the bound back to 100 ms passes every
test on this machine, because a healthy display signals long before either
value matters. The difference exists only against a Remote Desktop surface that
retires slowly, which no automated test here can produce. That measurement is
step 54's, and if the decoder counters return to 0.3.92 levels then waiting on
the object is not enough on its own, and the next move is a separate D3D11
device for the presenter so a slow display cannot stall decoding at all.

## Wire format

Unchanged.
