# LetsAssist 0.3.94 architecture

Version `0.3.94` corrects the presentation pacing introduced in 0.3.93, whose
control law was wrong in a way its own first Remote Desktop session exposed.

## What 0.3.93 did

The mechanism engaged. It also let go almost immediately:

```
13:01:31  timeouts=13  pacing=30 (max 60)
13:01:36  timeouts=31  pacing=110 (max 135)
13:01:41  timeouts=37  pacing=0 (max 135)     six more timeouts, pacing zero
...
13:03:31  timeouts=89  pacing=0 (max 135)
```

The interval reached 135 ms once and then sat at zero through another
seventy-six timeouts. The decoder counters got worse rather than better: 279
overflow drops and 80 key-frame requests against 0.3.92's 52 and 15, with 1687
of 2187 frames displayed.

## Why

Recovery decayed on every successful frame-latency wait. That reads as
symmetric with a back-off on every timeout, and it is not: at 21 frames a
second, timeouts were roughly three per cent of iterations even while the
display was visibly failing. Each timeout added 25 ms and the thirty successes
that followed removed 300. The restraint could not survive its own arithmetic.

Making the steps more asymmetric would only move the ratio at which it fails.
The error is the unit: a count of signals says nothing about whether the
display has recovered, because signals arrive by the dozen between timeouts.
Elapsed time says it directly.

## The correction

Recovery now requires a quiet period. One second with no timeout at all buys
back one 10 ms step, and each further step costs its own quiet second, so a
full retreat from the 200 ms ceiling takes twenty seconds of a display that is
genuinely keeping up. Back-off is unchanged.

Slow recovery costs little in practice: the usual way out of the congested
state is leaving full screen, which recreates the window and resets the pacing
outright.

## Verification

The test now replays the ratio that broke it — one timeout, thirty successes
with no quiet second between them, twenty times over — and requires the
interval to hold at the ceiling. Restoring the 0.3.93 law fails it with the
same shape the session showed:

```
Pacing decayed to 0 ms under a realistic timeout-to-signal ratio
instead of holding at 200
```

The console guarantee is unchanged and still asserted on both fronts: the
arithmetic never slows a healthy display, and the live worker finishes a real
run with its maximum interval at zero. The console run of 0.3.93 had already
confirmed that in the field — `present pacing 0 ms (max 0)` in all twenty
samples — and nothing in this release touches that path.

`PRESENT_RECOVERY_QUIET_MS` is public so the test exercises the real threshold
rather than restating the number and drifting away from it.

## Wire format

Unchanged.
