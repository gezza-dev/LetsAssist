# Remote screen resolution

The remote viewer offers **Display settings → Screen resolution** as the first
entry in the existing popup. The original shared Lazarus form contains the menu;
there are no alternative platform forms.

Both peers must advertise the `SCREEN_RESOLUTION` capability. Older peers can
still establish a session, but this entry stays disabled. Enumeration and changes
require an authenticated session with remote control enabled. A resolution changes
the selected assisted display itself, rather than merely resizing encoded video.

The catalog contains modes enumerated by the assisted operating system. Entries
show logical dimensions. The initial session resolution is pinned first as
`(default)`, followed by a separator. Remaining modes are sorted by descending
logical pixel area (then width/height), independent of native enumeration order
or subsequent selection. A session starting with Retina backing offers only
Retina modes. Refreshing the catalog preserves the initial default; a temporarily
unavailable default remains visible but disabled. Refresh-rate duplicates are consolidated,
preserving the current mode or choosing the highest available refresh rate.
Windows entries retain the current orientation and color depth and omit
interlaced modes. macOS entries use desktop-compatible CoreGraphics display modes.

`LetsAssistSessionScreenResolution` owns catalog revisions, request correlation,
confirmation, timeouts and restoration. Native identifiers never cross the wire;
selection refers to a receiver-issued catalog and is revalidated against the live
mode list. The common session layer gates message direction and capability;
`GuiSessionScreenResolution` owns the same menu behavior on both platforms.
Catalogs are fetched outside native menu tracking and refreshed after closing the
popup, so an asynchronous query cannot block a selection inside an open menu.
Only native enumeration, applying/restoring a display mode and recreating capture
are platform-specific.

Capture is suspended without encoder drain or an end-of-stream packet. The shared
restart path retains the video pipeline, codec and bitrate, refreshes geometry and
requests encoder recreation and a key frame even when logical geometry changes
without changing encoded pixel dimensions. Measurement baselines and stale receiver/local pressure are
reset for the restarted capture. Local encoder pacing is observed each second
for five seconds, then resumes its ordinary cadence. Bitrate policy/cadence and
transport safeguards are preserved; fresh receiver pressure is still honored.
The existing bounded initial quality refinement runs again for the new desktop. Remote input is disabled while geometry changes to
release held keys/buttons. It is reenabled with the updated display target.
Capture recreation failure attempts to restore the original mode and resume; an
unrecoverable capture failure ends the session rather than leaving a frozen video.

Changes are temporary. At normal session cleanup the initial display mode is
restored if the display still has the last remotely applied mode. A later local
change by the assisted user is preserved. No Windows registry display preference
is written. Display modes are not saved in Settings.json.

## Verification

Run `scripts/test-macos-screen-resolution.sh` for ARM64 and again with
`LETSASSIST_MACOS_ARCH=x86_64` for Intel. These fixtures exercise catalog validation,
stale selection rejection, authentication/control/capability gates, capture
restart and rollback, menu ordering and acknowledgements. Native enumeration is
read-only and does not switch the user's physical screen. Common fixtures are
also included in the Windows build-core/test-core scripts.

The current local implementation has passed ARM64 compilation and tests and
Intel compilation/tests under Rosetta. The candidate reuses the unchanged native
libraries from the validated Universal 0.6.0 bundle. Rebuilding the Intel Swift
vault with the currently selected Command Line Tools fails because their Swift
compatibility static libraries contain no x86_64 slice; this unrelated toolchain
limitation was not worked around by changing the validated vault library.

The user validated Mac–Mac mode changes in the first candidate. Sorting/filtering
and transition changes still require a new physical test. Windows compilation
and real Mac–Windows mode changes remain pending.
For validation, install the candidate on both Macs, change between supported
modes while connected, check pointer/click alignment and video recovery, then
check restoration after Disconnect and reconnection. Repeat on Windows after
building these updated sources. Physical portrait/multiple-monitor testing
requires the relevant hardware. The previous validation of release 0.6.0 does
not cover this new feature.

## Resolution transition diagnosis (7 October 2026)

The Mac mini sender log at 11:43:22 records the logical mode change without an
encoder-generation change: the scaled capture still outputs 2560×1440 pixels.
The Intel viewer subsequently reports 37 decoder queue-overflow discards and a
key-frame request (maximum decode call 291 ms). Receiver feedback reports severe
pressure with only 1.9 decoded/displayed FPS; capture pacing rises to 55 ms.
This is evidence of a transient reference/queue recovery, not an encoder reset
failure. Previously no explicit key frame was requested on capture restart.

