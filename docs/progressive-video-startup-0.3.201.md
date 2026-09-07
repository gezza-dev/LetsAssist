# Progressive video startup — 0.3.201

Mobile 0.3.200 tests on 7 September isolated the remaining problem to the first
motion after connecting. The sender began at 8 Mbit/s and corrected to 2 Mbit/s
after 7–14 seconds. Resuming after long pauses began near the sustainable rate
and did not reproduce the same visible freeze. Idle CPU stayed near 0.5%.

## Behavior

Live sessions now configure the encoder and both queue budgets at the existing
profile floor before submitting the first image: Quality 2 Mbit/s, Balanced
1.25 Mbit/s, Data saver 0.5 Mbit/s. Profile ceilings remain 8/5/2 Mbit/s and
capture/encoded resolution limits remain unchanged. No preliminary network
speed test delays displaying the desktop.

The one-second flow observer explores upward for at most 30 seconds from video
start. It uses cumulative submitted/completed video bytes and capture/encoder
counts, so a LAN that drains between frames can produce useful evidence without
needing a persistent queue. Each eligible window must last 750–1500 ms, contain
at least 16 KiB both submitted and completed and at least 8 captured and encoded
FPS. At least 90% of submitted bytes must complete, pending data must represent
at most 150 ms of that window's completion rate, and queue growth must not
exceed 16 KiB. Sender/receiver pressure and an existing measured queue delay
above 150 ms prevent growth. No-progress/receiver-starvation signals block it.

Two consecutive eligible windows permit a bounded 50% target increase, capped
at the selected profile ceiling. Increases are at least three seconds apart.
Each increase updates the encoder request and both queue budgets together.
Ideal continuous Quality traffic reaches 2 -> 3 -> 4.5 -> 6.75 -> 8 Mbit/s in
roughly twelve seconds including the first observation. This is a policy test,
not a measured LAN timing guarantee. Hardware may reconstruct the encoder for
each accepted increase; this cost is an explicit physical-test concern.

Completion throughput is evidence about current traffic, not spare link
capacity. Multiplying it by a fraction would trap an application-limited
sender at a low rate. The bounded increases deliberately probe for headroom;
the short-queue and completion gates provide margin and renewed evidence.
Constants are conservative initial policy choices, not a calibrated bandwidth
estimator or proof of an optimal safety margin on every radio network.

Two consecutive blocked/slow-drain windows end exploration. Slow drain here
means pending data without completions or pending exceeding 350 ms of observed
completion throughput. If a probe was made, return once to its preceding rate,
respecting the profile floor. This rollback is allowed before the ordinary
five-second reduction cooldown; it ends exploration, preventing a rebuild loop.
The preceding rate is a last tested operating point, not guaranteed capacity.
Existing ordinary pressure adaptation continues after exploration and can cut
further when appropriate. Below-floor links still rely on existing pacing.

Exploration also ends after five seconds without substantial motion once
motion has been seen, on the 30-second deadline, on a backwards clock, or when
ordinary adaptation changes the target. It never restarts on idle/resume or
bitrate changes. Gaps/counter resets discard measurements. Empty desktop traffic
cannot trigger probes. The last increase to the ceiling remains subject to
rollback until validated by the following healthy observation opportunity.

Ordinary growth is suppressed while exploration owns growth. Existing bounded
static recovery remains available afterward, with its one-shot three-frame
refresh and motion-memory rollback. No timer/thread or periodic video input was
added. Startup raw admission from 0.3.200 remains active independently for its
own bounded period. Complete encoded packets/keyframes are never discarded.

Legacy controller callers retain the previous maximum-rate initialization and
startup convergence unless the new constructor option is explicitly enabled.
Only the live GUI enables it. No protocol change, new codec or external service.

## Diagnostics and verification

Startup profile logging distinguishes initial bitrate from profile ceiling.
`Progressive video startup` logs target changes and elapsed time.
`Video startup exploration` logs phase activity, observed completion bitrate,
healthy/bad windows and increase/rollback counts. Existing frame-size, flow,
encoder reconstruction, queue, idle and viewer telemetry remains available.

Targeted production-controller tests cover clean application-limited LAN reaching
its ceiling, slow mobile without growth, rejection of a ceiling probe, no growth
loop after rollback, initial idle followed by motion, 90-second pause/resume,
sample gaps/counter resets, tiny transfers, expiry, interaction with ordinary
cuts/static recovery, profile initial rates and unchanged legacy tests.
Targeted suite: 244 assertions passed. Full fresh acceptance result recorded below.

Before modification: tag `codex/pre-progressive-startup-0.3.200-20260907`,
five-file runtime checkpoint `artifacts/checkpoints/before-progressive-startup-0.3.200`
with matching SHA256 hashes. Changes on `codex/progressive-startup`.

## Physical acceptance still required

Use 0.3.201 on both peers. On mobile, connect and drag immediately, continue for
45 seconds, pause at least 90 seconds and resume; reconnect and repeat. After
restarting both peers, repeat on LAN in windowed/fullscreen modes. Record whether
the first drag improves, whether initial sharpness reaches the expected level,
and whether bitrate increases introduce brief visible stalls. Logs must confirm
LAN ascent, bounded mobile probing/rollback, no idle rearm or periodic refresh,
and preserved low idle CPU. A lower initial bitrate may temporarily reduce
sharpness; frame dimensions remain the same. No physical success is claimed yet.

Full fresh validation: `scripts/test.ps1` completed with exit code 0 and
`LetsAssist 0.3.201 tests: OK`. Core, application, network, capture, video, input
and crypto checks passed. The hardware worker produced 5/5 packets; both detected
hardware H.264 encoders passed multi-frame decode (6/6 each, GPU output).
Runtime hashes: `artifacts/progressive-startup-tests/runtime-0.3.201-sha256.csv`.
No source changes after the successful full build. Physical testing is pending.
