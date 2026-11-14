# LetsAssist 0.3.97 architecture

Version `0.3.97` makes the presentation pacing recover quickly and re-enter in
a single step. 0.3.96 was too conservative in both directions at once.

## What 0.3.96 got wrong

The project owner described it exactly: dragging starts very slow and only
reaches a usable speed after several seconds of continuous movement. The log
puts numbers on it.

```
13:55:53  timeouts=13  pacing=190  displayed=5.1
13:56:33  timeouts=13  pacing=110  displayed=8.5
```

Forty seconds without a single new timeout to shed 80 ms. The display was
coping the whole time, and two and a half minutes of a four-minute session went
into crawling back from one burst of five timeouts at the very start of the
first drag.

The recovery step was the wrong shape. A fixed 10 ms is interminable from
200 ms and a reckless stride at 40, and pinning it behind a five-second quiet
period made the slow end slower still.

The second half is subtler and shows in the decoder counters, which got worse
rather than better — 79 overflow drops and 24 key-frame requests against
0.3.95's 39 and 10. Every overflow burst in the session falls inside the twelve
seconds during which the pacing was grinding along the display's boundary at
95, 90, 80 and 70 ms. Backing off 25 ms at a time cannot escape that boundary:
it crosses, recrosses, and the decoder pays for each crossing.

## The correction

**Recovery is proportional.** A quiet period gives back a fifth of the current
interval rather than a fixed step, with a 10 ms floor. A large overshoot is
shed quickly and the approach to the wall slows down on its own, which is the
right shape at both ends. The cautious period below the failure point drops
from five seconds to three.

**Re-entry costs one timeout.** The interval the display failed at is
remembered — the worst such level, not the latest, because a timeout at 80 ms
after the pacing has decayed says nothing about the 190 ms a heavy drag needed.
A timeout now returns straight to that level instead of climbing 25 ms at a
time, so crossing the wall costs one crossing rather than a series.

The two halves are a bargain: quick recovery is only affordable because
re-entry is cheap, and cheap re-entry is only useful because recovery is quick.
Either alone makes things worse, which is how 0.3.95 and 0.3.96 each went
wrong in their own direction.

## Verification

The test drives the shared routine over a virtual clock and both halves are
mutation-checked. Restoring the fixed recovery step fails with

```
Fifteen seconds of calm only brought pacing from 200 to 150 ms,
which is the crawl that made 0.3.96 feel stuck
```

and removing the re-entry memory fails with

```
One timeout after release restored only 25 ms,
not the 200 ms the display had already been shown to need
```

The console guarantee is untouched and still asserted on both fronts: none of
this engages unless a frame-latency wait actually expires, which on a physical
console has never happened once across a full session.

## Wire format

Unchanged.
