# Quality after pauses — 0.3.197

The verified 0.3.196 mobile session used an 8→2 Mbit/s initial adaptation.
Each of two later idle periods raised 2→2.8 Mbit/s for static refinement; resumed
movement then caused 2.8→2.1→2 Mbit/s. These two cycles required six encoder
rebuilds, although the idle refinements themselves needed only three frames.

0.3.197 remembers an idle boost that was followed by confirmed pressure. It
avoids repeating that failed boost while retaining bounded static refinement.
This history is session-local, not a measurement of physical link capacity.

## Policy

The first static recovery keeps the previous behavior: after the existing idle,
fresh-feedback, clear-pressure, six-sample and cooldown guards, raise bitrate
by one normal step and request at most three refinement frames within five
seconds. Remember the target immediately before this idle increase.

If a subsequent accepted reduction occurs before six healthy active recovery
observations have validated the boosted rate, reduce to the lower of the normal
reduction target and that remembered base. For example, 2.8→2 replaces the two
steps 2.8→2.1→2. A stronger ordinary reduction is never increased to the base.
The existing reduction cooldown, floor and pressure classification still apply.
Record the resulting target as a ceiling for future *static increases*.

At the next eligible idle recovery, if its proposed increase exceeds this
ceiling, consume the same one-shot opportunity and request the existing three
refinement frames at the current bitrate. No target request, queue-budget reset
or encoder rebuild is performed. The current motion target is not lowered by
this static ceiling, even if an active recovery probe has already exceeded it.
The same-rate refinement is counted separately from bitrate recoveries.

Ordinary recovery during healthy movement remains available above this ceiling.
Six healthy active recovery observations at a higher current target raise the
remembered static ceiling to that target and clear a pending idle-boost base.
Static and active observations cannot be combined into one six-sample streak.
These observations use the existing GUI health criteria; they do not establish
the maximum sustainable throughput for all workloads. Later reductions lower
the ceiling if needed. New sessions create a fresh controller with no memory.

At the full profile target, there are still no unnecessary idle refinements.
The static gate still expires, requires real activity to rearm, rejects missing
or stale feedback and pending sends, and prevents periodic idle trains. Drops
on the sixth observation still cancel recovery. A same-rate train does not
change the last bitrate-change timestamp or delay protective reductions.

On the observed two-cycle pattern the intended controller behavior is:

| Phase | 0.3.196 | 0.3.197 |
| --- | --- | --- |
| First pause | 2→2.8, three refresh frames | Same |
| Pressure after first pause | 2.8→2.1→2 | 2.8→2 |
| Second pause | 2→2.8, three refresh frames | Three refresh frames at 2 |
| Second resumption | Further cuts to 2 | Already at 2; ordinary protection remains |

This describes policy decisions, not a replay of missing sub-second physical
conditions or a guarantee of a particular rebuild count on every network.

## Diagnostics and tests

`Video motion quality memory` reports the static ceiling, pending boost base,
rollback count and same-rate refinement count. A same-rate recovery has its own
`Static video quality recovery` message; existing actual target changes retain
`Video bitrate adapted`. A ceiling of zero means no failed idle boost has been
remembered. The GUI consumes the idle opportunity for either refinement path.

Controller tests cover the first boost, cooldown preservation, direct rollback,
same-rate recovery, consumed opportunities, drops on the sixth sample, separation
of idle/active evidence, active probing above the ceiling, upward/downward
learning, stronger ordinary cuts, full-quality LAN and fresh-session reset.

Real codec tests exercise the three-frame path both with and without a bitrate
increase, including GPU-backed input that fails if materialized on the CPU.
On the local synthetic moving-detail image at 640x368 and 600 kbit/s:

- Hardware, CPU or GPU input: same-rate refinement reduced decoded-image error
  by 19.4%, using 11312 additional bytes and zero bitrate rebuilds.
- Software: decoded error was unchanged, with 125 additional bytes and zero
  bitrate rebuilds. Improvement at unchanged bitrate is codec-dependent.
- The existing higher-bitrate hardware refinement reduced error by 29.0% on
  this fixture. Same-rate refinement preserves a useful improvement here but
  is not equivalent to allocating more bits or a guarantee of identical quality.

The test checks that exactly three frames are forwarded and that subsequent
idle polling creates no further frames. Local evidence is retained under
`artifacts/motion-quality-tests`. Full physical acceptance still requires the
GEEKOM and the user's actual network.

The final fresh rebuild and full `scripts/test.ps1` run passed for 0.3.197,
including 172 transport/controller assertions. The first run stopped at the
existing hardware worker test's requirement of four captures within 750 ms;
both its standalone repeat and the full rerun passed without changing code or
test thresholds. Both attempts are retained in the local evidence directory.

## Physical test

Use 0.3.197 on both peers. Check LAN windowed/full-screen movement and idle
consumption, then restart both apps and use the iPhone hotspot. Perform at least
two movement/pause cycles: drag continuously for 30–45 seconds, pause about
90 seconds, and resume. The first unsuccessful idle boost may still occur;
the next pause should show same-rate refinement when the learned ceiling binds.
If the network is clear enough for healthy active recovery, higher rates remain
allowed. Compare sharpness during pauses and resumed movement, transient hitches,
actual encoder rebuilds, heartbeat timing and idle CPU in native and merged logs.

Capture pacing, resolution policy, transport priority/log admission from 0.3.196,
heartbeat timeout, and display behavior are unchanged. The TV black screens
were independently observed with LetsAssist closed and are not addressed by
this change. The verified 0.3.196 runtime/source checkpoint and earlier verified
0.3.191 reference are retained; this candidate is not published automatically.
