# Initial bitrate convergence — 0.3.195

The 0.3.194 mobile test began at 8 Mbit/s and required five reductions/rebuilds
to reach the existing 2 Mbit/s floor. Transport pressure was confirmed, but the
fixed 25% steps prolonged initial convergence. Decoder overflow and large
pending sends also appeared during that period. The logs did not support a
NetBird relay-to-direct transition as the explanation.

0.3.195 permits one larger initial reduction using stronger transport evidence.
It preserves the initial 8 Mbit/s profile on a healthy LAN; there is no device,
hotspot or relay-specific preset and no bandwidth probe.

## Evidence and target selection

The existing capture-pacing observer still produces its one-second transport
windows. The ordinary congestion classifier and its two-window confirmation
remain. A pair qualifies for initial convergence only when **each** window has:

- the ordinary slow-drain conditions, including positive completion progress
  below 90% of the current target and pending work at the end;
- at least 90% of observed time with pending work;
- estimated queue residence of at least 350 ms;
- at least 16 KiB completed, excluding tiny startup completions.

An empty queue or any nonqualifying window breaks the pair. The observation and
last completed window must both be fresh within 1.5 seconds. Clock/counter resets,
long observation gaps, capture restart and target changes discard evidence.
No-progress-only stalls retain normal protection but cannot infer a target rate.

The faster of the two qualifying completion rates is used, so one slow window
cannot alone force the target down to that rate. It must be no more than half
the current target: a modest mismatch or moderate queue delay continues to use
ordinary adaptation. The working candidate is that faster rate plus 15%, rounded
up to 100 kbit/s. The margin avoids mechanically treating observed throughput
as a hard upper limit on capacity; it does not prove the target sustainable.

The controller accepts this candidate only if it is below its normal 25% cut,
clamped to the existing profile floor, and only after the normal reduction
cooldown. It counts at most one such accepted reduction per session, before any
bitrate recovery. If the first pressure observation has no usable rate, a normal
cut may precede a later qualifying initial convergence step. Suppressed attempts
do not consume that allowance. Later reductions remain the ordinary policy.

Example: two qualifying windows at 1.2 and 1.6 Mbit/s produce a rounded
1.9 Mbit/s candidate, clamped to 2 Mbit/s for the 8 Mbit/s profile. The controller
can request 8 → 2 directly instead of 8 → 6 → 4.5 → 3.375 → 2.53125 → 2.
Two qualifying windows near 6 Mbit/s do not justify this path at an 8 Mbit/s
target; the ordinary reduction remains available.

## Scope and limits

Completion rates are observations under load, not measurements of spare physical
bandwidth. RTT, completion batching and admission can influence them. Requiring
two stronger windows limits the fast path's scope but cannot identify the
physical bottleneck or guarantee an optimal target. The 2 Mbit/s floor is still
policy, and may remain above what a very constrained connection can sustain.

The five-second GUI adaptation cadence is unchanged: this reduces intermediate
steps, not the delay before the first existing adaptation observation. Capture
pacing, byte admission, queue estimates, receiver/encoder protection and normal
keyframe recovery continue to operate. No encoder implementation, codec property,
resolution rule, protocol or idle polling frequency changed.

Static quality recovery and its later motion behavior are unchanged. In
particular, the previous mobile pattern of idle 2 → 2.8 followed by cuts on
resumed motion is a separate follow-up. The initial fast allowance is disabled
after the first recovery, even if it was unused before then. The new feature
does not claim to eliminate that pattern or every initial freeze/keyframe burst.

## Diagnostics and tests

`Video initial bitrate convergence` logs the working candidate, faster paired
completion rate, qualifying-window count and accepted fast-reduction count.
Candidate zero means no currently eligible fast target. An actual use emits
`Initial video bitrate convergence` alongside the existing bitrate-adapted log.
Compare those with actual encoder rebuild counters, receiver overflow and
transport queue behavior. Existing log prefixes are preserved.

`VideoTransportPressureTests` includes evidence, reset and controller checks:
strong pairs, faster-window selection, improving progress, insufficient data,
moderate delay, modest rate mismatch, stalls without a rate, cooldown, one-use
limit, floor and recovery boundaries. Production change-filter sampling/export
and target-reset integration are exercised as well.

A deterministic bounded-admission transport model at 1.6 Mbit/s reaches the
2 Mbit/s floor in one cut after 5 seconds, versus five cuts after 25 seconds with
the preceding policy. Its synthetic clock starts at 1000 ms, so printed decision
ticks are 6000 and 26000 ms. A 20 Mbit/s model makes no cuts and stays at 8 Mbit/s.
These are controller/simulation results, not real codec rebuild counts, a replay
of unrecorded mobile sub-second data, or a physical speed guarantee.

Full `scripts/test.ps1` passed after a fresh 0.3.195 build, including 149 transport
assertions, 84 sender checks, 57 static-desktop probes, real software/hardware
codecs and GPU input, application, network, capture, input and crypto checks.
Local evidence is `artifacts/initial-convergence-tests/acceptance-0.3.195.log` and
`runtime-0.3.195-sha256.csv` beside it. No capture retry was needed in this run.
The 0.3.194 runtime and source checkpoint precede this intervention, with older
verified references retained. 0.3.195 is a new physical-test candidate.

## Physical validation

Use 0.3.195 on both peers. First repeat a LAN test to verify stable quality and
target. Then start a fresh session with only the GEEKOM on the iPhone hotspot,
keeping its 4K desktop. After about 15 seconds, drag/scroll for 30–45 seconds,
pause for 90 seconds and resume; repeat in full screen. Keep the screen available
for local automated capture checks.

Review time to a usable motion rate, initial cut/rebuild count, decoder overflow,
initial candidate/qualification telemetry, sharpness and idle consumption. If
the mobile link is faster on this run, no initial convergence event can be
correct. Unknown/short samples must not be treated as proof of a fast-step bug.
Compare behavior against the actual observed network conditions, not merely the
fact that the connection uses a hotspot.
