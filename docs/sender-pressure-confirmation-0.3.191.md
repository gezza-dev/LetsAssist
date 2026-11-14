# Confirm local encoder pressure before bitrate cuts — 0.3.191

The 0.3.190 physical run delivered the final image and maintained healthy idle
without recovery requests. It still reduced bitrate for a new 1047 ms queue-age
sample after rebuilding the encoder and a single 1016 ms encoder call after
movement stopped. These were fresh measurements, not reuse of an old sample.
Their internal driver cause is unknown. This change limits the bitrate response
to isolated costs; it does not remove the underlying call delay.

## Policy

The existing raw sender-pressure classifier still controls capture pacing and
eligibility for bitrate recovery. It retains the 200/500 ms thresholds for fresh
completed-call duration, queue age and currently running calls. A separate state
filters local pressure passed to the bitrate controller:

- Completed-call cost needs two consecutive observations with new completions
  and a completion timestamp no older than five seconds. Both must exceed the
  existing 200 ms elevated or 500 ms severe threshold. The confirmed level is
  the lower of the two levels, so one severe spike cannot establish severe load.
- A clear or stale observation, encoder rebuild, clock rollback, or observation
  gap over 7.5 seconds clears confirmation. Completion counters cannot be reused.
  The worker exposes a generation counter incremented on each Configure call;
  cumulative completion counters retain their existing lifetime semantics.
- Current CPU pressure and new frame replacements bypass cost confirmation at
  the existing thresholds. A call still running for at least two seconds also
  bypasses confirmation when observed by the periodic sampler. The two-second
  threshold is not a guarantee of checking or reacting within two seconds.
- Transport congestion and backpressure drops feed the existing bitrate
  controller directly. Its thresholds, cooldown, floor and recovery rules remain
  unchanged. Receiver feedback continues to control pacing.

The normal sampling interval is five seconds. With the controller's existing
hysteresis, severe completed-call pressure can cut bitrate on the second slow
sample; elevated pressure can cut it on the third. This deliberately delays a
bitrate cut caused solely by call cost while pacing reacts on the first sample.
CPU, replacements, transport drops or an observed long-running call can still
cause earlier adaptation. A rebuild starts a new cost-confirmation sequence.

New `Video sender pressure` telemetry records the raw pacing level, filtered
bitrate level, reason, consecutive cost samples and encoder generation. Bitrate
adaptation messages now include both sender levels. Codec output pumping,
final-frame delivery, overlays, watchdog and video protocol are unchanged.

## Validation

`VideoSenderPressureTests` is part of the standard video build and test scripts.
Its 47 assertions cover isolated and repeated costs, pauses, generation changes,
sample freshness, repeated counters, time discontinuities, severity transitions,
independent pressure signals and integration with the actual bitrate controller.
Sustained severe and elevated overload still reduce bitrate; healthy active
samples allow recovery. Network pressure and transport-drop bursts still reduce
bitrate without waiting for local cost confirmation.

A deterministic replay of selected 0.3.190 observations reproduces the old
8 → 6 → 4.5 → 3.375 Mbit/s sequence. With the filter it retains only the initial
8 → 6 Mbit/s reduction justified by actual startup drops. This uses recorded
inputs, including recorded rebuild generations, and disables recovery in both
controllers to isolate reductions. It is a policy regression test, not a full
system simulation or a prediction of the next physical session's bitrate.

The hardware asynchronous-output tests also verify that reset/reconfigure
advances the generation for both CPU-backed input and real DXGI surfaces.
Full `scripts/test.ps1` passed for 0.3.191, including application startup, QUIC,
capture, GPU preparation, hardware and software H.264, static delivery, watchdog,
overlays and crypto. Local single-input hardware delivery plus decoder setup took
344 ms with CPU-backed input and 313 ms with a DXGI surface; these include cold
initialization and are not steady-motion latency measurements. Both runs also
passed 60 seconds of simulated healthy idle, a static keyframe and reconfigure.
Acceptance evidence is `artifacts/sender-pressure-tests/acceptance-0.3.191.log`;
runtime hashes are in the same directory's `runtime-0.3.191-sha256.csv`.

## Physical acceptance

Run 0.3.191 on both peers using the GEEKOM's usual 4K desktop and scaling. In
windowed and full-screen views, leave the desktop quiet for 60 seconds, move only
the pointer for 10 seconds, drag a window continuously for 20 seconds, then pause
for 30 seconds and resume movement. Check fluid motion, immediate final position,
text clarity and normal shutdown.

Review merged and assisted native logs for unconfirmed isolated cost without a
bitrate cut, genuine congestion still adapting, stable quiet periods, converged
submitted/packet timestamps, healthy idle and no repeated recovery requests.
Zero bitrate changes is not a requirement when there are actual drops or load.
Physical acceptance remains pending; local hardware tests are not GEEKOM results.