In the Intel sender log, changing to 2560×1600 at 11:50:27 creates encoder
generation 3. At 11:50:30 the mean service cost is 51 ms and the local floor 59 ms;
the next ordinary five-second sample lowers them to 31/36 ms. Those initial
measurements can hold a slower pacing floor even as service cost recovers.
The updated transition renews baselines and samples local pacing at one-second
intervals. Real hardware/drag validation must confirm the perceptible recovery;
the local fixtures do not reproduce the physical display compositor.


The later cold-start tests (Mini assisted, logical 2560×1440 and 1280×720)
show that retained hot-switch observations cannot explain every stutter. At
12:44:23 the first feedback reports 37.8/0.9 decoded/presented FPS and 33
replacements, triggering severe receiver pacing. At 12:44:32 it reports
51.5/4.9 FPS and seven replacements, triggering elevated pacing again.
The sender averages 11 ms encoder service, with generation 1 and 2560×1440
encoded pixels. These observations do not establish hardware reset latency.

The Mac viewer now invokes the existing shared one-sample target-recreation
feedback deferral on the first surface and subsequent decoded-size changes.
This does not suppress later receiver congestion or change bitrate policy.
Metal and decoder presentation counters are recorded in the session log each
second rather than only on stdout. Shared receiver samples separate presenter
replacements/latency from decoder losses/high-water; flow samples expose the
network, external and encoder pacing components. A new physical test is still
needed to explain the recurrent low presented rate and validate the startup
adjustment. No correction to native Metal scheduling is claimed by this change.


The r2 Mini→MacBook session at 13:12–13:17 UTC confirms that excluding the
initial target interval does not resolve the subsequent stutter. For example,
around 13:13:17–13:13:20 the viewer finishes 39–49 GPU renders each second but
presents only 4–7; the GPU mean remains about 4.6 ms. Most unsuccessful
presentations report a zero drawable presentation time. Both transport pressure
and receiver pressure also appear in the sender after the mode change; these
are not evidence that the encoder hardware takes a minute to reset.

The r3 candidate changes only the native Metal scheduling: decoded arrivals
replace a single pending input, while CVDisplayLink schedules at most one
render per display refresh on the viewer's current screen. GPU completion
releases the input surface and the in-flight GPU slot, but no longer immediately
submits another drawable. The display link is stopped while hidden and across
reset; old-generation GPU completions cannot release a new render slot. It
supports the macOS 12.3 compatibility baseline without changing protocol,
codec, bitrate policy, GUI resources or the validated official bundle.

