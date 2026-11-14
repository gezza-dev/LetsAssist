# LetsAssist 0.3.99 architecture

Version `0.3.99` restores the frame-latency wait bound to 100 ms, undoing a
regression, and records what the 0.3.98 session finally established.

## What 0.3.98 measured

0.3.98 raised the bound to one second on the theory that the frame-latency
object was doing the pacing and the short bound had been forcing presents
through. The session refutes it exactly:

```
14:43:17  timeouts=3   displayed 2.9 FPS
14:43:22  timeouts=8   displayed 1.2 FPS
14:43:32  timeouts=17  displayed 0.8 FPS
14:43:47  timeouts=32  displayed 1.0 FPS
```

Timeouts grew by precisely one per second and the picture ran at precisely
1 FPS. **In a Remote Desktop session at full screen the object does not signal
at all**, so the bound is not a liveness guard — it is the frame rate. The
whole history lines up: 250 ms gave about 4 FPS in 0.3.87, and 100 ms about 10
through 0.3.88 to 0.3.92.

## The trade this exposes

Forcing a present without a free back buffer is what makes the blit block, and
the blit holds the D3D11 context that the DXVA decoder shares with it. 0.3.98
measured both ends of that curve in one session:

| present rate | blit | decoder |
|---|---|---|
| 1 FPS (0.3.98) | never above 16 ms | 0 overflow drops, 0 key frames |
| ~10 FPS (0.3.92) | up to 250 ms | 52 overflow drops, 15 key frames |

Smooth requires presenting rarely; fast requires presenting often. That is why
every version between 0.3.93 and 0.3.97 traded one symptom for the other and
none of them satisfied: they were all points on the same curve.

## Why the pacing versions failed, in hindsight

The pacing added delay *after* the latency wait, which gave the swap chain time
to retire before the next wait — so those sessions recorded few timeouts and
read as if the object were healthy. It was not; it was being given room. The
pacing was an accidental, expensive way of lengthening the same bound this
constant sets directly.

## What this release does

The bound goes back to 100 ms, which is the best point known on the curve
rather than a good one. The pacing removed in 0.3.98 stays removed: it was
measurably worse than no pacing at all, and its only real effect is available
from this constant.

## What comes next

The curve exists only because the presenter and the decoder share one D3D11
device and one immediate context, so a blocked blit blocks decoding. Giving the
presenter its own device — with the decoded surface shared across by handle —
removes the trade rather than balancing it: the blit could then block as long
as the display needs while decoding continues at full rate.

That is the outstanding work, and it is the only remaining approach that does
not consist of choosing a point on a curve where both ends are bad.

## Wire format

Unchanged.
