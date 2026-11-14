# Asynchronous final-frame delivery and sender-pressure freshness — 0.3.190

In the 0.3.189 physical run, native overlays finally stopped generating constant
DXGI desktop updates. During the quiet period, the hardware encoder's final
output could remain unconsumed until another input arrived. The sender could not
certify final-image delivery, and the receiver requested six recovery keyframes.
Slow encoder call measurements also survived unchanged across periodic samples,
causing repeated sender-pressure classification during silence.

## Output servicing

An optional IVideoEncoderOutputPump capability processes available output without
submitting input or terminating the stream. The Windows asynchronous H.264 encoder
reads nonblocking events and calls ProcessOutput only for HAVE_OUTPUT notifications.
Each pump invocation processes at most32 events and stops after4ms between calls.
This bounds the loop, not the duration of an individual driver API call. Accepted
inputs minus emitted outputs provide an outstanding-work scheduling hint.

The latest-frame worker owns configuration, input, pumping, drain and reset on the
same thread. It services output after input calls and on empty wakes. Outstanding
output uses a10ms wait; otherwise it returns to the existing100ms idle wait. Input
and shutdown events can wake it earlier. Completed encoder-call counters are not
incremented by output-only servicing, so this does not invent video FPS or submit
identical images. Shutdown still uses the explicit drain/reset lifecycle.

The fallback wrapper forwards the optional capability. A primary output failure
requests the existing fallback, applied on the next real or forced image. It does
not mark an undelivered final image as idle. Encoders without output pumping keep
their existing synchronous behavior. No decoder, watchdog lease/watermark, video
wire format, image-change filter or overlay behavior was changed.

## Sender pressure

The worker now records the completion tick of an input call and whether a call is
currently running. A completed call's duration and queue age affect pressure only
when its cumulative completion counter is newer than the last observed counter
and its completion is no more than5sec old. A sample is consumed once at the
periodic UI observation; it cannot be charged again through a static pause.
Future/expired samples do not contribute. Current CPU pressure and new frame
replacements remain independent. An input call still running beyond the existing
200/500ms thresholds remains elevated/severe even without a new completion.
Existing congestion thresholds and bitrate-controller recovery rules are retained.
A genuinely new expensive startup/reconfiguration sample or real transport
backpressure can still justify a bitrate adjustment; this change does not lock
the target at8Mbit/s or promise zero adaptations under all network conditions.

New five-second 'Video encoder activity' telemetry reports completed calls,
completion tick, sample freshness, a call-in-progress flag, output pump calls
(per worker generation), and the last submitted/packet timestamps. In a settled
quiet period those timestamps should catch up, followed by negotiated sender idle
and the receiver's healthy idle. These fields make a remaining final-frame issue
distinguishable from a stale pressure sample in a physical log.

## Validation

Full scripts/test.ps1 passed for0.3.190. Local evidence:
artifacts/async-output-tests/acceptance-0.3.190.log and runtime-0.3.190-sha256.csv.
VideoAsyncOutputTests is included in build-video.ps1/test-video.ps1 and checks:

- A deliberately delayed asynchronous encoder receives exactly one frame and
  emits it from the owning worker without another input or terminal drain.
- A delayed primary output failure is recovered through the fallback on the next
  refresh, preserving owner-thread reset/encode/output behavior.
- Real Windows hardware H.264 receives one CPU-backed frame, then one real DXGI
  surface in a separate run. Each output is delivered and decoded with its source
  timestamp without another input or encoder/decoder drain. In final acceptance
  this takes359ms and297ms respectively, including cold codec initialization and
  decoder setup; these are not steady-motion latency estimates or GEEKOM results.
- The actual decoded timestamp passes the real sender-idle predicate and receiver
  watchdog through60sec of simulated quiet time, with no recovery request.
- A requested keyframe is delivered and decoded while otherwise static; the
  worker receives exactly two inputs in that phase. Pumping works after drain,
  reset and reconfiguration as well.
- Pressure tests cover fresh slow calls,60sec of repeated old samples, unseen but
  expired/future samples, new replacements, high CPU, ongoing slow/stuck input
  calls, fresh queue delays and sustained new pressure after activity resumes.

The broader suite also passes GPU preparation/presentation, native overlays,
static delivery/watchdog, hardware/software H.264, QUIC, app startup and crypto.
The existing separate static-quality-refinement work is not included here.

## Physical acceptance

Use0.3.190 on both peers, GEEKOM at the usual4K source/300% display scale. In
windowed and full-screen viewing: park the pointer on an unanimated desktop for
60sec; move only the pointer for10sec; drag a window for20sec; then pause again
for30sec and resume movement. Verify the final window position is immediately
visible after stopping, the cursor and indicator remain correct, and session
teardown is normal. Retain the usual merged and assisted working logs.

Expected log evidence: very few desktop acquisitions during quiet phases, final
submitted/packet timestamps converging, healthy idle on the receiver, no repeated
stall recovery during a valid pause, and no repeated bitrate cuts from the same
encoder-call sample. Real congestion and failed delivery must still trigger their
normal protections. A passing local simulated idle test is not physical proof
until the new GEEKOM logs confirm the behavior.

## References

- [Asynchronous output notifications](https://learn.microsoft.com/en-us/windows/win32/medfound/metransformhaveoutput)
- [Asynchronous MFT input/output and drain semantics](https://learn.microsoft.com/en-us/windows/win32/medfound/asynchronous-mfts)
