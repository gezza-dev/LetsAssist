# Adaptive video startup — 0.3.198

The two physical 0.3.197 mobile sessions started at 8 Mbit/s and recovered
fluidity gradually. The initial convergence path never activated. It was
consulted only in the five-second telemetry/adaptation block, although its
paired transport evidence is updated in approximately one-second windows.
One observed pair completed at 4.100489 Mbit/s and was rejected by the separate
half-target gate despite sustained queue pressure.

## Change

The existing one-second flow tick now calls TryStartupConvergence before the
ordinary five-second adaptation block. It can apply one initial adjustment
within the first 60 seconds after capture starts, before any bitrate recovery.
No new thread, timer, network probe or periodic frame is created. Actual GUI
tick scheduling and the availability of capture/transport samples bound when
this check runs; this is not a hard real-time deadline.

The evidence requirements remain: two consecutive data-bearing strong windows,
at least 16 KiB completions each, queue nonempty for at least 90% of each window,
estimated residence at least 350 ms, confirmed sustained pressure, and fresh
observed/window timestamps no older than 1500 ms. Drained queues, counter resets,
sampling gaps, isolated bursts and no-progress-only stalls do not infer capacity.

Use the faster completion rate in the pair, add 15%, round upward to 100 kbit/s.
Instead of requiring the raw rate to be below half the current target, require
the resulting candidate to be strictly below an ordinary 25% reduction. Repeat
that comparison after clamping to the profile floor. Example: at 8 Mbit/s,
a 4.10048 Mbit/s pair gives 4.8 Mbit/s; a 6 Mbit/s pair cannot trigger this path.
Completion under load is a working estimate, not measured spare link capacity.

The shared bitrate controller enforces its existing reduction cooldown. The
faster check never collects healthy recovery samples and cannot accelerate
ordinary recovery, repeat a fast cut, or bypass the 0.3.197 static recovery
memory. Once accepted, update the encoder target and both queue byte budgets.
No resolution change is requested by this startup branch. The target change
may still rebuild the hardware encoder and produce a large first keyframe.

The five-second path now handles ordinary reductions and recovery only; there
is no second route to invoke fast convergence after the startup window expires.
A healthy LAN still starts at the full profile target. This intervention does
not permanently lower initial quality, alter heartbeat/control priority, or
change encoder initialization. It aims to shorten sustained startup overload;
it cannot remove all delay before two trustworthy measurement windows exist,
or guarantee that a mobile link satisfies the convergence conditions.

## Diagnostics and verification

An accepted adjustment logs `Adaptive video startup` with old/new target,
time since capture start, paired completion rate and qualifying window count.
`Video initial bitrate convergence` continues reporting evidence and cumulative
fast reductions. Encoder statistics remain authoritative for actual rebuilds,
since requesting a target and applying it are asynchronous operations.

Targeted tests cover the 4.1 Mbit/s boundary, two-second evidence, future/stale
samples, one adjustment, ordinary cooldown after startup, floor, missing or
expired start timestamp, healthy LAN, no-progress stalls, cooldown after an
ordinary reduction, and exclusion after a recovery. Existing 197 static memory
and transport tests remain in the suite.

A bounded fluid-link simulation compares one-second startup, five-second fast
convergence and ordinary reductions, with producer rate and queue budget
following the target. It also checks an unconstrained 20 Mbit/s LAN. This is a
deterministic controller/transport model, not a physical QUIC, radio or encoder
benchmark. Full suite and local evidence: artifacts/adaptive-startup-tests.

Validation completed: fresh build and full `scripts/test.ps1` passed on the
first run for 0.3.198, including 190 transport/controller assertions. In the
1.6 Mbit/s model, elapsed time to the 2 Mbit/s profile floor is 2 seconds for
one-second startup, 5 seconds for five-second convergence, and 25 seconds for
ordinary reductions (one, one and five cuts respectively). This floor exceeds
the modeled capacity, so reaching it does not imply elimination of congestion.
The 20 Mbit/s model retains 8 Mbit/s with zero cuts. Runtime SHA256 hashes and
the full acceptance log are retained alongside the targeted build/test logs.

## Physical acceptance

Use 0.3.198 on both peers. On mobile, begin dragging shortly after the desktop
appears, observe the first 20-30 seconds, then continue a 30-45 second movement /
90 second pause cycle twice. Disconnect and reconnect while still on mobile to
repeat startup. Restart both apps before the LAN window/full-screen check.
Inspect merged and native logs for startup target/time, video flow and queue,
actual encoder rebuilds, heartbeat, static refinements and idle CPU.

Compare perceived initial freeze and time to fluid motion, not just first-frame
arrival. These are distinct measures. Physical validation is pending. Runtime
and source checkpoint of 0.3.197 are retained; this version is not automatically
published. The 0.3.196 and original verified 0.3.191 references remain available.
