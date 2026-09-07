# Receiver-aware startup — 0.3.202

The approved 0.3.201 LAN test raised 2 -> 3 Mbit/s and then rolled back to
2 Mbit/s after two flow ticks read a receiver distress signal. Those ticks
completed 312/205 KiB with only 0/8657 bytes pending. The rejection was not
evidence of a slow network; it ended exploration and left ordinary recovery
to climb to 6 Mbit/s over the rest of the session.

## Change

During progressive startup, receiver distress now pauses increases. It no
longer contributes to the consecutive bad-network windows that trigger a
rollback. The transport-only no-progress signal also requires currently
pending data. The existing independently measured slow-drain/no-completion
conditions still trigger rollback after two bad windows, even when the
receiver is simultaneously unhealthy.

Each received feedback event is passed to the controller, including events
between flow ticks. Readiness requires two healthy reports with distinct,
increasing local receipt timestamps; a cached report cannot increase the
count. A new unhealthy report immediately clears both the receiver streak
and pending healthy flow evidence. Feedback must be no older than three
seconds, must not be future-dated, and a gap over three seconds requires
two fresh healthy reports again. Older reports cannot replace newer evidence.
Missing/expired feedback does not constitute permission to raise bitrate.

After readiness returns, all existing sender, receiver-starvation, motion,
completed-byte, queue-duration and queue-growth checks still apply. Two healthy
flow windows and the existing three-second spacing are still required. There
is no unconditional restart or new growth deadline: the original 30-second
window, idle termination, no rearm after pause, profile floors/ceilings, 50%
probe size and network rollback behavior remain. Persistent receiver trouble
can therefore keep the current rate until startup expires; pacing remains
active. No protocol change, extra thread or generated video traffic.

`Video startup exploration` now includes receiver readiness and distinct/healthy
report counts, alongside existing network windows, increases and rollbacks.

## Verification

Targeted controller tests pass 267 assertions (244 previous + 23 new), including
the sampled LAN201 queue/completion values with a cached receiver alarm, recovery
with distinct reports, fresh network evidence before resumed growth, reaching
the ceiling in the simulated healthy continuation, persistent receiver trouble
and expiry, no rearm after 90 seconds, stale/future/out-of-order feedback, and
preserved rollback on actual no-progress or slow-drain evidence. This is a
bounded policy replay, not a physical replay of the entire LAN session.

Checkpoint: `artifacts/checkpoints/before-receiver-aware-startup-0.3.201`, five
runtime files with verified matching copy hashes. Parent approved 9c69cbd,
tag `codex/pre-receiver-aware-startup-0.3.201-20260907`, working branch
`codex/receiver-aware-startup`. The 0.3.201 approval checkpoint remains available.

Full acceptance log: `artifacts/receiver-aware-startup-tests/acceptance-0.3.202.log`.
Final result recorded below after completion.

## Physical test

Run 0.3.202 on both peers. First test LAN with immediate continuous dragging
for 45 seconds, in windowed and fullscreen modes: observe initial sharpness,
its recovery and any brief stalls during increases. Logs should show that a
transient receiver signal pauses growth without causing the former network
rollback, and that healthy traffic can resume growth within the same startup
window. Reaching 8 Mbit/s is conditional on those measurements, not guaranteed.

Then repeat mobile immediate dragging, a pause of at least 90 seconds and
resumption; reconnect to repeat startup. Verify that the approved mobile
responsiveness and low idle CPU remain and real congestion still prevents
excessive growth. Physical results remain pending; no GitHub publication is
part of this change request.

Full fresh `scripts/test.ps1` completed successfully (exit 0):
`LetsAssist 0.3.202 tests: OK`. All 267 transport/controller assertions and
hardware H.264 encode/decode/worker checks passed. No source changes followed
this build. Runtime SHA256 manifest is in
`artifacts/receiver-aware-startup-tests/runtime-0.3.202-sha256.csv`.
Physical verification remains pending.
