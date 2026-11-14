# LetsAssist 0.3.96 architecture

Version `0.3.96` gives the presentation pacing a memory of where the display
failed, so it stops rediscovering the same wall.

## What 0.3.95 did

It fixed the real defect: pacing could finally be released again, and the log
shows it breathing rather than latching.

```
pacing  40 → 135 → 155 → 200 → 170 → 200 → 160 → 110 → 145 → 130 → 80 → 25 → 0
```

At the zero it reached full rate — 19.0 frames a second — without needing a
window recreation, which is exactly what 0.3.94 could not do.

But it released too generously for the link. Each walk back to zero ended in
re-congestion: timeouts jumped from 23 to 30 in a single sample and the pacing
had to climb again from nothing. Reaching a useful level costs six timeouts at
25 ms a step, and during those six the blit blocks and the decoder pays:

| | overflow drops | key frames | rate |
|---|---|---|---|
| 0.3.92 | 52 | 15 | erratic |
| 0.3.93 | 279 | 80 | erratic |
| 0.3.94 | 0 | 0 | steady 4.8 |
| 0.3.95 | 39 | 10 | 5 to 19 |

0.3.94's zeros were not a result worth having: its pacing was stuck at the
ceiling and never released, so the presenter simply never competed. 0.3.95
shows more frames on average and was reported as good in use, but the swing
between five and nineteen frames a second is visible in the data and costs ten
key frames of bandwidth per two-minute session.

## The correction

The interval at which a timeout occurs is now remembered as the level the
display failed at. Above it, recovery is only shedding overshoot and stays at
one clean second per step; at or below it, each step is unproven territory and
costs five.

That is the difference between the two halves of a recovery. Coming down from
200 ms after backing off from 175 is free — nothing was learned about 190. Going
below 175 means re-entering the region that just failed, and the evidence
required should be correspondingly higher.

Thirty seconds of calm now sheds 60 ms rather than all 200, so the pacing
settles near the level that was working instead of abandoning it and paying
the re-entry cost again. It still releases completely: ten minutes without a
timeout returns it to zero, so a single bad patch cannot hold the picture down
for a session.

## Verification

The test drives the shared routine over a virtual clock: sustained timeouts to
the ceiling, thirty seconds of calm, then ten minutes more. It requires the
pacing to hold above 120 ms through the first and to reach zero through the
second. Removing the memory fails it with the 0.3.95 shape:

```
Thirty seconds of calm dropped pacing from 200 to 0 ms,
back through the level the display had just failed at
```

The console guarantee is untouched and still asserted: none of this engages
unless a frame-latency wait actually expires, which on a physical console
never happened once in a whole session.

## Wire format

Unchanged.
