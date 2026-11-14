# Static video activity and recovery — 0.3.187

## Behavior

A decoded image followed by a quiet desktop previously triggered the same
six-second recovery timeout as missing video. Version 0.3.187 permits verified
static silence while preserving first-frame recovery, stalled-video recovery,
the ten-second request cooldown and the three-consecutive-request limit.
Decode queue overflow still requests a keyframe independently and immediately
on the existing UI polling path. The 0.3.185 retained-frame mechanism delivers
that refresh even if capture provides no new desktop image.

Both peers should run 0.3.187 to use static-idle verification. With an older
peer, the existing bounded watchdog remains active. This change does not alter
capture pacing, bitrate/resolution adaptation, image refinement, GPU scaling,
encoder parameters or transport congestion thresholds.

## Sender evidence

The assisted application sends a 21-byte control frame approximately once per
second: a 12-byte existing protocol header and a 9-byte payload. The payload is
a strictly validated idle flag followed by the latest submitted video timestamp
as an unsigned 64-bit big-endian value. No desktop pixels are included. QUIC/TLS
overhead is additional; this is not a bandwidth measurement.

Message 26 (`VIDEO_SENDER_ACTIVITY`) is gated by capability bit `0x800` on both
peers, authenticated ready state, sender/receiver roles and video readiness.
The video stream format and existing messages remain unchanged. Capability
negotiation, rather than the patch number, enables the new message.

An idle report requires all of the following:

- Capture is running and has completed a successful iteration within two seconds.
  Completion is recorded after delivery/empty-capture maintenance, so a blocked
  capture or frame sink cannot keep this evidence fresh.
- At least one frame has been forwarded, with no desktop change for one second.
- The change filter has no deferred image, requested refresh or delivery in progress.
- An output packet has reached the latest submitted frame timestamp.
- Transport pending video bytes are zero.

CPU duplicate suppression and an empty DXGI capture can both yield idle evidence.
A new GPU surface reported as changed still counts as activity. An apparently
static TV/desktop is therefore not guaranteed to exercise this idle branch.
Snapshots across components are conservative observations rather than an atomic
transaction; subsequent reports and receiver-side expiry bound their validity.

## Receiver decision

The UI queue records the local receipt tick in the session callback, not when
the event is eventually processed. An idle report is valid for three seconds.
It suppresses recovery only after at least one decoded frame exists and the
latest decoded sender timestamp reaches the report's final-frame timestamp.
The latest-frame holder preserves this watermark after the UI consumes its
image, and clears it with the rest of session state.

The control report may arrive before the corresponding video packet, since
they travel on separate streams. The timestamp check prevents that report from
declaring an undecoded image healthy. It also avoids equating lifetime packet
and decoded-frame counts, which can diverge during encoder reconfiguration.
Both compared timestamps originate in the video sender clock; receiver uptime
and wall clocks are never compared with the video timestamp.

Verified idle advances the watchdog's healthy-progress deadline. A report that
is active, expired, absent or ahead of decoded output does not do so. Missing
activity eventually restores timeout recovery even if an earlier report was
idle. Six seconds are counted from the last decoded or verified-idle progress,
not necessarily from the physical onset of a fault; the capture freshness and
activity leases add a bounded grace period in the last-idle case, plus timer
scheduling delay. A control outage is also subject to the existing connection
heartbeat. State and statistics reset at session teardown.

## Diagnostics and verification

Every five seconds the assisted log records `Video sender activity: idle ...`,
its latest submitted timestamp and whether the capability is negotiated. The
assistant records `Video watchdog: healthy idle ...`, activity report count,
verified idle observations and recovery request count. A state that remains
active on a physically still desktop must be interpreted with capture counters.

Focused coverage is included in the regular video suite:

```powershell
.\artifacts\bin\VideoStaticDesktopTests.exe --delivery-only
.\artifacts\bin\VideoStaticDesktopTests.exe --watchdog-only
```

The watchdog probes cover sixty seconds of verified silence, report expiry,
cooldown and retry limits, missing first/final images, control/video ordering,
resumed decoding, active-sender stalls, absent legacy reports, invalid local
receipt time, reset, capture liveness, deferred delivery, encoder output lag
and transport backlog. Existing delivery tests additionally check health
evidence from real capture-worker iterations with a synthetic backend.

Protocol tests cover timestamp serialization and malformed payload rejection.
Session tests cover authenticated delivery, role/readiness and capability gates;
MsQuic integration tests carry activity over real local QUIC connections.
The real H.264/GPU preparation tests additionally verify that the final source
timestamp survives hardware/software encode/decode combinations. These tests
do not reproduce a physically hung driver.

The unrestricted static diagnostic executable still includes the deliberately
unresolved bitrate/refinement assertion. Passing the scoped watchdog and delivery
runs does not mean that refinement has been implemented.

Validation on September 5, 2026: the complete `scripts/test.ps1` acceptance run
passed, including 23 delivery and 23 watchdog assertions, authenticated activity
over the five local QUIC session variants, application startup, hardware/software
timestamp preservation, capture, GPU preparation/presentation, input and crypto.
Evidence: `artifacts/static-watchdog-tests/acceptance-0.3.187.log`.
The unrestricted static probes report 48 passed and one expected unresolved
refinement failure in `all-static-probes.log`. Two earlier acceptance attempts
stopped at old expected capability masks in session/network tests; those masks
were updated to include the negotiated extension and the final full run passed.
Physical peer validation of 0.3.187 remains pending.

## Physical validation

Run 0.3.187 on both peers. Start with the GEEKOM desktop at 4K using the existing
profile, which still sends 2560x1440. Confirm the previous smooth dragging and
window/full-screen transitions, then leave a still image for 30–60 seconds with
the pointer parked and without video, animations or a blinking text caret.
Resume dragging and verify immediate updates. Repeat at 1080p if convenient.
Close the session normally and retain the merged log and assisted shutdown tail.

Acceptance requires fresh activity reports and zero unwarranted recovery
requests during a verified static pause, prompt updates on resumed activity,
and the GPU path retained without quality or responsiveness regression. If the
capture backend continues producing changed surfaces throughout the pause, that
physical run validates continuity but not the idle branch. The synthetic tests
cover the latter explicitly. Long-session memory behavior and static-image
refinement remain separate work.

## Rollback

The source baseline is commit `2b8d673`, tagged
`codex/pre-static-watchdog-0.3.186-20260905`. The verified 0.3.186 executable and
four runtime DLLs are retained in
`artifacts/checkpoints/before-static-watchdog-0.3.186/`, with `SHA256.csv`.
Restore the same baseline version on both peers for a physical comparison.
