# Transport queue estimate — 0.3.194

The old pacing estimate divided pending bytes by an EWMA of completion throughput
from individual capture polls. Any positive completion sample could seed it,
including a tiny startup write. The rate also survived a drained queue and a long
pause. A subsequent large frame could then produce a huge estimate unrelated to
observed transport delay. The preceding physical test recorded a 377,487 ms
maximum already in its first one-second report; that is not a measured wait.
The exact sub-second sample responsible was not logged.

0.3.194 replaces this EWMA with `LetsAssistTransportQueueEstimate`. It changes
queue-delay-based capture pacing and diagnostics. The separate transport bitrate
classifier introduced in 0.3.193 is unchanged.

## When a rate is usable

A nonempty queue starts an observation period. Only completion differences after
that point contribute to its rate. At least 250 ms and 16 KiB of completed data
are required for a usable window. The minimum byte count prevents tiny metadata
or startup completions from becoming the denominator of a large video frame;
it is a sampling requirement, not a minimum assumed network speed.

The estimate is current pending bytes divided by that window's completion rate.
It is still an estimate based on transport progress, not available bandwidth,
the age of a particular packet, or decode/display latency. There is no artificial
maximum delay clamp and no substitution of the configured bitrate. A test with
real simulated slow progress produces an 800 ms estimate and slows capture even
below the byte backlog thresholds.

The rate can be reused between window boundaries within the same nonempty
period. Each subsequent window either replaces it with a fresh rate or marks it
unavailable. A zero-progress or undersampled window cannot preserve the old rate.
After one second without completion progress the diagnostic state explicitly
reports that condition, without inventing a drain time.

Draining the queue immediately clears the observation period. The next nonempty
sample needs its own evidence, even if it is a large keyframe. Clock rollback,
counter reset, an observation gap longer than 1.5 seconds, capture restart or a
target bitrate change also discard the old estimate. Repeated timestamps do not
manufacture new evidence. Arithmetic overflow invalidates rather than wraps a
measurement.

## Pacing and diagnostics

When no rate is available, the estimate contributes no delay-based pressure.
Absolute pending-byte watermarks, MsQuic's ideal send window, external receiver
and encoder pressure, backpressure admission and congestion dwell remain active.
The 0.3.193 bitrate classifier independently observes sustained slow progress or
a two-second transport stall, including flows too small for this pacing estimate.
Thus an unknown estimate does not disable queue protection.

Logs distinguish:

- `0 ms (empty)`: the queue was observed empty;
- `unknown (insufficient samples)`: a nonempty queue lacks a usable rate, or
  observations have just been reset;
- a numeric value with `(measured rate)`: an estimate from the qualifying window;
- `unknown (no completion progress)`: pending data without progress for a second.

`completion window` replaces `completion EWMA`; zero there with an unknown state
does not mean zero available capacity. The one-second flow log also records the
window's completed bytes, duration and no-progress time. The session maximum is
updated only by available estimates; zero can mean none has been available yet.
Old log parsers that expect `estimated queue <integer> ms` need to accept unknown
states. Protocol messages, frame production, capture polling frequency and idle
refinement budgets are unchanged.

An important expected result on a fast LAN is many unavailable estimates:
queues that drain between polls do not need a persistent drain-rate estimate.
Pending bytes and completion totals remain visible for those short bursts.

## Verification and physical test

`VideoTransportPressureTests` adds 24 assertions for tiny completions, fresh
rates, queue growth, empty/resume transitions, insufficient window duration,
zero progress, observation resets, overflow, and production pacing behavior.
The 90 existing transport pressure assertions remain in the same suite.
`VideoEncodingTests` retains the pacing hysteresis/ramp checks and now requires
fresh evidence before a queue-delay signal starts its dwell.

All acceptance components passed after a fresh full build. The initial
`scripts/test.ps1` run stopped at DXGI screen capture with access denied
(`0x80070005`). The user reported that the screen had entered standby. The
capture suite passed on retry without code changes; standby/desktop availability
is a plausible explanation, not established solely by that error code. Video,
capture worker, input and crypto suites were completed separately after the
initial interruption. Core, application and network had already passed.
Evidence is stored locally under `artifacts/queue-estimate-tests`:
`acceptance-0.3.194.log`, `capture-retry-0.3.194.log`, `video-0.3.194.log`,
`capture-worker-0.3.194.log`, `input-0.3.194.log`, `crypto-0.3.194.log` and runtime
SHA256 hashes. The original interrupted log is retained rather than called a
successful uninterrupted full run.

The source and runtime checkpoint of 0.3.193 precedes this intervention; the
older 0.3.191 reference is also preserved. This is a new physical-test candidate.

On both peers use 0.3.194, with the assisted desktop at its usual 4K resolution.
Start a fresh session, drag/scroll for 30 seconds, pause for 60 seconds and resume;
repeat in windowed and full-screen modes. Review startup and the first large
updates after each pause for quality, fluidity and final-frame delivery. Logs
should distinguish empty/unknown from measured estimates without enormous
startup maxima derived from tiny completions. Verify bitrate stability, decoder
recovery counts and low idle CPU against 0.3.193. A physical constrained-link
test remains a separate validation step.