A rejected local experiment held the slot until both GPU completion and actual
presentation: a 60 FPS synthetic source fell to about 32–35 presented FPS.
Refresh scheduling preserves approximately 58–60 FPS in that fixture and
retains the latest-only handling of bursts. This local probe does not reproduce
the physical display mode transition or validate Intel hardware performance.
Physical testing in both directions remains required. Apple's custom-view
sample uses a display-linked renderer:
[Creating a custom Metal view](https://developer.apple.com/documentation/metal/creating-a-custom-metal-view).


The r3 native fixture passes on ARM64 and Intel under Rosetta, including color
metadata, 60 FPS motion, an on-screen geometry change, hidden/revealed static
content and repeated reset. Original Lazarus viewer fixtures also pass for both
architectures with H.264 and HEVC, DPI 96/192/288, fullscreen/restore, toolbar,
five reconnects and CPU fallback. Their twenty-second stream repeats one
identical decoded surface: its low unique-presentation count must not be used
as a motion-throughput benchmark. Rendering/completion/presentation totals alone
cannot prove the cause of perceptible stutter without matching actual motion.
The physical mode change test is pending, as is Windows validation of the
shared screen-resolution feature. Official 0.6.0 and its native libraries are
unchanged; the local candidate replaces only the Metal runtime relative to r2.

## Viewer presentation block 1 (7 October 2026)

The next candidate removes r3's CVDisplayLink scheduling and restores the
validated arrival/completion/layout wakeups. It retains the generation checks
on retired GPU callbacks and explicitly clears scheduled/in-flight state after
the reset queue barrier. All earlier screen-resolution, restart key-frame,
transition sampling and one-sample feedback deferral changes remain present.
The classifier, bitrate and sender pacing policy are unchanged in this block.

An optional, capacity-checked native diagnostic ABI keeps the original statistics
and session feedback ABI intact. Every one-second diagnostic read consumes only
its own interval counters. It reports mailbox replacements separately from
unavailable drawables and zero-time presentation callbacks, along with render
wait, drawable acquisition wait, decoded-to-first-presentation delay, interval
histograms, layout/visibility/source changes and the current view/backing scale/
drawable/source/texture dimensions and Core Image scale factors. The timestamp
for decoded-to-present retains the original decoded arrival across cached-image
layout retries. Geometry values survive a diagnostic read; all diagnostics reset
at session teardown. The log continues during a presentation stall, including
windows with no new UI frames.

These diagnostics are not receiver-pressure inputs. Counts in a window may refer
to callbacks for work begun in the previous window; sums and histogram bins must
be interpreted together with decoded progress and actual motion. A presentation
interval spanning an idle desktop is not evidence of dropped moving frames.
The tests with repeated identical decoded surfaces verify lifecycle/geometry,
not perceived motion throughput. Real mode-change tests remain necessary.

## Native capture diagnostics (7 October 2026)

The physical block-1 test did not resolve the stutter in either direction.
The assisted desktop itself remains smooth. A mode change before connecting
also causes stutter; waiting over one minute before connecting avoids it in
the reported Mini-assisted test. This ties the transient to time since a mode
change, but does not establish an encoder, capture-service or compositor cause.
The Intel sender records approximately 29 captured/encoded FPS for a minute,
then 39–42 FPS, with unchanged 17 ms policy and no receiver/network pressure
in that interval. Those counters are downstream of the native capture callback.

An optional native diagnostics export now separates Complete/Idle/other/invalid
callbacks, old-size rejection, latest-surface replacement and successful/empty/
failed acquisitions. It measures Complete callback-arrival gaps, original sample
PTS gaps, WindowServer display-time gaps, display-to-callback delay, intervals
between worker acquisitions, latest-surface age at acquisition and acquisition
call cost (including native lock and permission preflight). Metadata includes
capture source/target dimensions, requested FPS, pool size and frame scale factors.
Every capture has a monotonic identifier, including captures recreated by a
resolution change, so interval baselines from different sources are not mixed.

The [Apple displayTime contract](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo/displaytime)
and SDK header define the attachment as the mach absolute time when WindowServer
displayed the frame. It is converted using the host's mach timebase, not wall
clock. PTS intervals are compared only within a valid, increasing time epoch;
PTS-to-host/display offsets are logged as observations, without assuming their
clocks match or labelling those offsets as latency. Missing, nonmonotonic and
future display timestamps have explicit counters. No timestamps delivered to
the encoder or protocol are changed.

The worker logs six aggregated `Capture native [id]:` lines about once per
second, including empty-source periods. Snapshot reads consume only diagnostic
counters; current metadata and prior timestamps survive reads. Histogram bins
are <=8.333/16.667/25/33.333/50/100/250/>250 ms. Gaps include desktop idle pauses:
the >250 ms bin is not a loss count. Complete counts include frames rejected
for old geometry; subtract rejection/no-image counts before comparing against
acquired frames. The first elapsed window includes native capture startup.
Native callbacks do no per-frame file logging, image copying or readback.
Diagnostic/logging errors do not change capture results. Codec, Surface,
Callback, Notify, pool depth, feedback classification and FPS/bitrate policies
are unchanged. Libraries lacking the optional export remain supported.

Reproduce synthetic ABI, timing, capacity/reset, lease/lifecycle, Pascal logging
and missing-export tests with:

```sh
LETSASSIST_MACOS_ARCH=arm64 bash scripts/test-macos-capture-diagnostics.sh
LETSASSIST_MACOS_ARCH=x86_64 bash scripts/test-macos-capture-diagnostics.sh
```

Both architectures pass locally (Intel execution under Rosetta). Full application
compilation and the Universal bundle dependency/signature audit pass with macOS
12.3 deployment target. These tests do not simulate WindowServer mode changes
or establish native Intel hardware performance. No new Windows source or shared
session-policy change is made in this diagnostics block; Windows validation of
the preceding shared screen-resolution feature is still pending.

For physical diagnosis use the same candidate on both Macs and keep codec,
video profile and viewer size constant. Compare an unchanged-resolution baseline,
an immediate connection after a manual mode change, and a connection at least
90 seconds after the same change. Drag for at least 70 seconds in the immediate
case, noting when it becomes smooth. Record the mode-change time, session-start
time and both peer roles. A separate in-session mode change can confirm the same
pattern. Keep both peers' application/session logs; neither screenshots nor
credentials are required. The official Universal 0.6.0 bundle is unchanged.

## Input and control-stream diagnostics (7 October 2026)

The capture-diagnostics comparison (Mini assisted, Intel viewer, H.264 hardware,
2560x1440) found roughly 45 versus 57 Complete callbacks/s in two moving windows.
The slow window has 230 ms Complete-arrival gaps and native injection bursts,
with move gaps up to 458 ms; the smooth window has no same-millisecond injection
bursts. Encoder submit-to-callback averages remain approximately 11.1 ms in both.
The old injection timestamp was taken after the native call. It cannot separate
late event delivery from time spent inside macOS input APIs, so no capture,
encoder, renderer or network root cause has been established.

This candidate adds fixed-size, payload-free timing accumulators shared by the
platform adapters and MsQuic transport. Mac owner-thread reporting consumes these
windows approximately every two seconds:

- `Input emission` and `Input emission moves`: entry into the permitted send
  handler; call cost includes session framing and native stream submission.
- `Control QUIC receive`: entry into the native control-stream RECEIVE handler,
  before copying buffers; call cost includes copying, observer notification and
  queue append. Native callbacks update counters under the existing transport
  lock and never write diagnostic log lines or parse input payloads.
- `Control GUI dispatch`: delivery of data chunks to the owner-thread session
  parser; call cost includes protocol handling and any synchronous injection.
- `Input before native injection` and `Input moves before native injection`:
  immediately before calling `la_input_inject`; call cost includes display
  checks, Accessibility preflight, event creation and CGEventPost. The old
  `Input injection` after-call measurement is retained for comparison.
- `Control QUIC send completion`: per-window completion intervals and time
  from native stream submission to SEND_COMPLETE. This is local send-buffer
  completion, not remote input execution or a one-way network latency.
- `Control send cumulative`: pending bytes/sends, peak pending bytes, maximum
  completion age, busy duration, completion freshness, canceled/failed sends
  and the existing control-priority flag. The maxima here are cumulative for
  the connection; do not confuse them with the consumed completion window.

Timing uses each process's monotonic millisecond clock, never synchronized peer
wall clocks. Active gap bins are 0/1–8/9–16/17–25/26–50/51–100/101–250/251–500 ms.
Gaps over 500 ms are reported separately as idle candidates; this does not prove
that every such gap is intentional idle. Equal-ms counts indicate bursts only,
not precise submillisecond timing. Clock regression is counted without underflow.
Window reads retain the prior arrival; connection teardown resets the native
baselines, input enable resets injection baselines, and session admission resets
emission baselines. Stream chunks contain all control traffic and may combine
several input events or split one frame: chunk counts cannot be equated to mouse
counts or used to infer packet loss. Different stages' reporting boundaries can
also differ slightly; compare multiple consecutive windows and the actual motion.

No mouse coordinates, key/text values, passwords, tokens or payloads are logged.
No wire/protocol, input throttle, QUIC flags/priority, video policy, capture or
Metal behavior is changed by this instrumentation. Diagnostics logger failures
are contained. GUI forms/LFM, texts and version remain unchanged.

Reproduce deterministic timing boundaries and reset tests, a synthetic delayed
native injection, real loopback MsQuic with ordered payload/500 sends and two
connections, and the LCL wake/owner-thread/nested-loop tests with:

```sh
LETSASSIST_MACOS_ARCH=arm64 bash scripts/test-macos-input-diagnostics.sh
LETSASSIST_MACOS_ARCH=x86_64 bash scripts/test-macos-input-diagnostics.sh
```

Both CPUs pass locally (Intel execution under Rosetta); full application builds
pass for both. No real desktop capture, injected HID event, user credential or
TCC change is needed for these tests. Native callbacks now collect counters in
shared MsQuic code; Windows compile/runtime regression is still pending, and the
common EventTimingTests is included in the Windows core checks for that purpose.

For the physical comparison install this candidate on both Macs. Keep the codec,
video profile, viewer size and network constant. With the Mini assisted, connect
immediately after a manual mode change and drag continuously for 70–90 seconds,
noting the point at which it becomes smooth. Repeat the same change, wait at least
90 seconds before connecting, and perform the same drag. Save both peers' logs
and note the actual mode-change time. Swap roles only as a separate comparison.
The added measurements are diagnostic only; a persistence of stutter is expected
until its origin has been identified and corrected.

## Encoder restart comparison (8 October 2026)

On user request, capture restart now explicitly requests an encoder restart on
the new capture worker's first usable frame. Previously, unchanged encoded
dimensions retained the encoder and only requested a key frame. Dimension changes
already recreated it. Codec, selected bitrate, FPS policy and wire format remain
unchanged. The reset uses the existing shared reconfiguration path and increments
its resolution-reconfiguration counter even for identical encoded dimensions.

The native display-change path recreates ScreenCaptureKit with fresh geometry;
updating that destroyed stream is unnecessary. Updating the output limits of a
live capture still uses `SCStream.updateConfiguration`. The native VideoToolbox
backend closes through FFmpeg: output notification is detached, its session is
completed/invalidated and pending native output freed. Conversion state owned by
the encoder is freed with it. No old drained packets or EOS are forwarded into
the continuing session. Existing configuration framing precedes the replacement
encoder's parameter sets and independent picture on the same ordered QUIC video
stream. Sending a separate control-stream message would not establish ordering
between streams. No new cross-peer epoch field is introduced in this comparison;
old video already submitted to QUIC remains before the configuration boundary.
It is not claimed to be canceled in flight.

Reproduce shared capture/recovery regression and native encoder/decoder restart
tests for both CPUs with `scripts/test-macos-screen-resolution.sh` and
`scripts/test-macos-encoder-restart.sh` (set `LETSASSIST_MACOS_ARCH=x86_64` for
Intel/Rosetta). The native test uses synthetic retained NV12 surfaces and checks
resize and same-size recreation, ordered configuration and first-picture
SPS/PPS/IDR or VPS/SPS/PPS/IDR for H.264/HEVC, with no intermediate EOS.
It does not change the user's physical display, permissions or settings.

This is an experimental comparison, not a confirmed stutter correction. A session
started after a manual resolution change already has a newly created encoder;
restarting the previous session's encoder cannot explain that cold-start case.
The preceding input diagnostics also show irregular native QUIC reception before
input injection and roughly unchanged encoder service cost. Physical tests and
network/QUIC diagnosis remain necessary. The official Universal bundle is kept
unchanged; Windows compilation/runtime regression of the shared changes is pending.

## Menu-relative session monitor placement

The macOS display-mode backend also implements the optional
`IDisplayLayoutControl`. It reads the selected `NSScreen` frame and the menu/top
inset in logical AppKit points. The inset includes the menu/status bar and any
upper safe area, but not the Dock. No native API is added to the common controller.

The existing authenticated screen-resolution channel carries an optional
`layout|sequence|desktop-height|top-inset` message before the unchanged catalog.
The viewer commits geometry only with the matching pending catalog response;
wrong sequences, invalid dimensions, late messages and previous sessions cannot
change it. An older peer ignores the unsupported command and still accepts the
original catalog. A backend without layout information keeps its original flow.

The common monitor scales `top-inset / desktop-height` to the actual displayed
image height, then adds the existing 12 local logical-unit padding. This works
with Retina, encoder downscaling, letterboxing, resizing, portrait displays and
fullscreen without applying backing scale twice. An expanded LetsAssist toolbar
still has priority. Manual drag remains constrained to the safe video area.
Both peers must be updated to use the measured remote geometry. Older assisted
peers retain the conservative Mac toolbar-height fallback. Windows viewers use
the same geometry received from a Mac.

The Windows backend now implements the same optional layout interface. It reads
the captured monitor's bounds and work area with `GetMonitorInfoW`. Only a top
taskbar reserves a top band; bottom/side taskbars advertise a measured desktop
height with a zero inset, overriding the older Mac fallback. The selected
monitor and any negative desktop origin are accounted for. This uses the same
layout sidecar and changes neither video framing nor protocol version.
Windows build, layout/zero-inset correlation and viewer scaling checks pass;
physical Windows/Mac verification remains necessary.
