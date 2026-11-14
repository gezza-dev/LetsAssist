# LetsAssist 0.3.89 architecture

Version `0.3.89` makes a stalled receiver visible to the sender, and stops a
drowning decoder from asking for the one thing that makes it worse.

## What the 0.3.88 session showed

Dragging a window to the top edge of the screen arms the Windows snap preview,
a full-screen translucent overlay. Nearly every macroblock changes at once, so
the encoder cannot code it as motion. The payload shows it — 5386 kbit/s at
09:21:06, 8435 kbit/s at 09:21:11, and a one-second peak of 1845 KiB against a
session median of 861 KiB.

**That spike is not the trigger, and this document said otherwise until the
0.3.89 session disproved it.** 0.3.89 reproduced the overlay deliberately and
produced the same class of spike — 1547 KiB against a median of 617 — with no
collapse whatsoever: `overflow drops 0, skipped 0, key-frame requests 0`, 1101
decoded and 1097 displayed. The variable that differs is the video window:
0.3.88 recreated it four times (`target rebinds 4`) and the collapse began
eight seconds after the first, while 0.3.89 recreated it never
(`target rebinds 0`). The memory tells the same story — 0.3.88 rose 86 MB and
kept it, 0.3.89 rose 44 MB and gave it back within five seconds.

Window recreation is now the leading hypothesis and the overlay merely
loads the pipeline while it happens. Two sessions are a correlation, not a
cause; the next test has to vary the two independently.

The assistant's decoder fell behind, and then this happened for fourteen
consecutive seconds:

```
09:21:25  display queue 15 ms, decoded/displayed 0.0/0.0 FPS, stale 22, CPU 1.8%
09:21:26  display queue 15 ms, decoded/displayed 0.0/0.0 FPS, stale 21, CPU 1.4%
09:21:27  display queue 15 ms, decoded/displayed 0.0/0.0 FPS, stale 18, CPU 1.4%
09:21:28  display queue 15 ms, decoded/displayed 0.0/0.0 FPS, stale 21, CPU 1.4%
```

The sender's answer: `receiver-starved pacing False`, `bitrate dynamic 0`,
capture still at 21-23 FPS and 8 Mbit/s at full 2304x1440.

## The blind spot

`VideoReceiverCongestionLevel` classified all of that as `vclClear`. Every
severe rule requires `decoded >= 5.0 FPS` before any ratio can trip, so a
report of *zero* decoded frames falls through all of them:

- queue 15 ms — under every threshold (500, 250, 150, 100)
- CPU 1.4% — under
- `stale 22 >= 15` yes, but `decoded 0.0 < 5.0` — fails

Not even `vclElevated` fires. The guard built to detect receiver distress was
blind to the most severe form of it.

The queue reading cannot rescue it, and the reason is worth stating: it comes
back at a healthy 15 ms *because* the decoder had just discarded its backlog.
The overflow handling erases the very evidence the rules look for.

The minimum decoded rate exists to stop an idle desktop from reading as
distress, which is a real concern. But the discriminator between "idle" and
"collapsed" is not the decoded rate — it is whether frames are arriving and
dying. On an idle desktop the sender drops duplicates, nothing arrives and
nothing goes stale. A stalled decoder discards frames by the dozen while
decoding none, and the feedback already carries that number: the decoder's own
discards are folded into `StaleFramesReplacedSinceLastReport`.

So the new rule needs no new wire field. A decoded rate under 5 FPS with ten
or more frames dying per second is severe; five or more is elevated.

## The key-frame loop

The same session recorded 15 key-frame requests in 9.4 seconds, one every
600 ms, each an IDR at 2304x1440 — the most expensive frame to decode —
delivered to a decoder that was 641 ms behind on a single call.

The cause was where recovery was declared. `FAwaitingKeyFrame` cleared the
moment a key frame *reached the worker*, before it was decoded. At 21 FPS the
next overflow arrives within a couple of hundred milliseconds, sees a cleared
flag, and counts a brand-new episode: another request, another IDR.

Recovery is now declared after the frame has actually been decoded. Nothing is
suppressed and no request is delayed, so no blackout can result — the decoder
simply stops treating a key frame still in flight as proof that it has already
recovered.

## What was inspected and deliberately not changed

The third item on the plan was the coupling by which a rising decode cost
shrinks the admissible queue, making overflow easier exactly when it hurts
most. Inspection bounded its whole dynamic range to a single slot:
`AdmissibleQueuedCommands` is `clamp(250 / EWMA, 3, 4)`, so the collapse moved
it from 4 to 3.

The real arithmetic is elsewhere. A single 641 ms decode call at a 46 ms frame
interval means thirteen frames arrive during it; no queue depth of 3, 4 or 10
absorbs that, and deeper queues buy the absorption with latency. Sustained
slowness has exactly one correct answer — slow the sender — which is what the
classifier fix restores. Changing the depth would trade latency for a
marginal effect, so it stays as it is until the reproduction recipe can show
what the change is actually worth.

## Verification status

The 0.3.89 session was healthy end to end and confirmed the 0.3.88 teardown
fix again (zero `ERROR` lines). It did **not** exercise either change in this
version: the receiver never entered distress, so the classifier never had a
starved report to classify and the decoder never requested a key frame. Both
fixes remain covered by automated tests only.

It did surface something new. A bitrate reduction fired with every input
reporting healthy —

```
10:10:29.702 Video bitrate adapted: 8000000 -> 6000000 bit/s
             (network clear, receiver clear, sender clear)
```

— and the session summary records it as `bitrate changes 1 (dynamic 0,
encoder rebuilds 1)`: applied by rebuilding the encoder rather than in place
through `ICodecAPI`. Earlier sessions never changed bitrate at all, so this is
the first time the path has been seen working. Whether the all-clear reason
string is inaccurate or the decision uses a signal it does not print, and why
the dynamic path was not taken, are both open.

## Still unexplained

The 0.3.88 working set rose from 171 MB to 257 MB and never came back, while
0.3.89 rose 44 MB and returned. A transient rise with larger frames is
expected; the retention is not, and it correlates with window recreation.
Measure it; do not guess.

## Wire format

Unchanged.
