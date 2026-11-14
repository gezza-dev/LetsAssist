# Controlled static quality recovery — 0.3.192

0.3.191 remains the physically verified baseline. This change addresses a reduced
bitrate that could recover only while new desktop images kept arriving. During
silence the caller withheld recovery permission, and a scheduled higher target
alone could not pass the duplicate filter to update the displayed image.

## Recovery eligibility

The new observer runs with the existing five-second telemetry, without new
threads, timers, capture calls or pixel readbacks. At least eight new encoder
completions in an observation interval arm one recovery opportunity. The first
observation establishes a baseline: startup alone does not arm recovery. Sparse
changes and the three refinement inputs alone cannot rearm it.

Recovery requires verified sender idle, no outstanding transport bytes, no new
backpressure drops or encoder replacements, clear local/network/receiver pacing
pressure, and receiver feedback received within three seconds. Feedback freshness
uses the network callback's receive timestamp, not the time a queued UI event is
later processed. A queue being empty is evidence of no current congestion, not
a bandwidth measurement or proof that any arbitrary higher rate is sustainable.

The first healthy idle sample breaks any recovery streak inherited from motion.
Subsequent eligible observations feed the existing bitrate controller, which
still requires six clear samples and its normal cooldown. On the normal cadence
this allows a recovery roughly 30–35 seconds after movement stops. It increases
the target by the existing 10% of the profile maximum, capped at that maximum;
for example 6 → 6.8 Mbit/s with the 8 Mbit/s profile. Congestion can reduce it again.
Only one recovery is allowed per armed opportunity. Time rollback, a sampling gap
over 7.5 seconds, counter reset or more than two minutes since the last desktop
change invalidates the opportunity. New movement can arm another one.

No recovery or refinement is generated when already at the profile ceiling.
This is recovery of a previously reduced target, not a new unconditional policy
that lowers quality during every scroll or forces a static keyframe at 8 Mbit/s.
Resolution, frame-rate targets and pressure thresholds are unchanged.

## Bounded image update

An actual bitrate increase during verified idle requests at most three updates
from the change filter's existing retained image. There is no second image cache.
The first admitted input applies the higher target through the existing encoder
path; that path may use dynamic bitrate control or its existing rebuild fallback.
No extra keyframe is requested separately. The following inputs let the codec
refine its prediction of the static image at the new target.

Updates are spaced by at least 250 ms between submissions, require an empty
transport queue and clear pacing pressure, and wait for the previous submitted
timestamp to reach encoded output. Admission/backpressure remains in force. The
whole optional train expires after five seconds; rejected admissions do not
count as delivered updates. Another request while a train is pending is coalesced
without extending its deadline. A real desktop change cancels it and sends the
latest changed image; recovery keyframes take priority. Teardown clears it.

Optional future refinement is not an undelivered required image for the idle
watchdog. Once an update is actually submitted, the existing output timestamp
watermark and transport checks prevent certifying idle before it is delivered.
At completion, ordinary duplicate suppression resumes. There is no recurring
idle retransmission and no increase in capture polling frequency.

Telemetry: `Video static refinement` records armed/eligible state, idle samples,
cumulative refresh submissions and remaining allowance. `Static video quality
recovery` identifies the actual recovery decision. Compare these with bitrate
dynamic/rebuild counters, GPU preparation, pressure and idle watermark telemetry.

## Evidence and limits

`VideoSenderPressureTests` now has 84 assertions, including one-step static
recovery, stale/unsafe observations and rearming. `VideoStaticDesktopTests` runs
all 57 behavioral assertions in normal acceptance, including the formerly failing
static refinement scenario, cancellation, admission denial, expiry and teardown.

`VideoRefinementQualityTests` runs the production change filter, adaptive pipeline,
latest-frame worker and real Windows H.264 encoder/decoder. It scrolls a synthetic
640×360 monochrome glyph pattern through 24 images at a reduced 600 kbit/s, then
requests the same 800 kbit/s recovery increment used by an 8 Mbit/s profile. Three
static updates apply 1.4 Mbit/s and arrive without another desktop capture or
terminal drain. The target changes once; a further quiet interval sends nothing.
The hardware test also runs with real DXGI input whose source readback method
throws, proving that the retained GPU path remains usable without materializing
the source. Decoder readback occurs only in this test to measure pixel error.

In the local acceptance run, summed absolute RGB error decreased by 29.0% with
hardware encoding, identically for CPU-backed and DXGI input. The three updates
totalled 90,612 payload bytes. Software encoding was already close to its colour
conversion floor and improved by 0.7% in that run (101,339 extra bytes). Its test
allows up to 5% error variation, rather than falsely asserting universal gain.
These are synthetic measurements, not GEEKOM or 4K perceptual-quality claims.

The first frame after hardware reconfiguration had *higher* error than the last
motion frame; the next refinement reduced it below the original. This is why one
keyframe is not treated as proof of better pixels. If movement, pressure or the
deadline interrupts the train, improvement is not guaranteed. Visual validation
should specifically look for a transient soft image during recovery.

Exploratory same-target duplicate inputs did not improve the software result;
forcing a same-target keyframe degraded the hardware result. Neither experiment
was added to production. No new ICodecAPI quality/QP property was introduced:
Microsoft documents [CommonQuality](https://learn.microsoft.com/en-us/windows/win32/codecapi/avenccommonquality-property)
for unconstrained rate control and [MaxQP](https://learn.microsoft.com/en-us/windows/win32/medfound/codecapi-avencvideomaxqp)
as a property set before encoding starts, so neither is assumed to be a safe
per-frame refinement control for the existing rate-controlled session.

Full `scripts/test.ps1` passed for 0.3.192. After the final GUI integration review,
the application was rebuilt and `test-app.ps1` repeated to validate the final
executable. Evidence: `artifacts/static-refinement-tests/acceptance-0.3.192.log`,
`app-final-0.3.192.log` and `runtime-0.3.192-sha256.csv` in the same directory.
Physical acceptance is pending.

## Physical test

Use 0.3.192 on both peers. With the GEEKOM's normal 4K desktop, scroll a text-heavy
window or drag it for 20–30 seconds, then leave it still for 60 seconds; resume and
repeat in windowed and full-screen views. Check final position, text, any brief
softening during recovery, normal idle and shutdown. Review the usual merged and
assisted native logs. If the session remains at 8 Mbit/s, zero refinement frames
is the correct result and this physical run validates only the no-op path. A
session that actually fell below the profile ceiling is needed to exercise the
recovery on the GEEKOM; synthetic tests cover that branch in the meantime. Do not
simulate congestion by changing production safeguards or reading old cost samples.
