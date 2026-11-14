# Startup video admission — 0.3.200

Physical 0.3.199 mobile sessions still briefly stalled at the first drag despite
successful initial bitrate convergence after about seven/eight seconds. The
first motion accumulated hundreds of kilobytes before enough transport evidence
existed to adapt the target. LAN handled the same initial target successfully.

## Implementation

The existing raw-frame backpressure sink optionally receives the transport
statistics callback. In live sessions this enables a temporary admission budget
for 30 seconds from its first frame attempt. Without the callback its previous
behavior is preserved. No new thread, timer or periodic frame is created.

The temporary allowance starts at 128 KiB and is capped by the ordinary bitrate
budget. A recent measured completion window may increase it to 350 ms worth of
completed bytes, again capped by the ordinary budget. The shared queue estimator
requires a data-bearing busy window (at least 250 ms and 16 KiB completed), rejects
old rates after empty queues, counter resets, sample gaps or lack of progress.
Completion rate is a local working estimate, not spare network capacity. A fast
LAN can use its ordinary allowance when a valid busy sample supports it; on a
LAN that empties between frames the smaller allowance usually does not bind.
That expectation still requires physical verification.

The protection ends after 30 seconds and does not rearm on idle or target changes.
A backwards clock ends it rather than extending it indefinitely. Bitrate changes
continue to update the ordinary budget; the startup allowance can never exceed
that budget, including its existing 96-KiB minimum at low bitrate. No bitrate,
resolution or encoder configuration changes are performed by this new helper.

Admission compares bytes already pending to the effective allowance before
forwarding a raw capture frame. It rejects excess raw work, not encoded H.264
packets: decoder reference chains remain intact. A complete keyframe can exceed
the allowance and must drain before more work is admitted. The allowance is
therefore a soft admission threshold, not a hard cap on bytes in flight. Already
queued asynchronous encoder work and the next encoded frame may overshoot it.
The first oversized image itself is not made smaller by this intervention.

The existing 0.3.199 startup bitrate convergence and ordinary adaptation remain.
A smaller standing queue may change which pressure windows qualify for bitrate
cuts; useful completed throughput, delivered FPS, quality and rebuilds must be
checked together. Merely reducing a queue counter would not prove improvement.
At expiry the ordinary budget resumes; check for a new backlog around 30 seconds.
Later first movement after a long initial idle is outside this bounded treatment.

## Diagnostics

`Video startup admission` in one-second flow telemetry reports whether the
last admission attempt was protected, its effective budget and cumulative
additional raw-frame drops (frames the ordinary budget would have accepted).
Ordinary drop counters still include all rejected frames. These numbers are
not packet loss, and the cached active/budget fields update on frame attempts,
so they can remain unchanged during an idle interval. Existing bitrate target
and queue-budget telemetry continues to describe ordinary policy.

## Tests

Tests cover initial allowance, growth on fast completions, measured mobile rate,
empty-epoch and counter resets, smaller ordinary budget, expiry, non-rearming,
clock rollback, whole-keyframe drain and raw-frame admission using the production
backpressure sink. A bounded fluid-link model compares queued-byte time and
completed bytes with and without protection, using whole-frame arrivals and a
200-ms initial completion delay. It checks both a 3-Mbit/s link and a 20-Mbit/s
LAN and prevents a lower queue from being accepted at a large throughput cost.
This is not a QUIC/radio/codec replay. Full suite includes existing real codec,
static refinement, capture, transport and application tests. Local evidence:
artifacts/startup-admission-tests.

The fresh build and complete `scripts/test.ps1` run passed for 0.3.200, including
227 transport/controller assertions. In the model the 3-Mbit/s queued-byte
sample sum fell from 129787500 to 63787500 (about 51%) with 7425000 completed
bytes in both cases. At 20 Mbit/s completed bytes were 20090000 versus 20040000,
about 0.25% less. These are model results, not measured physical-session gains.
The first targeted test had an incorrect expectation of 75000 bytes for the
ordinary 2-Mbit/s budget; it was corrected to account for the existing 96-KiB
floor, which the implementation does not alter. Runtime hashes and logs are saved.

## Physical validation pending

Install 0.3.200 on both peers. Repeat immediate first drag on mobile, disconnect
and reconnect and repeat. Continue movement beyond 30 seconds to check expiry,
then pause/restart movement to check existing quality recovery. Restart both
apps and check LAN windowed/full-screen behavior, especially its first drag.
Compare visible first-motion delay, FPS, completion throughput, effective budget,
raw drops and encoder rebuilds in both native and merged logs. The goal is less
initial backlog without a disproportionate loss of fluidity or LAN quality;
it is not a promise to remove all mobile startup delay.

The 0.3.199 source/runtime checkpoint is retained. Earlier verified baselines
remain available. Handoff and physical evidence stay private; no automatic push.
