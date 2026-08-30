# LetsAssist 0.3.95 architecture

Version `0.3.95` lets the presentation pacing release again once the display
recovers. 0.3.94 could apply it but never take it off.

## What 0.3.94 achieved

The corrected control law worked, and the Remote Desktop session shows it
finding the display's capacity and settling there:

```
13:17:50  timeouts=2  pacing=50
13:17:55  timeouts=6  pacing=150
13:18:00  timeouts=7  pacing=175
13:18:05  timeouts=9  pacing=200
13:18:10  timeouts=9  pacing=200      no further timeouts
...
13:18:45  timeouts=9  pacing=200
```

Timeouts stopped at nine. Once presentation slowed to five frames a second the
display kept up, which is exactly what the mechanism is for. Everything
downstream cleared with it:

| | 0.3.92 | 0.3.93 | 0.3.94 |
|---|---|---|---|
| decoder overflow drops | 52 | 279 | **0** |
| key-frame requests | 15 | 80 | **0** |
| video processor peak | 250 ms | 250 ms | **16 ms** |
| latency wait timeouts | 149 | 89 | **9** |

The blit no longer blocks at all, because nothing is being pushed into a queue
that has no room. The displayed rate held at 4.7 to 4.9 frames a second across
every sample — slow, and even, which is what was asked for.

## What it got wrong

The pacing went up and never came down. From 13:18:05 to 13:18:45 there was
not a single timeout, and the interval stayed pinned at 200 ms for all forty
seconds; only the window recreation at 13:18:47 cleared it.

The arithmetic was right and its caller was not. The quiet timer restarted on
every successful frame-latency wait rather than only when a step was actually
taken, and signals arrive far more often than one a second, so the quiet
second was never reached. A transient bad patch therefore held the picture at
five frames a second for the rest of the session.

## The correction

The timer now moves only when the interval actually changes. The bookkeeping
has also been pulled into `UpdatePresentPacing` alongside the arithmetic, so
the worker and the test drive the same routine: 0.3.94's test knew only
`NextPresentInterval`, which was correct, and could not see that its caller
was not.

The test now runs the shared routine over a virtual clock — a failing display
that times out every 300 ms, then a hundred seconds of recovery — and requires
the pacing both to hold and to release. Restoring 0.3.94's caller fails it
with the shape the session showed:

```
Pacing stayed at 200 ms through a hundred seconds without a single timeout
```

## Still open

The assistant's working set rose from 171 to 257 MB during the Remote Desktop
session and did not return, the same figure as every earlier RDP run and still
unexplained. It does not happen on the console.

## Wire format

Unchanged.
